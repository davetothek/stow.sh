# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# resolve.sh — package resolution: scan → filter → fold
#
# Turns a package directory into its candidates (the files that survive the
# filters) and its targets (fold points and individual files). An unstow works
# on the candidates, because __remove_link reads the state of the filesystem.
# A stow works on the targets.
#
# Depends on: log.sh, args.sh (is_folding_disabled), filter.sh, scan.sh,
#             fold.sh

# Fold barriers of the run, as --barrier=PATH flags for fold_targets. main()
# fills the list from the XDG directories.
declare -ga _stow_sh_barrier_flags=()

# Results by "candidates:<pkg_dir>" and "targets:<pkg_dir>", one path per line.
#
# The conflict pre-flight and the apply pass resolve identical inputs.
# Resolution reads only the package directory, which neither pass mutates
# before it resolves the package. --adopt and an eviction change a package
# later, and the caller then drops its results with __forget_package.
declare -gA _stow_sh_resolve_cache=()

# Output the candidates of a package, relative to the package root.
#
# Usage: stow_sh::resolve_candidates pkg_dir
#   pkg_dir — canonical path to the package directory
# Output: one candidate per line
# Returns: 1 if the scan failed
stow_sh::resolve_candidates() {
    local pkg_dir="$1"

    # Load .stowignore for this package (reset from previous package)
    stow_sh::reset_stowignore
    stow_sh::load_stowignore "$pkg_dir/.stowignore"

    # Scan
    stow_sh::log debug 2 "Scanning package: '$pkg_dir'"
    local -a pkg_entries
    local scan_output
    if ! scan_output="$(stow_sh::scan_package "$pkg_dir")"; then
        return 1
    fi
    if [[ -z "$scan_output" ]]; then
        stow_sh::log debug 1 "No entries found in package '$pkg_dir'"
        return 0
    fi
    mapfile -t pkg_entries <<< "$scan_output"

    local -a relative_entries=()
    local entry
    for entry in "${pkg_entries[@]}"; do
        relative_entries+=("${entry#"$pkg_dir"/}")
    done
    stow_sh::__log_candidates "Raw" "${relative_entries[@]}"

    # Filter
    stow_sh::log debug 2 "Filtering candidates..."
    local -a filtered
    mapfile -t filtered < <(printf "%s\n" "${relative_entries[@]}" | stow_sh::filter_candidates "$pkg_dir")
    stow_sh::__log_candidates "Filtered" "${filtered[@]}"

    # A package without a surviving candidate is a valid result.
    [[ ${#filtered[@]} -eq 0 ]] || printf "%s\n" "${filtered[@]}"
}

# Log a list of candidates at debug level 3.
#
# Usage: stow_sh::__log_candidates label [candidate ...]
stow_sh::__log_candidates() {
    [[ "${_stow_sh_debug_level:-0}" -ge 3 ]] || return 0
    local label="$1" line
    shift
    stow_sh::log debug 3 "$label candidates ($#):"
    for line in "$@"; do
        stow_sh::log debug 3 "  $line"
    done
}

# Read the candidates of a package into the named array, through the cache.
#
# The cache must live in the parent shell: resolve_candidates runs in $(...),
# so any global written inside it would be lost with the subshell.
#
# Usage: stow_sh::__candidates_into array_name pkg_dir
# Returns: 1 if resolution failed
stow_sh::__candidates_into() {
    local -n _candidates_out="$1"
    local key="candidates:$2" out
    if [[ -z "${_stow_sh_resolve_cache[$key]+set}" ]]; then
        out="$(stow_sh::resolve_candidates "$2")" || return 1
        _stow_sh_resolve_cache["$key"]="$out"
    fi
    _candidates_out=()
    [[ -z "${_stow_sh_resolve_cache[$key]}" ]] || mapfile -t _candidates_out <<< "${_stow_sh_resolve_cache[$key]}"
}

# Read the targets of a package into the named array, through the cache. The
# targets are the candidates, folded unless folding is disabled.
#
# Usage: stow_sh::__targets_into array_name pkg_dir
# Returns: 1 if resolution failed
stow_sh::__targets_into() {
    local -n _targets_out="$1"
    local pkg_dir="$2"
    local key="targets:$pkg_dir"
    if [[ -z "${_stow_sh_resolve_cache[$key]+set}" ]]; then
        local -a _resolve_list=()
        stow_sh::__candidates_into _resolve_list "$pkg_dir" || return 1
        if [[ ${#_resolve_list[@]} -gt 0 ]] && ! stow_sh::is_folding_disabled; then
            stow_sh::log debug 2 "Resolving fold targets..."
            _stow_sh_resolve_cache["$key"]="$(stow_sh::fold_targets "${_stow_sh_barrier_flags[@]}" "$pkg_dir" -- "${_resolve_list[@]}")"
        else
            _stow_sh_resolve_cache["$key"]="${_stow_sh_resolve_cache["candidates:$pkg_dir"]}"
        fi
    fi
    _targets_out=()
    [[ -z "${_stow_sh_resolve_cache[$key]}" ]] || mapfile -t _targets_out <<< "${_stow_sh_resolve_cache[$key]}"
}

# Drop the cached results of a package whose directory the run changed. A later
# operation on the same package then scans it again: one package can appear
# under both -R and -S.
#
# Usage: stow_sh::__forget_package pkg_dir
stow_sh::__forget_package() {
    # The single quotes keep unset from evaluating command substitutions in
    # the directory name.
    unset '_stow_sh_resolve_cache[candidates:$1]' '_stow_sh_resolve_cache[targets:$1]'
}
