# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# xdg.sh — XDG-aware fold barrier detection
#
# When XDG_* environment variables are set, their directories become fold
# barriers. Folding stops before symlinking an XDG directory as a whole —
# the XDG directory itself must be a real directory, but children inside
# it can still be folded normally.
#
# Only environment variables that are actually set are considered.
# No paths are hardcoded — barriers are derived purely from XDG_* values.
#
# Depends on: log.sh, path.sh (canonical paths)

# The XDG environment variables we check for fold barriers.
# Each value is resolved to an absolute path and compared to the stow target.
# We check all *_HOME vars — these are single directories.
# XDG_DATA_DIRS/XDG_CONFIG_DIRS are colon-separated search paths (system dirs)
# and are not relevant for stow targets, so they are excluded.
readonly _STOW_SH_XDG_VARS=(
    XDG_CONFIG_HOME
    XDG_DATA_HOME
    XDG_STATE_HOME
    XDG_CACHE_HOME
    XDG_BIN_HOME
    XDG_RUNTIME_DIR
)

# Compute XDG fold barrier paths relative to the stow target directory.
#
# For each set XDG_* variable, if its value is a subdirectory of the target,
# output the relative path from target to that directory. A symlink on the way
# gives the directory two such paths: the path as written, and the canonical
# path. A link at one of them would replace or hide the directory, so both are
# barriers. A user's ~/.config → /elsewhere has only the path as written.
#
# Usage: stow_sh::compute_xdg_barriers /absolute/target
# Output: relative barrier paths (e.g. ".config", ".local/share"), each
#         terminated by NUL
stow_sh::compute_xdg_barriers() {
    local target="$1"

    # Normalize target to absolute path with trailing slash for prefix matching
    stow_sh::__canonical_path "$target" missing
    # shellcheck disable=SC2154  # set by __canonical_path (path.sh)
    target="$_stow_sh_canonical"
    local target_prefix="${target%/}/"

    local var xdg_path canonical dir rel
    for var in "${_STOW_SH_XDG_VARS[@]}"; do
        [[ -n "${!var:-}" ]] || continue

        # The path as written, absolute and without "..", keeps its symlinks.
        stow_sh::__canonical_path "${!var}" lexical
        xdg_path="$_stow_sh_canonical"
        stow_sh::__canonical_path "${!var}" missing
        canonical="$_stow_sh_canonical"
        local -A barriers=()
        [[ "$canonical" != "$target_prefix"?* ]] || barriers["${canonical#"$target_prefix"}"]=1

        # The path as written can name the target through a symlink ($HOME, for
        # example), so compare each ancestor directory itself, not its name.
        dir="${xdg_path%/*}"
        while [[ -n "$dir" ]]; do
            [[ ! "$dir" -ef "$target" ]] || barriers["${xdg_path#"$dir"/}"]=1
            dir="${dir%/*}"
        done

        for rel in "${!barriers[@]}"; do
            stow_sh::log debug 2 "XDG barrier: $var=$xdg_path → relative '$rel'"
            printf '%s\0' "$rel"
        done
        [[ ${#barriers[@]} -gt 0 ]] || stow_sh::log debug 3 "XDG skip: $var=$xdg_path is not under target $target"
    done
}
