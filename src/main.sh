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
#             scan.sh, fold.sh, xdg.sh, dotfiles.sh, resolve.sh, stow.sh,
#             list.sh, generate.sh

set -euo pipefail

ROOT="${STOW_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
export STOW_ROOT="$ROOT"

# Source all required modules. version.sh comes first, because it stops a Bash
# that is older than 4.4 before a later module uses its syntax.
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
source "$ROOT/src/resolve.sh"
source "$ROOT/src/stow.sh"
source "$ROOT/src/list.sh"
source "$ROOT/src/generate.sh"

# Load condition plugins (built-ins + user overrides)
stow_sh::load_condition_plugins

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
    _stow_sh_package_name="$pkg"

    # Unstow phase: skip folding (let __remove_link handle filesystem state)
    if [[ "$op" != stow ]]; then
        stow_sh::__candidates_into unstow_resolved "$pkg_dir" || return 1
    fi
    # Stow phase: use fold logic for optimal symlinks
    if [[ "$op" != unstow ]]; then
        stow_sh::__targets_into stow_resolved "$pkg_dir" || return 1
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
    # A stow can change the package directory: --adopt moves files in, and a
    # stale unfold moves files out.
    if [[ "$op" != unstow && "$_stow_sh_pkg_mutated" == true ]] && ! stow_sh::is_dry_run; then
        stow_sh::__forget_package "$pkg_dir"
    fi
    return "$status"
}

# Run every stow/unstow/restow operation once over the resolved package
# lists of args.sh. main() calls it twice: once for the conflict pre-flight,
# once to apply.
#
# The unstow of a package that the run does not link again comes first, so its
# links stand in the way of no other package. A package that the run also stows
# or restows is unstowed after the restows: the unstow of "-R p -D p" removes
# what the restow made.
#
# Honors dry-run and pre-flight modes via the predicates in __create_link /
# __remove_link, so it never mutates the filesystem while either is set.
#
# Usage: stow_sh::__apply_operations target_dir
# Returns: 0 if all operations succeeded, 1 if any had an unresolved conflict
stow_sh::__apply_operations() {
    local target_dir="$1"
    local had_error=false
    local phase op i key linked

    stow_sh::begin_pass
    for phase in unstow:false restow unstow:true stow; do
        op="${phase%%:*}"
        stow_sh::__op_array "$op"
        local -n pkg_dirs="$REPLY"
        for i in "${!pkg_dirs[@]}"; do
            if [[ "$op" == unstow ]]; then
                linked=false
                stow_sh::__is_linked_by_run "${pkg_dirs[i]}" && linked=true
                [[ "$linked" == "${phase#*:}" ]] || continue
            fi
            key="$op:$i"
            stow_sh::__apply_package "$op" "${pkg_dirs[i]}" "$target_dir" "${_stow_sh_package_names[$key]}" || had_error=true
        done
    done

    [[ "$had_error" == true ]] && return 1
    return 0
}

# Top-level entry point: parse → setup → resolve → stow/unstow/restow, or list.
#
# A completion script calls it with --complete-packages as the first argument. The
# words after it are an unfinished command line, so parse_args does not read them.
main() {
    if [[ "${1:-}" == --complete-packages ]]; then
        stow_sh::complete_packages "${@:2}"
        return 0
    fi

    stow_sh::parse_args "$@"
    stow_sh::log_setup "$_stow_sh_color_mode" "$_stow_sh_debug_level"
    stow_sh::log debug 3 "Raw args: $*"

    stow_sh::log debug 2 "Setting up paths..."
    stow_sh::setup_paths

    local target_dir="$_stow_sh_target"

    # The list action reads the disk and stops here. The dry-run mode is a second
    # barrier: no operation of stow.sh runs its command under it.
    if [[ ${#_stow_sh_list_packages[@]} -gt 0 ]]; then
        _stow_sh_dry_run=true
        stow_sh::list_packages "$target_dir" || exit 1
        return 0
    fi

    # Compute XDG fold barriers relative to the target directory.
    if stow_sh::is_xdg_mode; then
        local -a xdg_barriers
        mapfile -d '' -t xdg_barriers < <(stow_sh::compute_xdg_barriers "$target_dir")
        local b
        for b in "${xdg_barriers[@]}"; do
            # Barriers are target-relative (e.g. ".config"); map them onto the
            # package directory that holds them ("dot-config") under --dotfiles.
            stow_sh::__dotfiles_untranslate_var "$b"
            # shellcheck disable=SC2154  # set by __dotfiles_untranslate_var (dotfiles.sh)
            _stow_sh_barrier_flags+=("--barrier=$_stow_sh_duntrans")
        done
        if [[ ${#_stow_sh_barrier_flags[@]} -gt 0 ]]; then
            stow_sh::log debug 1 "XDG fold barriers: ${xdg_barriers[*]}"
        fi
    fi

    # setup_paths leaves no empty name in the package lists.
    if [[ $((${#_stow_sh_stow_packages[@]} + ${#_stow_sh_unstow_targets[@]} + ${#_stow_sh_restow_targets[@]})) -eq 0 ]]; then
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
    # tree. Conflicts that --force, --adopt, --defer or --override resolves are
    # not flagged here.
    _stow_sh_preflight=true
    _stow_sh_dry_run=true
    local preflight_ok=true
    stow_sh::__apply_operations "$target_dir" || preflight_ok=false
    _stow_sh_dry_run=false
    _stow_sh_preflight=false

    if [[ "$preflight_ok" == false ]]; then
        stow_sh::log error "Aborting: the pre-flight reported the errors above — no changes made. For a conflict with an existing file, --force (overwrite) or --adopt (absorb it into the package) can resolve it. For a link of another package, see --defer and --override."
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
