# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# exe — true if an executable is found in $PATH
#
# The argument after the dot is the binary name to look for.
#
# Usage: file##exe.nvim, file##exe.docker

stow_sh::condition::exe() {
    stow_sh::__join_words "$@"
    local name="$REPLY"
    stow_sh::log debug 3 "Checking for executable '$name' in PATH"
    command -v "$name" > /dev/null 2>&1
}
