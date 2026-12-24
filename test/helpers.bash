# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# helpers.bash — shared helpers of the test files
#
# The tests run on Linux, macOS and BSD, with GNU, BSD or BusyBox tools. A helper
# stands for each task where the tools of these platforms differ.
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

# Make a temporary directory and print its canonical path. The temporary
# directory of macOS lies below a symlink, and stow.sh reports canonical paths.
#
# Usage: dir="$(make_temp_dir)"
make_temp_dir() (
    cd "$(mktemp -d)" && pwd -P
)

# Print the path, the type (d, f, l) and the link content of a directory and of
# each path below it, without git metadata. The paths are relative to it.
#
# Usage: list_tree dir
list_tree() (
    cd "$1" || exit 1
    find . -path '*/.git' -prune -o -print0 | while IFS= read -r -d '' path; do
        if [[ -L "$path" ]]; then
            printf '%s l %s\n' "$path" "$(readlink "$path")"
        elif [[ -d "$path" ]]; then
            printf '%s d\n' "$path"
        else
            printf '%s f\n' "$path"
        fi
    done | sort
)

# Print the path, type, mode, owner, link count, times, size and link content of a
# directory and of each path below it.
#
# Usage: list_metadata dir
list_metadata() {
    if stat -c %n / > /dev/null 2>&1; then
        find "$1" -exec stat -c '%n|%F|%a|%u|%h|%y|%z|%s|%N' {} + | sort
    else
        find "$1" -exec stat -f '%N|%HT|%p|%u|%l|%Fm|%Fc|%z|%Y' {} + | sort
    fi
}

# Print each symlink below a directory that leads to nothing.
#
# Usage: find_dangling dir
find_dangling() {
    find "$1" -type l ! -exec test -e {} \; -print
}

# Skip a test that counts processes when stow.sh has to read each link alone.
#
# Usage: require_batch_readlink
require_batch_readlink() {
    [[ "${STOW_SH_PORTABLE:-}" != 1 ]] || skip "STOW_SH_PORTABLE=1 reads each link alone"
    ln -s a "$BATS_TEST_TMPDIR/batch1"
    ln -s b "$BATS_TEST_TMPDIR/batch2"
    [[ "$(readlink "$BATS_TEST_TMPDIR/batch1" "$BATS_TEST_TMPDIR/batch2" 2> /dev/null)" == $'a\nb' ]] \
        || skip "needs a readlink that takes more than one file"
}
