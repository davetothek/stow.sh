# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# os — true if the argument names the running OS
#
# The argument is compared case-insensitively with:
#   - ID and every word of ID_LIKE from os-release (os.ubuntu, os.debian)
#   - NAME from os-release
#   - the kernel name from `uname -s` (os.linux, os.darwin)
#
# os-release is parsed, not sourced. A missing file leaves the kernel name as
# the only match. The names are read once per run and cached.
#
# Usage: file##os.linux, file##os.arch

# Path of the os-release file.
: "${_stow_sh_os_release_file:=/etc/os-release}"

# Lowercased names of the running OS; empty until the first evaluation.
_stow_sh_os_names=()

# Fill _stow_sh_os_names from os-release and uname.
#
# Usage: stow_sh::__load_os_names
stow_sh::__load_os_names() {
    local key value kernel
    local -a words

    if [[ -f "$_stow_sh_os_release_file" ]]; then
        while IFS='=' read -r key value || [[ -n "$key" ]]; do
            value="${value//[\"\']/}"
            value="${value,,}"
            case "$key" in
                ID | NAME)
                    [[ -n "$value" ]] && _stow_sh_os_names+=("$value")
                    ;;
                ID_LIKE)
                    read -r -a words <<< "$value"
                    _stow_sh_os_names+=("${words[@]}")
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

stow_sh::condition::os() {
    local name="${1,,}"
    stow_sh::log debug 3 "Checking OS equals '$name'"

    [[ ${#_stow_sh_os_names[@]} -gt 0 ]] || stow_sh::__load_os_names

    local os
    for os in "${_stow_sh_os_names[@]}"; do
        [[ "$os" == "$name" ]] && return 0
    done
    return 1
}
