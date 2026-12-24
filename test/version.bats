#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# Tests for src/version.sh — the check of the Bash version, and the way that each
# entry point reaches it

load helpers

ROOT="$BATS_TEST_DIRNAME/.."

@test "__check_bash_version accepts Bash 4.4 and later" {
    source "$ROOT/src/version.sh"
    local version
    for version in "4 4" "4 10" "5 0" "5 2" "10 0"; do
        # shellcheck disable=SC2086
        run stow_sh::__check_bash_version $version
        [ "$status" -eq 0 ]
        [ -z "$output" ]
    done
}

@test "__check_bash_version refuses an older Bash with a message" {
    source "$ROOT/src/version.sh"
    local version
    for version in "3 2" "4 0" "4 3" "3 9"; do
        # shellcheck disable=SC2086
        run stow_sh::__check_bash_version $version
        [ "$status" -eq 1 ]
        [ "$output" = "stow.sh needs Bash 4.4 or later (this is ${version/ /.})" ]
    done
}

@test "each entry point stops a Bash that is too old before it loads a module" {
    local copy="$BATS_TEST_TMPDIR/copy" entry expected
    mkdir "$copy"
    cp -R "$ROOT/bin" "$ROOT/src" "$ROOT/scripts" "$ROOT/conditions.d" "$copy/"
    # A copy that refuses each Bash. The modules after the check fail to load.
    sed -e 's/-gt 4 /-gt 99 /' -e 's/-eq 4 /-eq 99 /' "$ROOT/src/version.sh" > "$copy/src/version.sh"
    printf 'echo "log.sh loaded"\n' > "$copy/src/log.sh"
    "$copy/scripts/bundle.sh" "$copy/bundle.sh" > /dev/null

    expected="stow.sh needs Bash 4.4 or later (this is ${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]})"
    for entry in bin/stow.sh src/main.sh bundle.sh; do
        run "$copy/$entry" --version
        [ "$status" -eq 1 ]
        [ "$output" = "$expected" ]
    done
}

@test "bin/stow.sh finds its modules through a chain of symlinks" {
    local dir
    dir="$(make_temp_dir)"
    mkdir -p "$dir/bin" "$dir/share/deep"
    ln -s "$BATS_TEST_DIRNAME/../bin/stow.sh" "$dir/share/deep/stow"
    ln -s ../share/deep "$dir/bin/deep"
    ln -s deep/stow "$dir/bin/stow"

    run "$dir/bin/stow" --version
    [ "$status" -eq 0 ]
    [[ "$output" == "stow.sh version "* ]]
    cd "$dir/bin"
    run ./stow --version
    [ "$status" -eq 0 ]
    CDPATH=/ run bash stow --version
    [ "$status" -eq 0 ]
    rm -rf "$dir"
}
