# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# list.sh — the list action: show what is at the link path of each file
#
# A list only reads. Nothing here calls an operation of stow.sh that records a
# claim, or that creates, moves or deletes a path. The state comes from the disk,
# not from a plan, so folding and the fold barriers have no part in it.
#
# Output: one record on each line of stdout, with a TAB between the fields:
#   STATE  PACKAGE  LINK-PATH  [DETAIL]
#
# Depends on: log.sh, args.sh (the package list and its names), path.sh,
#             conditions.sh (check_conditions), scan.sh, resolve.sh (link paths,
#             candidates), stow.sh (the owner of a link, cached link contents)

# Directory of a link path → its real path, with all symlinks resolved, and → the
# nearest symlink at or above it, below the target. The second value is empty if
# there is no symlink. The files of one directory share one lookup.
declare -gA _stow_sh_list_real_dirs=()
declare -gA _stow_sh_list_dir_links=()

# Directory symlink at the target → the canonical path that it leads to.
declare -gA _stow_sh_list_canonical=()

# List each package under the list action, in command-line order.
#
# Usage: stow_sh::list_packages target_dir
# Returns: 0 if each list is complete, 1 if a package could not be read
stow_sh::list_packages() {
    local target_dir="$1"
    local had_error=false i key
    # shellcheck disable=SC2154  # set by setup_paths (args.sh)
    for i in "${!_stow_sh_list_packages[@]}"; do
        key="list:$i"
        # shellcheck disable=SC2154  # set by setup_paths (args.sh)
        stow_sh::__list_package "${_stow_sh_list_packages[i]}" "$target_dir" "${_stow_sh_package_names[$key]}" || had_error=true
    done

    [[ "$had_error" == true ]] && return 1
    return 0
}

