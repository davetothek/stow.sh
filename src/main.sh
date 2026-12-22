#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# main.sh — orchestrator for the stow.sh pipeline
#
# Parses arguments, sets up paths, computes XDG fold barriers, and runs
# each package through the scan → filter → fold → stow/unstow pipeline.
# This is the main entrypoint script executed by bin/stow.sh.
#
# Depends on: version.sh, log.sh, args.sh, conditions.sh, filter.sh,
#             scan.sh, fold.sh, xdg.sh, dotfiles.sh, stow.sh

set -euo pipefail

ROOT="${STOW_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
export STOW_ROOT="$ROOT"

# Source all required modules
source "$ROOT/src/version.sh"
source "$ROOT/src/log.sh"
source "$ROOT/src/path.sh"
source "$ROOT/src/args.sh"
source "$ROOT/src/conditions.sh"
source "$ROOT/src/filter.sh"
source "$ROOT/src/scan.sh"
source "$ROOT/src/fold.sh"
source "$ROOT/src/xdg.sh"
source "$ROOT/src/dotfiles.sh"
source "$ROOT/src/stow.sh"

# Load condition plugins (built-ins + user overrides)
stow_sh::load_condition_plugins

# Resolve a single package through the scan → filter → fold pipeline.
#
# Outputs resolved targets (one per line), relative to the package root.
#
# Usage: stow_sh::resolve_package [--no-fold] barrier_flags_var pkg_dir
#   --no-fold — skip the fold phase (used for unstow)
#   barrier_flags_var — name of an array variable holding --barrier=PATH flags
#   pkg_dir — absolute path to the package directory
# Output: one resolved target per line
stow_sh::resolve_package() {
    local skip_fold=false
    if [[ "${1:-}" == "--no-fold" ]]; then
        skip_fold=true
        shift
    fi

    local barrier_flags_var="$1"
    local pkg_dir
    pkg_dir="$(readlink -f "$2")"

    # Refer to the caller's barrier flag array by name
    local -n _barrier_flags="$barrier_flags_var"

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
    if [[ -n "$scan_output" ]]; then
        mapfile -t pkg_entries <<< "$scan_output"
    else
        pkg_entries=()
    fi

    if [[ ${#pkg_entries[@]} -eq 0 ]]; then
        stow_sh::log debug 1 "No entries found in package '$pkg_dir'"
        return 0
    fi

    local -a relative_entries=()
    local entry
    for entry in "${pkg_entries[@]}"; do
        relative_entries+=("${entry#"$pkg_dir"/}")
    done

    if [[ _stow_sh_debug_level -ge 3 ]]; then
        stow_sh::log debug 3 "Raw candidates (${#relative_entries[@]}):"
        local line
        for line in "${relative_entries[@]}"; do
            stow_sh::log debug 3 "  $line"
        done
    fi

    # Filter
    stow_sh::log debug 2 "Filtering candidates..."
    local -a filtered
    mapfile -t filtered < <(printf "%s\n" "${relative_entries[@]}" | stow_sh::filter_candidates "$pkg_dir")

    if [[ _stow_sh_debug_level -ge 3 ]]; then
        stow_sh::log debug 3 "Filtered candidates (${#filtered[@]}):"
        local line
        for line in "${filtered[@]}"; do
            stow_sh::log debug 3 "  $line"
        done
    fi

    # Fold (or pass through if folding disabled or skipped for unstow)
    local -a resolved
    if [[ "$skip_fold" == false ]] && ! stow_sh::is_folding_disabled; then
        stow_sh::log debug 2 "Resolving fold targets..."
        mapfile -t resolved < <(stow_sh::fold_targets \
            "${_barrier_flags[@]}" "$pkg_dir" \
            -- "${filtered[@]}")
    else
        resolved=("${filtered[@]}")
    fi

    # Output resolved targets. The explicit return keeps the status of the
    # last test out of the status of the function. A package that resolves
    # to nothing is a valid result, not a failure.
    local target
    for target in "${resolved[@]}"; do
        [[ -n "$target" ]] && printf "%s\n" "$target"
    done
    return 0
}

# Memoized front-end for resolve_package: sets _stow_sh_resolved.
#
# The conflict pre-flight and the apply pass resolve identical inputs —
# resolution reads only the package directory (scan/filter/fold), which
# neither pass mutates before resolving (--adopt moves files into the
# package only AFTER its resolution, and dry-run blocks it during
# pre-flight). Caching halves the scan → filter → fold work; restow,
# which resolves every package twice per pass, gains the most.
#
# The cache must live here in the parent shell: resolve_package is
# captured via $(...), so any global written inside it would be lost
# with the subshell.
#
# Usage: stow_sh::__resolve_package_cached [--no-fold] barrier_flags_var pkg_dir
# Sets: _stow_sh_resolved (newline-separated resolved targets, may be empty)
# Returns: resolve_package's status (failures are not cached)
declare -gA _stow_sh_resolve_cache=()
stow_sh::__resolve_package_cached() {
    local mode="fold"
    local -a flags=()
    if [[ "${1:-}" == "--no-fold" ]]; then
        mode="no-fold"
        flags+=("--no-fold")
        shift
    fi
    local barrier_flags_var="$1"
    local pkg_dir="$2"

    local key="$mode:$pkg_dir"
    if [[ -n "${_stow_sh_resolve_cache[$key]+x}" ]]; then
        _stow_sh_resolved="${_stow_sh_resolve_cache[$key]}"
        return 0
    fi

    local out
    if ! out="$(stow_sh::resolve_package "${flags[@]}" "$barrier_flags_var" "$pkg_dir")"; then
        return 1
    fi
    _stow_sh_resolve_cache["$key"]="$out"
    _stow_sh_resolved="$out"
}

# Resolve a package through the cache into the named array.
#
# Usage: stow_sh::__resolve_into array_name [--no-fold] barrier_flags_var pkg_dir
# Returns: 1 if resolution failed
stow_sh::__resolve_into() {
    local -n _into="$1"
    shift
    stow_sh::__resolve_package_cached "$@" || return 1
    _into=()
    if [[ -n "$_stow_sh_resolved" ]]; then
        mapfile -t _into <<< "$_stow_sh_resolved"
    fi
}

# Run one operation on one package. A restow is an unstow followed by a stow.
# Both target lists are resolved before the filesystem is touched.
#
# Usage: stow_sh::__apply_package stow|unstow|restow pkg_dir target_dir name
#   name — package name for the reports
# Returns: 0 on success, 1 on a resolution failure or an unresolved conflict
stow_sh::__apply_package() {
    local op="$1"
    local pkg_dir="$2"
    local target_dir="$3"
    local pkg="$4"
    local -a unstow_resolved=() stow_resolved=()

    stow_sh::log debug 1 "${op^}ing package: $pkg"

    # Unstow phase: skip folding (let __remove_link handle filesystem state)
    if [[ "$op" != stow ]]; then
        stow_sh::__resolve_into unstow_resolved --no-fold _stow_sh_barrier_flags "$pkg_dir" || return 1
    fi
    # Stow phase: use fold logic for optimal symlinks
    if [[ "$op" != unstow ]]; then
        stow_sh::__resolve_into stow_resolved _stow_sh_barrier_flags "$pkg_dir" || return 1
    fi

    case "$op" in
        restow)
            stow_sh::log debug 1 "Resolved ${#unstow_resolved[@]} unstow + ${#stow_resolved[@]} stow targets for restow of '$pkg'"
            stow_sh::report "+" "restow $pkg (${#stow_resolved[@]} targets)"
            ;;
        unstow)
            stow_sh::log debug 1 "Resolved ${#unstow_resolved[@]} targets for unstow of '$pkg'"
            stow_sh::report "-" "unstow $pkg (${#unstow_resolved[@]} targets)"
            ;;
        stow)
            stow_sh::log debug 1 "Resolved ${#stow_resolved[@]} targets for stow of '$pkg'"
            stow_sh::report "+" "stow $pkg (${#stow_resolved[@]} targets)"
            ;;
    esac

    local status=0
    case "$op" in
        restow) stow_sh::restow_package "$pkg_dir" "$target_dir" unstow_resolved stow_resolved || status=1 ;;
        unstow) stow_sh::unstow_package "$pkg_dir" "$target_dir" "${unstow_resolved[@]}" || status=1 ;;
        stow) stow_sh::stow_package "$pkg_dir" "$target_dir" "${stow_resolved[@]}" || status=1 ;;
    esac
    if [[ "$op" != unstow ]]; then
        # A stow can change the package directory: --adopt moves files in,
        # and a stale unfold moves files out. Drop the cached resolution, so
        # a later operation on the same package scans it again. One package
        # can appear under both -R and -S. The single quotes keep unset from
        # evaluating command substitutions in the directory name.
        if [[ "$_stow_sh_pkg_mutated" == true ]] && ! stow_sh::is_dry_run; then
            unset '_stow_sh_resolve_cache[fold:$pkg_dir]' '_stow_sh_resolve_cache[no-fold:$pkg_dir]'
        fi
    fi
    return "$status"
}

