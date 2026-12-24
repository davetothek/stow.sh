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
# Depends on: log.sh, path.sh (ancestor walks), args.sh (is_folding_disabled and
#             the package lists), filter.sh, scan.sh, fold.sh, conditions.sh
#             (check_conditions, sanitize_path, has_annotation), dotfiles.sh
#             (dotfiles_translate), stow.sh (__real_path)

# Fold barriers of the run, as --barrier=PATH flags for fold_targets. main()
# fills the list from the XDG directories.
declare -ga _stow_sh_barrier_flags=()

# Results by "candidates:<pkg_dir>" and "targets:<pkg_dir>". Each value is the
# name of a global array that holds the paths. __new_result makes the arrays.
#
# The conflict pre-flight and the apply pass resolve identical inputs.
# Resolution reads only the package directory, which neither pass mutates
# before it resolves the package. --adopt and an eviction change a package
# later, and the caller then drops its results with __forget_package.
declare -gA _stow_sh_resolve_cache=()
declare -gi _stow_sh_resolve_count=0

# Packages that failed to resolve. The first failure prints the error.
declare -gA _stow_sh_resolve_failed=()

# Directories that the run needs at the target: real path of the directory (see
# __real_path) → the package that links a file below it, or "*" for more than one.
# __load_dir_owners fills the map one time for each run.
declare -gA _stow_sh_dir_owners=()
declare -g _stow_sh_owners_loaded=false

# Compute the link path (relative to the target dir) for a resolved target.
# Sets _stow_sh_link_rel (var-returning to avoid a subshell per target).
#
# Strips ## annotations, then applies --dotfiles translation (dot- → .).
# Both steps are no-ops when not applicable, so this is safe for every target.
#
# Usage: stow_sh::__link_rel "dot-config##os.linux/init.lua"
#        echo "$_stow_sh_link_rel"
stow_sh::__link_rel() {
    local target="$1"
    _stow_sh_link_rel="$target"
    if stow_sh::has_annotation "$target"; then
        stow_sh::__sanitize_path_var "$target"
        # shellcheck disable=SC2154  # set by __sanitize_path_var (conditions.sh)
        _stow_sh_link_rel="$_stow_sh_sanitized"
    fi
    stow_sh::__dotfiles_translate_var "$_stow_sh_link_rel"
    # shellcheck disable=SC2154  # set by __dotfiles_translate_var (dotfiles.sh)
    _stow_sh_link_rel="$_stow_sh_dtrans"
}