# Print one record for each file of a package that has a state.
#
# Usage: stow_sh::__list_package pkg_dir target_dir name
#   name — package name for the records
# Returns: 0 on success, 1 if the scan failed
stow_sh::__list_package() {
    local pkg_dir="$1" target_dir="$2" name="$3"
    stow_sh::log debug 1 "Listing package: $name"

    local -a candidates=() files=() entries=()
    stow_sh::__candidates_into candidates "$pkg_dir" || return 1
    stow_sh::__read_paths files stow_sh::__scan_sorted "$pkg_dir" || return 1

    local -A candidate_set=()
    local file kind link_path
    for file in "${candidates[@]}"; do
        candidate_set["$file"]=1
    done
    for file in "${files[@]}"; do
        file="${file#"$pkg_dir"/}"
        # The git filter always removes the metadata of the repository.
        [[ "$file" == .git/* && -z "${candidate_set[$file]+set}" ]] && continue
        entries+=("$file")
    done
    stow_sh::__prime_readlink_cache "$target_dir" "${entries[@]}"

    for file in "${entries[@]}"; do
        kind=ignored
        [[ -n "${candidate_set[$file]+set}" ]] && kind=candidate
        stow_sh::__link_rel "$file"
        # shellcheck disable=SC2154  # set by __link_rel (resolve.sh)
        link_path="${target_dir%/}/$_stow_sh_link_rel"
        stow_sh::__list_state "$pkg_dir/$file" "$link_path" "$pkg_dir" "$target_dir" "$kind"
        [[ -z "$_stow_sh_list_state" ]] \
            || stow_sh::__print_record "$_stow_sh_list_state" "$name" "$link_path" "$_stow_sh_list_detail"
    done
    return 0
}

# Scan a package and sort its files in byte order.
#
# Usage: stow_sh::__scan_sorted pkg_dir
# Output: absolute file paths, each terminated by NUL
# Returns: 1 if the scan failed
stow_sh::__scan_sorted() (
    set -o pipefail
    stow_sh::scan_package "$1" | LC_ALL=C sort -z
)

# Print one record. The color applies to the state only.
#
# Usage: stow_sh::__print_record state name link_path detail
#   detail — text that is safe to print, or an empty string
stow_sh::__print_record() {
    local state="$1" name link_path color
    stow_sh::__quote_control "$2"
    name="$_stow_sh_quoted"
    stow_sh::__quote_control "$3"
    link_path="$_stow_sh_quoted"

    # shellcheck disable=SC2154  # color state of log.sh
    if [[ "$_stow_sh_use_color" == true ]]; then
        case "$state" in
            linked | folded) color="$_stow_sh__c_info" ;;
            missing | stale) color="$_stow_sh__c_warn" ;;
            other | blocked) color="$_stow_sh__c_error" ;;
            *) color="$_stow_sh__c_debug" ;;
        esac
        printf -v state '%b%s%b' "$color" "$state" "$_stow_sh__c_reset"
    fi
    printf '%s\t%s\t%s%s\n' "$state" "$name" "$link_path" "${4:+$'\t'$4}"
}

# Quote a text that holds a control character, so that a record stays one line
# and a TAB only separates fields.
#
# Usage: stow_sh::__quote_control text
# Sets: _stow_sh_quoted
stow_sh::__quote_control() {
    _stow_sh_quoted="$1"
    [[ "$1" != *[[:cntrl:]]* ]] || printf -v _stow_sh_quoted '%q' "$1"
}

# Resolve a symlink at the target. The disk does not change during a list, so
# one readlink for each symlink is enough.
#
# Usage: stow_sh::__list_canonical link
# Sets: _stow_sh_canonical
stow_sh::__list_canonical() {
    if [[ -z "${_stow_sh_list_canonical[$1]+set}" ]]; then
        stow_sh::__canonical_path "$1"
        _stow_sh_list_canonical["$1"]="$_stow_sh_canonical"
    fi
    _stow_sh_canonical="${_stow_sh_list_canonical[$1]}"
}

# Find the place of a directory at the target.
#
# Usage: stow_sh::__list_place dir target_dir
# Sets: _stow_sh_list_real_dir — real path of the directory
#       _stow_sh_list_dir_link — the nearest symlink at or above the directory,
#           or an empty string
stow_sh::__list_place() {
    if [[ -z "${_stow_sh_list_real_dirs[$1]+set}" ]]; then
        local path="$1" real="$1" link=""
        while [[ "$path" != "$2" && "$path" != "/" ]]; do
            if [[ -L "$path" ]]; then
                link="$path"
                stow_sh::__list_canonical "$link"
                real="${_stow_sh_canonical%/}${1#"$link"}"
                break
            fi
            stow_sh::__parent_of "$path"
            # shellcheck disable=SC2154  # set by __parent_of (path.sh)
            path="$_stow_sh_parent"
        done
        _stow_sh_list_real_dirs["$1"]="$real"
        _stow_sh_list_dir_links["$1"]="$link"
    fi
    _stow_sh_list_real_dir="${_stow_sh_list_real_dirs[$1]}"
    _stow_sh_list_dir_link="${_stow_sh_list_dir_links[$1]}"
}

# Find the package whose fold point serves a path, if that package is certain (see
# __find_link_owner). A symlink of the user into a package is no fold point.
#
# Usage: stow_sh::__find_server link_path target_dir
# Sets: _stow_sh_link_owner — the package
#       _stow_sh_owner_label — its name for a message
#       _stow_sh_server_link — the directory symlink
# Returns: 0 if there is such a package, 1 otherwise
stow_sh::__find_server() {
    local link_path="$1" target_dir="$2"
    local dir
    stow_sh::__parent_of "$link_path"
    dir="$_stow_sh_parent"
    while [[ "$dir" != "$target_dir" && "$dir" != "/" ]]; do
        if [[ -L "$dir" ]]; then
            stow_sh::__list_canonical "$dir"
            _stow_sh_server_link="$dir"
            stow_sh::__find_link_owner "$_stow_sh_canonical" "$dir" "$target_dir" && return 0
        fi
        stow_sh::__parent_of "$dir"
        dir="$_stow_sh_parent"
    done
    return 1
}

# Check if the symlink at a link path leads to a file of the package. The common
# case compares the content with the one that stow writes, without a process.
#
# Two files of two packages can be hard links of each other, so -ef alone does
# not show which of them the symlink leads to.
#
# Usage: stow_sh::__leads_to_source link_path source_path real_dir
#   real_dir — real path of the directory that holds the symlink
# Returns: 0 if it does, 1 otherwise
stow_sh::__leads_to_source() {
    stow_sh::__readlink_cached "$1"
    stow_sh::__relpath "$3" "$2"
    # shellcheck disable=SC2154  # set by __readlink_cached and __relpath
    [[ "$_stow_sh_readlink" == "$_stow_sh_rel" ]] && return 0
    [[ "$1" -ef "$2" ]] || return 1
    stow_sh::__canonical_path "$1"
    [[ "$_stow_sh_canonical" == "$2" ]]
}

# Find the state of one file of a package.
#
# Usage: stow_sh::__list_state source_path link_path pkg_dir target_dir kind
#   source_path — canonical path of the file
#   kind — "candidate", or "ignored" for a file that a filter removes
# Sets: _stow_sh_list_state — an empty string if the file gets no record
#       _stow_sh_list_detail — the detail, or an empty string
stow_sh::__list_state() {
    local source_path="$1" link_path="$2" pkg_dir="$3" target_dir="$4" kind="$5"
    _stow_sh_list_state=""
    _stow_sh_list_detail=""

    local real_dir dir_link served=false via=""
    stow_sh::__parent_of "$link_path"
    stow_sh::__list_place "$_stow_sh_parent" "$target_dir"
    real_dir="$_stow_sh_list_real_dir"
    dir_link="$_stow_sh_list_dir_link"

    if [[ -L "$link_path" ]]; then
        if stow_sh::__leads_to_source "$link_path" "$source_path" "$real_dir"; then
            served=true
            # A symlink of the package itself, seen through a fold point.
            stow_sh::__is_within "$real_dir" "$pkg_dir" && via="$dir_link"
        fi
    elif [[ -n "$dir_link" && "${real_dir%/}/${link_path##*/}" == "$source_path" && -e "$link_path" ]]; then
        served=true
        via="$dir_link"
    fi
    if [[ -n "$via" ]]; then
        stow_sh::__quote_control "$via"
        via="via $_stow_sh_quoted"
    fi

    if [[ "$kind" == ignored ]]; then
        if [[ "$served" == true ]]; then
            _stow_sh_list_state=ignored
            _stow_sh_list_detail="$via"
        fi
        return 0
    fi

    local rel="${source_path#"$pkg_dir"/}"
    if ! stow_sh::check_conditions "$rel"; then
        if [[ "$served" == true ]]; then
            _stow_sh_list_state=stale
            _stow_sh_list_detail="condition false${via:+, $via}"
        else
            _stow_sh_list_state=skipped
            stow_sh::__quote_control "$rel"
            _stow_sh_list_detail="condition false: $_stow_sh_quoted"
        fi
    elif [[ "$served" == true ]]; then
        _stow_sh_list_state=linked
        [[ -z "$via" ]] || _stow_sh_list_state=folded
        _stow_sh_list_detail="$via"
    elif [[ -e "$link_path" || -L "$link_path" ]]; then
        stow_sh::__list_occupied "$link_path" "$pkg_dir" "$target_dir"
    else
        stow_sh::__list_absent "$link_path" "$target_dir" "$real_dir" "$dir_link"
    fi
    return 0
}

# Find the state of a link path that holds something other than the file.
#
# Usage: stow_sh::__list_occupied link_path pkg_dir target_dir
# Sets: _stow_sh_list_state, _stow_sh_list_detail
stow_sh::__list_occupied() {
    local link_path="$1" pkg_dir="$2" target_dir="$3"

    if stow_sh::__find_server "$link_path" "$target_dir"; then
        stow_sh::__quote_control "$_stow_sh_server_link"
        _stow_sh_list_detail="via $_stow_sh_quoted"
        _stow_sh_list_state=stale
        # shellcheck disable=SC2154  # set by __find_link_owner (stow.sh)
        if [[ "$_stow_sh_link_owner" != "$pkg_dir" ]]; then
            _stow_sh_list_state=other
            stow_sh::__quote_control "$_stow_sh_owner_label"
            _stow_sh_list_detail="package $_stow_sh_quoted, $_stow_sh_list_detail"
        fi
        return 0
    fi

    _stow_sh_list_state=blocked
    if [[ -L "$link_path" ]]; then
        stow_sh::__readlink_cached "$link_path"
        stow_sh::__quote_control "$_stow_sh_readlink"
        _stow_sh_list_detail="symlink -> $_stow_sh_quoted"
        stow_sh::__canonical_path "$link_path"
        stow_sh::__find_link_owner "$_stow_sh_canonical" "$link_path" "$target_dir" || return 0
        if [[ "$_stow_sh_link_owner" == "$pkg_dir" ]]; then
            _stow_sh_list_state=stale
            _stow_sh_list_detail="-> $_stow_sh_quoted"
        else
            _stow_sh_list_state=other
            stow_sh::__quote_control "$_stow_sh_owner_label"
            _stow_sh_list_detail="package $_stow_sh_quoted"
        fi
    elif [[ -d "$link_path" ]]; then
        _stow_sh_list_detail="directory"
    else
        _stow_sh_list_detail="file"
    fi
    return 0
}

# Find the state of a link path that holds nothing: a stow can make the link, or
# a path above it stands in the way.
#
# Usage: stow_sh::__list_absent link_path target_dir real_dir dir_link
#   real_dir, dir_link — the place of the parent directory (see __list_place)
# Sets: _stow_sh_list_state, _stow_sh_list_detail
stow_sh::__list_absent() {
    local link_path="$1" target_dir="$2" real_dir="$3" dir_link="$4"

    local dir="$link_path"
    while [[ "$dir" != "$target_dir" && "$dir" != "/" && ! -e "$dir" && ! -L "$dir" ]]; do
        stow_sh::__parent_of "$dir"
        dir="$_stow_sh_parent"
    done
    if [[ ! -d "$dir" && (-e "$dir" || -L "$dir") ]]; then
        stow_sh::__quote_control "$dir"
        _stow_sh_list_state=blocked
        _stow_sh_list_detail="$_stow_sh_quoted is not a directory"
        return 0
    fi

    _stow_sh_list_state=missing
    stow_sh::__is_in_source "$real_dir" "$target_dir" || return 0

    # A fold point comes apart for the link. Nothing else makes room for a link
    # in the source directory.
    if [[ -n "$dir_link" ]]; then
        stow_sh::__find_server "$link_path" "$target_dir" && return 0
        stow_sh::__list_canonical "$dir_link"
        stow_sh::__find_fold_package "$_stow_sh_canonical" "$dir_link" "$target_dir" && return 0
    fi
    stow_sh::__quote_control "${dir_link:-$link_path}"
    _stow_sh_list_state=blocked
    _stow_sh_list_detail="$_stow_sh_quoted is in the source directory"
    [[ -z "$dir_link" ]] || _stow_sh_list_detail="$_stow_sh_quoted leads into the source directory"
}