# Run every stow/unstow/restow operation once over the resolved package
# lists. Reads package lists via the args getters and fold barriers from the
# global _stow_sh_barrier_flags array, so it is self-contained and can be
# called twice (once for the conflict pre-flight, once to apply).
#
# Honors dry-run and pre-flight modes via the predicates in __create_link /
# __remove_link, so it never mutates the filesystem while either is set.
#
# Usage: stow_sh::__apply_operations target_dir
# Returns: 0 if all operations succeeded, 1 if any had an unresolved conflict
stow_sh::__apply_operations() {
    local target_dir="$1"
    local had_error=false
    local op i key pkg_dir
    local -a packages

    stow_sh::begin_pass
    for op in restow unstow stow; do
        mapfile -t packages < <("stow_sh::get_${op}_packages")
        for i in "${!packages[@]}"; do
            pkg_dir="${packages[i]}"
            [[ -z "$pkg_dir" ]] && continue
            key="$op:$i"
            stow_sh::__apply_package "$op" "$pkg_dir" "$target_dir" "${_stow_sh_package_names[$key]}" || had_error=true
        done
    done

    [[ "$had_error" == true ]] && return 1
    return 0
}

# Top-level entry point: parse → setup → resolve → stow/unstow/restow.
main() {
    stow_sh::parse_args "$@"
    stow_sh::log_setup "$(stow_sh::get_color_mode)" "$_stow_sh_debug_level"
    stow_sh::log debug 3 "Raw args: $*"

    stow_sh::log debug 2 "Setting up paths..."
    stow_sh::setup_paths

    local source_dir target_dir
    source_dir="$(stow_sh::get_source)"
    target_dir="$(stow_sh::get_target)"

    # Compute XDG fold barriers relative to the target directory. Global so
    # __apply_operations can pass them to resolve_package by name (nameref).
    declare -ga _stow_sh_barrier_flags=()
    if stow_sh::is_xdg_mode; then
        local -a xdg_barriers
        mapfile -t xdg_barriers < <(stow_sh::compute_xdg_barriers "$target_dir")
        local b
        for b in "${xdg_barriers[@]}"; do
            # Barriers are target-relative (e.g. ".config"); map them onto the
            # package directory that holds them ("dot-config") under --dotfiles.
            [[ -n "$b" ]] && _stow_sh_barrier_flags+=("--barrier=$(stow_sh::dotfiles_untranslate "$b")")
        done
        if [[ ${#_stow_sh_barrier_flags[@]} -gt 0 ]]; then
            stow_sh::log debug 1 "XDG fold barriers: ${xdg_barriers[*]}"
        fi
    fi

    # Count non-empty package names across all operations
    local -a all_packages
    mapfile -t all_packages < <(
        stow_sh::get_stow_packages
        stow_sh::get_unstow_packages
        stow_sh::get_restow_packages
    )
    local total=0 _p
    for _p in "${all_packages[@]}"; do
        [[ -n "$_p" ]] && total=$((total + 1))
    done
    if [[ "$total" -eq 0 ]]; then
        stow_sh::log error "No stow targets provided."
        stow_sh::usage 1
    fi

    # User-requested dry-run: show what would happen, never apply.
    if stow_sh::is_dry_run; then
        if ! stow_sh::__apply_operations "$target_dir"; then
            stow_sh::log error "Some operations would fail"
            exit 1
        fi
        stow_sh::log debug 1 "Dry-run complete"
        return 0
    fi

    # Phase 1 — conflict pre-flight. Run every operation mutation-free; if any
    # unresolved conflict exists, abort with ZERO changes. This is the
    # all-or-nothing guarantee GNU Stow provides: never leave a half-applied
    # tree. Conflicts resolvable by --force/--adopt are not flagged here.
    _stow_sh_preflight=true
    _stow_sh_dry_run=true
    local preflight_ok=true
    stow_sh::__apply_operations "$target_dir" || preflight_ok=false
    _stow_sh_dry_run=false
    _stow_sh_preflight=false

    if [[ "$preflight_ok" == false ]]; then
        stow_sh::log error "Aborting: the pre-flight reported the errors above — no changes made. For a conflict with an existing file, --force (overwrite) or --adopt (absorb it into the package) can resolve it."
        exit 1
    fi

    # Phase 2 — apply for real. A failure here is unexpected (e.g. a concurrent
    # filesystem change between the two passes) but still reported loudly.
    if ! stow_sh::__apply_operations "$target_dir"; then
        stow_sh::log error "Some operations failed"
        exit 1
    fi

    stow_sh::log debug 1 "All operations completed successfully"
}

main "$@"
