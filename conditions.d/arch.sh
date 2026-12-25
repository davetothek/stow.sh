# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# arch — true if the argument names the processor architecture
#
# The argument is compared case-insensitively with `uname -m`. Systems give one
# architecture two names: arm64 (macOS, BSD) and aarch64 (Linux), amd64 (BSD) and
# x86_64 (Linux, macOS). Each name of a pair matches on all of them.
#
# The architecture is read once per run and cached.
#
# Usage: file##arch.arm64, file##arch.x86_64

# Architecture of this computer, as __arch_name gives it. Empty until the first
# evaluation.
_stow_sh_arch=""

# Give an architecture one name, in lowercase.
#
# Usage: stow_sh::__arch_name name
# Sets: REPLY
stow_sh::__arch_name() {
    REPLY="${1,,}"
    case "$REPLY" in
        arm64) REPLY=aarch64 ;;
        amd64) REPLY=x86_64 ;;
    esac
}

stow_sh::condition::arch() {
    local name="${1:-}"
    stow_sh::log debug 3 "Checking architecture equals '$name'"
    [[ -n "$name" ]] || return 1

    if [[ -z "$_stow_sh_arch" ]]; then
        stow_sh::__arch_name "$(uname -m 2> /dev/null)"
        _stow_sh_arch="$REPLY"
    fi
    stow_sh::__arch_name "$name"
    [[ "$REPLY" == "$_stow_sh_arch" ]]
}
