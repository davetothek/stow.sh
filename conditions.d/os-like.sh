# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# os-like — true if the argument names the running OS or its family
#
# The argument is compared case-insensitively with ID and every word of
# ID_LIKE from os-release. os.sh owns the parsing and the cache.
#
# Usage: file##os-like.debian

stow_sh::condition::os-like() {
    stow_sh::log debug 3 "Checking OS family includes '$1'"
    stow_sh::__load_os_names
    # shellcheck disable=SC2154  # assigned in os.sh
    stow_sh::__os_name_in "$1" "${_stow_sh_os_family[@]}"
}
