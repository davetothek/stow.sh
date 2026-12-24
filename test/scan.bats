#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

load helpers

setup() {
    source "$BATS_TEST_DIRNAME/../src/log.sh"
    source "$BATS_TEST_DIRNAME/../src/scan.sh"

    # Create a temporary package directory for testing
    TEST_PKG="$(mktemp -d)"
    mkdir -p "$TEST_PKG/sub/deep"
    touch "$TEST_PKG/file1.txt"
    touch "$TEST_PKG/file2.txt"
    touch "$TEST_PKG/sub/file3.txt"
    touch "$TEST_PKG/sub/deep/file4.txt"
}

teardown() {
    rm -rf "$TEST_PKG"
}

@test "scan_package returns all files recursively" {
    run as_lines stow_sh::scan_package "$TEST_PKG"
    [ "$status" -eq 0 ]
    # Should find: file1.txt, file2.txt, sub/file3.txt, sub/deep/file4.txt
    [[ "$output" == *"file1.txt"* ]]
    [[ "$output" == *"file2.txt"* ]]
    [[ "$output" == *"sub/file3.txt"* ]]
    [[ "$output" == *"sub/deep/file4.txt"* ]]
}

@test "scan_package returns only files, not directories" {
    run as_lines stow_sh::scan_package "$TEST_PKG"
    [ "$status" -eq 0 ]
    # Directories themselves should NOT appear in output
    while IFS= read -r line; do
        [[ -f "$line" ]]
    done <<< "$output"
}

@test "scan_package returns full paths" {
    run as_lines stow_sh::scan_package "$TEST_PKG"
    [ "$status" -eq 0 ]
    # Every line should start with the package dir path
    while IFS= read -r line; do
        [[ "$line" == "$TEST_PKG/"* ]]
    done <<< "$output"
}

@test "scan_package fails on non-existent directory" {
    run as_lines stow_sh::scan_package "/nonexistent/path"
    [ "$status" -eq 1 ]
}

@test "scan_package handles empty directory" {
    local empty_dir="$(mktemp -d)"
    run as_lines stow_sh::scan_package "$empty_dir"
    [ "$status" -eq 0 ]
    [ "$output" = "" ]
    rm -rf "$empty_dir"
}

@test "scan_package handles dotfiles" {
    touch "$TEST_PKG/.hidden"
    mkdir -p "$TEST_PKG/.config/app"
    touch "$TEST_PKG/.config/app/config.toml"

    run as_lines stow_sh::scan_package "$TEST_PKG"
    [ "$status" -eq 0 ]
    [[ "$output" == *".hidden"* ]]
    [[ "$output" == *".config/app/config.toml"* ]]
}

@test "scan_package handles annotated filenames" {
    touch "$TEST_PKG/file##os.linux"
    mkdir -p "$TEST_PKG/dir##shell.bash"
    touch "$TEST_PKG/dir##shell.bash/inner"

    run as_lines stow_sh::scan_package "$TEST_PKG"
    [ "$status" -eq 0 ]
    [[ "$output" == *"file##os.linux"* ]]
    [[ "$output" == *"dir##shell.bash"* ]]
    [[ "$output" == *"dir##shell.bash/inner"* ]]
}

@test "scan_package handles spaces in filenames" {
    touch "$TEST_PKG/file with spaces.txt"
    mkdir -p "$TEST_PKG/dir with spaces"
    touch "$TEST_PKG/dir with spaces/inner file.txt"

    run as_lines stow_sh::scan_package "$TEST_PKG"
    [ "$status" -eq 0 ]
    [[ "$output" == *"file with spaces.txt"* ]]
    [[ "$output" == *"dir with spaces/inner file.txt"* ]]
}

@test "scan_package returns file names with a newline" {
    local name
    local -a files
    for name in $'two\nlines' $'trailing\n' $'\nleading' $'dir\nname/file'; do
        mkdir -p "$(dirname "$TEST_PKG/odd/$name")"
        touch "$TEST_PKG/odd/$name"
        mapfile -d '' -t files < <(stow_sh::scan_package "$TEST_PKG/odd")
        [ "${#files[@]}" -eq 1 ]
        [ "${files[0]}" = "$TEST_PKG/odd/$name" ]
        rm -rf "$TEST_PKG/odd"
    done
}

@test "scan_package gives byte order, whatever the order on the disk" {
    local -a files=() sorted=()
    local name
    # No two names differ only in case: a disk can treat them as one.
    for name in m z a Y .b 10 9 'a b' a-b é _ d/x d.x; do
        mkdir -p "$(dirname "$TEST_PKG/order/$name")"
        touch "$TEST_PKG/order/$name"
    done
    mapfile -d '' -t files < <(stow_sh::scan_package "$TEST_PKG/order")
    mapfile -d '' -t sorted < <(printf '%s\0' "${files[@]}" | LC_ALL=C sort -z)
    [ "${#files[@]}" -eq 13 ]
    [ "${files[*]}" = "${sorted[*]}" ]
}
