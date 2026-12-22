# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# os — true if the argument names the running OS
#
# The argument is compared case-insensitively with:
#   - ID from os-release (os.ubuntu)
#   - NAME from os-release
#   - the kernel name from `uname -s` (os.linux, os.darwin)
#
# ID_LIKE names the family of a distribution and belongs to the os-like
# condition (os-like.sh), which shares the parsed names below.
#
# os-release is parsed, not sourced. A missing file leaves the kernel name as
# the only match. The names are read once per run and cached.
#
# Usage: file##os.linux, file##os.arch

# Path of the os-release file.
: "${_stow_sh_os_release_file:=/etc/os-release}"

# Lowercased names of the running OS, and its ID and ID_LIKE words. Both are
# empty until the first evaluation.
_stow_sh_os_names=()
_stow_sh_os_family=()

# Fill _stow_sh_os_names and _stow_sh_os_family, once.
#
# Usage: stow_sh::__load_os_names
stow_sh::__load_os_names() {
    [[ ${#_stow_sh_os_names[@]} -eq 0 ]] || return 0

    local key value kernel
    local -a words

    if [[ -f "$_stow_sh_os_release_file" ]]; then
        while IFS='=' read -r key value || [[ -n "$key" ]]; do
            value="${value//[\"\']/}"
            value="${value,,}"
            [[ -n "$value" ]] || continue
            case "$key" in
                ID)
                    _stow_sh_os_names+=("$value")
                    _stow_sh_os_family+=("$value")
                    ;;
                NAME)
                    _stow_sh_os_names+=("$value")
                    ;;
                ID_LIKE)
                    read -r -a words <<< "$value"
                    _stow_sh_os_family+=("${words[@]}")
                    ;;
            esac
        done < "$_stow_sh_os_release_file"
    else
        stow_sh::log debug 2 "No os-release found at '$_stow_sh_os_release_file'"
    fi

    if kernel=$(uname -s 2> /dev/null); then
        _stow_sh_os_names+=("${kernel,,}")
    fi
}

# Succeed when the name equals one of the candidates, ignoring its case.
#
# Usage: stow_sh::__os_name_in name [candidate ...]
stow_sh::__os_name_in() {
    local name="${1,,}" candidate
    shift
    for candidate in "$@"; do
        [[ "$candidate" == "$name" ]] && return 0
    done
    return 1
}

stow_sh::condition::os() {
    stow_sh::log debug 3 "Checking OS equals '$1'"
    stow_sh::__load_os_names
    stow_sh::__os_name_in "$1" "${_stow_sh_os_names[@]}"
}
