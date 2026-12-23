# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# helpers.bash — helpers for the NUL-delimited functions of src/
#
# bats keeps the output of `run` in a variable, and a variable cannot hold NUL.
# The helpers put lines in place of the NUL-terminated paths. A test with a
# newline in a name reads the NUL-delimited output itself, with mapfile -d ''.

# Run a command and print its NUL-terminated output as lines.
#
# Usage: as_lines command [args ...]
# Returns: the exit status of the command
as_lines() (
    set -o pipefail
    "$@" | tr '\0' '\n'
)

# Run stow_sh::filter_candidates with lines as input and output.
#
# Usage: filter_lines [pkg_dir] <<< "$paths"
# Returns: the exit status of the filter
filter_lines() (
    set -o pipefail
    tr '\n' '\0' | stow_sh::filter_candidates "$@" | tr '\0' '\n'
)
