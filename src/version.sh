# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# version.sh — version constant and the check of the Bash version
#
# Single source of truth for the stow.sh version string. bin/stow.sh, main.sh and
# the bundle load this file before any other module, so a Bash that is too old
# stops here with a message. macOS ships Bash 3.2 as /bin/bash. All syntax in this
# file, and before the point where it loads, must be valid there.
#
# No dependencies.

# Read by args.sh (--version / --help). shellcheck can't see cross-module use.
# shellcheck disable=SC2034
STOW_SH_VERSION="0.24.0"

# Check that a Bash version can run stow.sh, and print an error if it cannot.
#
# Usage: stow_sh::__check_bash_version major minor
# Returns: 0 for Bash 4.4 or later, 1 otherwise
stow_sh::__check_bash_version() {
    if [ "$1" -gt 4 ] || { [ "$1" -eq 4 ] && [ "$2" -ge 4 ]; }; then
        return 0
    fi
    echo "stow.sh needs Bash 4.4 or later (this is $1.$2)" >&2
    return 1
}

stow_sh::__check_bash_version "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}" || exit 1
