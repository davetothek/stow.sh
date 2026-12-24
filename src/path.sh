# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# path.sh — path and directory helpers
#
# Pure-bash counterparts of dirname, realpath, realpath --relative-to, and ls -A.
# They need no tool that a platform can lack, and a subprocess for each path is
# too slow in the per-target hot loops. __canonical_path runs one readlink for
# each symlink on the way, and none for a path without a symlink.
#
# A helper that computes a value sets a _stow_sh_* variable, because a
# command substitution would fork. The next call overwrites the variable, so
# a caller that needs the value later copies it.
#
# Depends on: nothing

# Check if the run must not use an option that only some platforms have.
# STOW_SH_PORTABLE=1 is a test hook: it selects the fallback on each platform.
#
# Usage: stow_sh::__is_portable
# Returns: 0 if only the fallbacks may run, 1 otherwise
stow_sh::__is_portable() {
    [[ "${STOW_SH_PORTABLE:-}" == 1 ]]
}

# Read the content of a symlink: sets _stow_sh_link_text, or the empty string if
# the path is not a symlink.
#
# -n keeps readlink from adding a newline, and "read" takes all bytes up to the
# end of the output. A command substitution would drop a newline at the end of
# the content.
#
# Usage: stow_sh::__read_link /path/to/symlink
#        echo "$_stow_sh_link_text"
stow_sh::__read_link() {
    IFS= read -r -d '' _stow_sh_link_text < <(readlink -n -- "$1") || true
}

# Number of symlinks that the resolution of one path follows at most. Linux has
# the same limit, so a path beyond it cannot be opened.
readonly _STOW_SH_MAX_SYMLINKS=40

# Make a path absolute and canonical: sets _stow_sh_canonical, or the empty
# string if the path cannot be resolved.
#
# The mode decides what happens to symlinks and to missing components:
#   parents — resolve all symlinks. Each component except the last must exist, and
#             a component with a "/" after it must be a directory. This is
#             `readlink -f`.
#   missing — resolve all symlinks. Any component can be missing. A symlink of a
#             loop stays as it is. This is `realpath -m`.
#   lexical — keep the symlinks, and do not read the disk. This is
#             `realpath -ms`.
#
# Usage: stow_sh::__canonical_path /path/to/file [parents|missing|lexical]
#        echo "$_stow_sh_canonical"
stow_sh::__canonical_path() {
    local rest="$1" mode="${2:-parents}"
    local resolved="" name links=0
    _stow_sh_canonical=""
    [[ -n "$rest" ]] || return 0

    if [[ "$rest" != /* ]]; then
        IFS= read -r -d '' resolved < <(pwd -P) || true
        resolved="${resolved%$'\n'}"
        [[ -n "$resolved" ]] || return 0
        resolved="${resolved%/}"
    fi

    # resolved holds the finished part, without a "/" at the end: the root is the
    # empty string. rest holds the components to go, with the "/" before each.
    while true; do
        rest="${rest#"${rest%%[!/]*}"}"
        [[ -n "$rest" ]] || break
        name="${rest%%/*}"
        rest="${rest#"$name"}"
        case "$name" in
            .) continue ;;
            ..)
                resolved="${resolved%/*}"
                continue
                ;;
        esac

        if [[ "$mode" != lexical && -L "$resolved/$name" ]]; then
            links=$((links + 1))
            if [[ $links -le $_STOW_SH_MAX_SYMLINKS ]]; then
                stow_sh::__read_link "$resolved/$name"
                [[ -n "$_stow_sh_link_text" ]] || return 0
                rest="$_stow_sh_link_text$rest"
                [[ "$rest" != /* ]] || resolved=""
                continue
            fi
            [[ "$mode" == missing ]] || return 0
        elif [[ "$mode" == parents ]]; then
            if [[ -e "$resolved/$name" ]]; then
                [[ -z "$rest" || -d "$resolved/$name" ]] || return 0
            else
                # Only the last component can be missing. In a directory without
                # search permission, nothing shows that it is.
                [[ "$rest" != *[!/]* && -x "${resolved:-/}" ]] || return 0
            fi
        fi
        resolved+="/$name"
    done
    _stow_sh_canonical="${resolved:-/}"
}

# Pure-bash dirname: sets _stow_sh_parent to the parent of $1.
#
# Handles absolute and relative paths: "/a/b" → "/a", "/a" → "/", "a/b" → "a",
# "a" → ".".
#
# Usage: stow_sh::__parent_of "/path/to/file"
#        echo "$_stow_sh_parent"
stow_sh::__parent_of() {
    if [[ "$1" == */* ]]; then
        _stow_sh_parent="${1%/*}"
        _stow_sh_parent="${_stow_sh_parent:-/}"
    else
        _stow_sh_parent="."
    fi
}

