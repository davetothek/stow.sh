# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# host — true if the argument names this computer
#
# The argument is compared case-insensitively with:
#   - the full name from `uname -n` (host.thor.example.com)
#   - the part of that name before the first dot (host.thor)
#   - the local name from scutil on macOS, because a network can change the name
#     that uname gives there
#
# The dots of a name separate the arguments of a condition, so
# __join_words puts the name together again. The names are read once per run and cached.
#
# Usage: file##host.thor, dir##host.thor/

# Lowercased names of this computer. Empty until the first evaluation.
_stow_sh_host_names=()

# Fill _stow_sh_host_names, once.
#
# Usage: stow_sh::__load_host_names
stow_sh::__load_host_names() {
    [[ ${#_stow_sh_host_names[@]} -eq 0 ]] || return 0

    local name
    if name=$(uname -n 2> /dev/null) && [[ -n "$name" ]]; then
        name="${name,,}"
        _stow_sh_host_names+=("$name" "${name%%.*}")
    fi
    if command -v scutil > /dev/null 2>&1 \
        && name=$(scutil --get LocalHostName 2> /dev/null) && [[ -n "$name" ]]; then
        _stow_sh_host_names+=("${name,,}")
    fi
    # An unknown name matches no argument, and the next evaluation does not ask again.
    [[ ${#_stow_sh_host_names[@]} -gt 0 ]] || _stow_sh_host_names=("")
}

stow_sh::condition::host() {
    stow_sh::__join_words "$@"
    local name="$REPLY" candidate
    stow_sh::log debug 3 "Checking host name equals '$name'"
    [[ -n "$name" ]] || return 1

    stow_sh::__load_host_names
    for candidate in "${_stow_sh_host_names[@]}"; do
        [[ "$candidate" == "${name,,}" ]] && return 0
    done
    return 1
}