# Read the NUL-terminated paths that a command prints into the named array.
#
# An empty record after the paths shows that the command succeeded. No path is
# empty. bash 5.2 can lose the exit status of a process substitution, so
# `wait "$!"` is not reliable here.
#
# Usage: stow_sh::__read_paths array_name command [args ...]
# Returns: 0 if the command succeeded, 1 otherwise
stow_sh::__read_paths() {
    local -n _paths_out="$1"
    shift
    mapfile -d '' -t _paths_out < <("$@" && printf '\0')
    local -i last=$((${#_paths_out[@]} - 1))
    [[ $last -ge 0 && -z "${_paths_out[last]}" ]] || return 1
    _paths_out=("${_paths_out[@]:0:last}")
}

# Output the candidates of a package, relative to the package root.
#
# Usage: stow_sh::resolve_candidates pkg_dir
#   pkg_dir — canonical path to the package directory
# Output: candidates, each terminated by NUL
# Returns: 1 if the scan failed
stow_sh::resolve_candidates() {
    local pkg_dir="$1"

    # Load .stowignore for this package (reset from previous package)
    stow_sh::reset_stowignore
    stow_sh::load_stowignore "$pkg_dir/.stowignore"

    # Scan
    stow_sh::log debug 2 "Scanning package: '$pkg_dir'"
    local -a pkg_entries
    stow_sh::__read_paths pkg_entries stow_sh::scan_package "$pkg_dir" || return 1
    if [[ ${#pkg_entries[@]} -eq 0 ]]; then
        stow_sh::log debug 1 "No entries found in package '$pkg_dir'"
        return 0
    fi

    local -a relative_entries=()
    local entry
    for entry in "${pkg_entries[@]}"; do
        relative_entries+=("${entry#"$pkg_dir"/}")
    done
    stow_sh::__log_candidates "Raw" "${relative_entries[@]}"

    # Filter
    stow_sh::log debug 2 "Filtering candidates..."
    local -a filtered
    mapfile -d '' -t filtered < <(printf '%s\0' "${relative_entries[@]}" | stow_sh::filter_candidates "$pkg_dir")
    stow_sh::__log_candidates "Filtered" "${filtered[@]}"

    # A package without a surviving candidate is a valid result.
    [[ ${#filtered[@]} -eq 0 ]] || printf '%s\0' "${filtered[@]}"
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

# Declare a global array for one result, and record its name in the cache.
#
# Usage: stow_sh::__new_result cache_key
# Sets: _stow_sh_result_name — the name of the array
stow_sh::__new_result() {
    _stow_sh_resolve_count+=1
    _stow_sh_result_name="_stow_sh_result_$_stow_sh_resolve_count"
    declare -ga "$_stow_sh_result_name"
    _stow_sh_resolve_cache["$1"]="$_stow_sh_result_name"
}

# Read the candidates of a package into the named array, through the cache.
#
# The cache must live in the parent shell: resolve_candidates runs in a process
# substitution, so any global written inside it would be lost with the subshell.
#
# Usage: stow_sh::__candidates_into array_name pkg_dir
# Returns: 1 if resolution failed
stow_sh::__candidates_into() {
    local -n _candidates_out="$1"
    local key="candidates:$2"
    if [[ -z "${_stow_sh_resolve_cache[$key]+set}" ]]; then
        [[ -z "${_stow_sh_resolve_failed[$2]+set}" ]] || return 1
        local -a _resolved_list=()
        if ! stow_sh::__read_paths _resolved_list stow_sh::resolve_candidates "$2"; then
            _stow_sh_resolve_failed["$2"]=1
            return 1
        fi
        stow_sh::__new_result "$key"
        local -n _candidates_new="$_stow_sh_result_name"
        _candidates_new=("${_resolved_list[@]}")
    fi
    local -n _candidates_cached="${_stow_sh_resolve_cache[$key]}"
    _candidates_out=("${_candidates_cached[@]}")
}

# Check if the run links the files of a package.
#
# Usage: stow_sh::__is_linked_by_run pkg_dir
# Returns: 0 if the run stows or restows it, 1 otherwise
stow_sh::__is_linked_by_run() {
    local package
    # shellcheck disable=SC2154  # package lists, set by args.sh
    for package in "${_stow_sh_stow_packages[@]}" "${_stow_sh_restow_targets[@]}"; do
        [[ "$package" == "$1" ]] && return 0
    done
    return 1
}

# Record which directories the packages of the run need at the target. A file
# whose conditions fail gets no link, so it needs none.
#
# Usage: stow_sh::__load_dir_owners
# Sets: _stow_sh_dir_owners
stow_sh::__load_dir_owners() {
    [[ "$_stow_sh_owners_loaded" == false ]] || return 0
    _stow_sh_owners_loaded=true

    local package candidate dir real
    local -a pkg_candidates
    for package in "${_stow_sh_stow_packages[@]}" "${_stow_sh_restow_targets[@]}"; do
        # A failure is an error of the operation on that package.
        stow_sh::__candidates_into pkg_candidates "$package" || continue
        local -A dir_set=()
        for candidate in "${pkg_candidates[@]}"; do
            # The link phase logs the conditions.
            stow_sh::check_conditions "$candidate" 2> /dev/null || continue
            stow_sh::__mark_ancestors "$candidate" dir_set
        done
        for dir in "${!dir_set[@]}"; do
            stow_sh::__link_rel "$dir"
            # shellcheck disable=SC2154  # set by setup_paths (args.sh)
            stow_sh::__real_path "${_stow_sh_target%/}/$_stow_sh_link_rel" "$_stow_sh_target"
            # shellcheck disable=SC2154  # set by __real_path (stow.sh)
            real="$_stow_sh_real_path"
            if [[ "${_stow_sh_dir_owners[$real]:-$package}" == "$package" ]]; then
                _stow_sh_dir_owners["$real"]="$package"
            else
                _stow_sh_dir_owners["$real"]="*"
            fi
        done
    done
}

# Find the directories of a package that another package of the run needs too.
# None of the two can fold such a directory.
#
# Usage: stow_sh::__find_shared_dirs pkg_dir candidate1 candidate2 ...
# Sets: _stow_sh_shared_dirs — package-relative paths
stow_sh::__find_shared_dirs() {
    local pkg_dir="$1" package others=false
    shift
    _stow_sh_shared_dirs=()
    for package in "${_stow_sh_stow_packages[@]}" "${_stow_sh_restow_targets[@]}"; do
        [[ "$package" == "$pkg_dir" ]] || others=true
    done
    [[ "$others" == true ]] || return 0
    stow_sh::__load_dir_owners

    local candidate dir
    local -A dir_set=()
    for candidate in "$@"; do
        stow_sh::__mark_ancestors "$candidate" dir_set
    done
    for dir in "${!dir_set[@]}"; do
        stow_sh::__link_rel "$dir"
        stow_sh::__real_path "${_stow_sh_target%/}/$_stow_sh_link_rel" "$_stow_sh_target"
        [[ "${_stow_sh_dir_owners[$_stow_sh_real_path]:-$pkg_dir}" == "$pkg_dir" ]] || _stow_sh_shared_dirs+=("$dir")
    done
}

# Read the targets of a package into the named array, through the cache. The
# targets are the candidates, folded unless folding is disabled. The package
# need not be one of the run: the split of a fold point resolves others.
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
            stow_sh::__find_shared_dirs "$pkg_dir" "${_resolve_list[@]}"
            local -a _folded_list=() _fold_flags=("${_stow_sh_barrier_flags[@]}")
            local _shared_dir
            for _shared_dir in "${_stow_sh_shared_dirs[@]}"; do
                _fold_flags+=("--barrier=$_shared_dir")
            done
            stow_sh::__read_paths _folded_list stow_sh::fold_targets "${_fold_flags[@]}" \
                "$pkg_dir" -- "${_resolve_list[@]}" || return 1
            stow_sh::__new_result "$key"
            local -n _targets_new="$_stow_sh_result_name"
            _targets_new=("${_folded_list[@]}")
        else
            _stow_sh_resolve_cache["$key"]="${_stow_sh_resolve_cache["candidates:$pkg_dir"]}"
        fi
    fi
    local -n _targets_cached="${_stow_sh_resolve_cache[$key]}"
    _targets_out=("${_targets_cached[@]}")
}

# Drop the cached results of a package whose directory the run changed. A later
# operation on the same package then scans it again: one package can appear
# under both -R and -S.
#
# Usage: stow_sh::__forget_package pkg_dir
stow_sh::__forget_package() {
    local key
    for key in "candidates:$1" "targets:$1"; do
        [[ -z "${_stow_sh_resolve_cache[$key]+set}" ]] || unset "${_stow_sh_resolve_cache[$key]}"
    done
    # The single quotes keep unset from evaluating command substitutions in
    # the directory name.
    unset '_stow_sh_resolve_cache[candidates:$1]' '_stow_sh_resolve_cache[targets:$1]'
}