# Pure-bash relative path: sets _stow_sh_rel to the path of $2 relative to
# directory $1. Both inputs must be canonical absolute paths (no symlink
# components, no . or ..), because the comparison is textual. __canonical_path
# makes such a path.
#
# Usage: stow_sh::__relpath "/home/u/target/.config" "/home/u/pkgs/big/file"
#        echo "$_stow_sh_rel"   # → "../../pkgs/big/file"
stow_sh::__relpath() {
    # The root directory is the empty string here, so "$from"/* matches each
    # absolute path and the walk ends there at the latest.
    local from="${1%/}" to="${2%/}"
    local up=""
    while [[ "$to" != "$from" && "$to" != "$from"/* ]]; do
        up+="../"
        from="${from%/*}"
    done
    local rest="${to#"$from"}"
    rest="${rest#/}"
    local rel="${up}${rest}"
    rel="${rel%/}"
    _stow_sh_rel="${rel:-.}"
}

# Check if a path is a directory itself or lies below it. The comparison is
# textual and stops at a path boundary: "/p/vim-extra" is not within "/p/vim".
# Each absolute path is within "/". No path is within an empty directory name.
#
# Usage: stow_sh::__is_within path dir
# Returns: 0 if path is dir or below dir, 1 otherwise
stow_sh::__is_within() {
    [[ -n "$2" && ("$1" == "$2" || "$1" == "${2%/}"/*) ]]
}

# Record each ancestor directory of a path as a key in an associative array,
# nearest first. The walk stops before "." and "/", and before the optional
# stop directory. The path itself is not recorded.
#
# The walk ends at a directory that the array already holds, because an
# earlier walk recorded the ancestors of that directory too. The caller must
# use the same stop directory for all calls on one array.
#
# Usage: stow_sh::__mark_ancestors path set_name [stop_dir]
#   set_name — name of the associative array
stow_sh::__mark_ancestors() {
    local -n _ancestor_set="$2"
    local stop_dir="${3:-.}"

    stow_sh::__parent_of "$1"
    while [[ "$_stow_sh_parent" != "$stop_dir" && "$_stow_sh_parent" != "." && "$_stow_sh_parent" != "/" ]]; do
        [[ -n "${_ancestor_set[$_stow_sh_parent]+set}" ]] && break
        _ancestor_set["$_stow_sh_parent"]=1
        stow_sh::__parent_of "$_stow_sh_parent"
    done
    return 0
}

# Check if an associative array holds any ancestor directory of a path. The
# walk stops before ".", "/", and the optional stop directory. On success,
# _stow_sh_parent is the nearest ancestor that the array holds.
#
# Usage: stow_sh::__has_ancestor_in path set_name [stop_dir]
#   set_name — name of the associative array
# Returns: 0 if at least one ancestor is a key, 1 otherwise
stow_sh::__has_ancestor_in() {
    local -n _lookup_set="$2"
    local stop_dir="${3:-.}"

    stow_sh::__parent_of "$1"
    while [[ "$_stow_sh_parent" != "$stop_dir" && "$_stow_sh_parent" != "." && "$_stow_sh_parent" != "/" ]]; do
        [[ -n "${_lookup_set[$_stow_sh_parent]+set}" ]] && return 0
        stow_sh::__parent_of "$_stow_sh_parent"
    done
    return 1
}

# List the entries of a directory: sets the array _stow_sh_entries.
#
# Each element is "$1/<name>". The list holds hidden entries and dangling
# symlinks, and never "." or "..". Visible entries come first, then hidden
# ones, each group in glob order. A missing or empty directory gives an empty
# array.
#
# `for entry in "${_stow_sh_entries[@]}"` expands the array one time, before
# the first iteration. A loop body can therefore list other directories, and
# recurse, without a copy of the array.
#
# Usage: stow_sh::__list_dir /path/to/dir
stow_sh::__list_dir() {
    local entry name
    _stow_sh_entries=()
    for entry in "$1"/* "$1"/.*; do
        name="${entry##*/}"
        [[ "$name" == "." || "$name" == ".." ]] && continue
        # A glob without a match stays as literal text
        [[ -e "$entry" || -L "$entry" ]] || continue
        _stow_sh_entries+=("$entry")
    done
}

# One known entry for each directory that __is_dir_empty listed.
declare -gA _stow_sh_dir_witness=()

# Check if a directory is empty.
#
# A caller that deletes the entries of a directory one by one asks after each
# deletion, and a full listing each time is quadratic. The function therefore
# remembers one entry, and lists the directory again only when that entry is
# gone. The last entry of the list is the one that a deletion in glob order
# reaches last.
#
# Usage: stow_sh::__is_dir_empty /path/to/dir
# Returns: 0 if empty, 1 if it has an entry or is not a directory
stow_sh::__is_dir_empty() {
    [[ -d "$1" ]] || return 1
    local witness="${_stow_sh_dir_witness[$1]:-}"
    [[ -n "$witness" && (-e "$witness" || -L "$witness") ]] && return 1

    stow_sh::__list_dir "$1"
    [[ ${#_stow_sh_entries[@]} -eq 0 ]] && return 0
    _stow_sh_dir_witness["$1"]="${_stow_sh_entries[-1]}"
    return 1
}
