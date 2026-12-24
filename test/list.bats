#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen
#
# Tests for list.sh — the list action (-L), run through the bin/stow.sh
# entrypoint. Each test has its own source, target and home directory.

STOW_SH="$BATS_TEST_DIRNAME/../bin/stow.sh"

setup() {
    TEST_DIR="$(cd "$(mktemp -d)" && pwd -P)"
    SOURCE_DIR="$TEST_DIR/dotfiles"
    TARGET_DIR="$TEST_DIR/home"
    PKG="$SOURCE_DIR/pkg"
    mkdir -p "$PKG" "$TARGET_DIR"
    export HOME="$TARGET_DIR"
    unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_BIN_HOME XDG_RUNTIME_DIR
}

teardown() {
    cd "$BATS_TEST_DIRNAME"
    chmod -R u+w "$TEST_DIR"
    rm -rf "$TEST_DIR"
}

# Create files with their parent directories. The content is the path.
put() {
    local file
    for file in "$@"; do
        mkdir -p "${file%/*}"
        printf '%s\n' "$file" > "$file"
    done
}

# Run stow.sh on the directories of the test.
stow() {
    "$STOW_SH" -d "$SOURCE_DIR" -t "$TARGET_DIR" "$@"
}

# Print each path below the test directory with its type, mode, owner, times and
# link text, and the checksum of each file.
snapshot() {
    find "$TEST_DIR" -printf '%p|%y|%m|%u|%n|%T@|%C@|%s|%l\n' | LC_ALL=C sort
    find "$TEST_DIR" -type f -exec cksum {} + | LC_ALL=C sort
}

# Run a list and check that it leaves each path as it is. Sets status, output.
list() {
    local before after
    before="$(snapshot)"
    run --separate-stderr stow -L "$@"
    after="$(snapshot)"
    diff <(echo "$before") <(echo "$after")
}

# Check that a list of the package gives exactly the records of the arguments,
# without the package name: "STATE PATH [DETAIL]" with TAB, below the target.
expect() {
    local record expected=""
    for record in "$@"; do
        record="${record/$'\t'/$'\t'pkg$'\t'"$TARGET_DIR/"}"
        expected+="${expected:+$'\n'}$record"
    done
    [ "$status" -eq 0 ]
    diff <(echo "$expected") <(echo "$output")
    [ -z "$stderr" ]
}

bats_require_minimum_version 1.5.0

# --- One test for each state ---

@test "list: linked — a link that stow made, and an absolute link" {
    put "$PKG/.rc" "$PKG/.abs"
    ln -s "$PKG/.abs" "$TARGET_DIR/.abs"
    stow -G pkg
    list -G pkg
    expect $'linked\t.abs' $'linked\t.rc'
}

@test "list: folded — the fold point gives the detail" {
    put "$PKG/app/sub/rc"
    stow -G pkg
    [ -L "$TARGET_DIR/app" ]
    list -G pkg
    expect $'folded\tapp/sub/rc\tvia '"$TARGET_DIR/app"
}

@test "list: folded — a fold point with an annotation" {
    put "$PKG/app##!no/rc"
    stow -G pkg
    [ -L "$TARGET_DIR/app" ]
    list -G pkg
    expect $'folded\tapp/rc\tvia '"$TARGET_DIR/app"
}

@test "list: missing — an empty target, and stow makes each link" {
    put "$PKG/.rc" "$PKG/app/rc"
    list -G pkg
    expect $'missing\t.rc' $'missing\tapp/rc'
    run stow -G --no-folding -n pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD link $TARGET_DIR/.rc"* ]]
    [[ "$output" == *"WOULD link $TARGET_DIR/app/rc"* ]]
}

@test "list: missing — below a fold point of another package" {
    put "$PKG/app/mine" "$SOURCE_DIR/extra/app/theirs"
    stow -G extra
    list -G pkg
    expect $'missing\tapp/mine'
    stow -G pkg
    list -G pkg
    expect $'linked\tapp/mine'
}

@test "list: stale — a link to another variant" {
    put "$PKG/.rc##no" "$PKG/.rc##!no"
    ln -s "../dotfiles/pkg/.rc##no" "$TARGET_DIR/.rc"
    list -G pkg
    expect $'stale\t.rc\t-> ../dotfiles/pkg/.rc##no' $'stale\t.rc\tcondition false'
    stow -G -R pkg
    list -G pkg
    expect $'linked\t.rc' $'skipped\t.rc\tcondition false: .rc##no'
}

@test "list: stale — a false condition behind a fold point" {
    put "$PKG/app##no/rc"
    ln -s "../dotfiles/pkg/app##no" "$TARGET_DIR/app"
    list -G pkg
    expect $'stale\tapp/rc\tcondition false, via '"$TARGET_DIR/app"
    stow -G -R pkg
    list -G pkg
    expect $'skipped\tapp/rc\tcondition false: app##no/rc'
}

@test "list: stale — a fold point that serves another variant" {
    put "$PKG/app/rc##!no"
    ln -s "../dotfiles/pkg/app" "$TARGET_DIR/app"
    put "$PKG/app/rc"
    list -G -I app/rc pkg
    expect $'ignored\tapp/rc\tvia '"$TARGET_DIR/app" $'stale\tapp/rc\tvia '"$TARGET_DIR/app"
}

@test "list: blocked — a fold point whose directory left the package" {
    put "$PKG/app/rc"
    stow -G pkg
    mv "$PKG/app" "$PKG/app##!no"
    [ ! -e "$TARGET_DIR/app" ] && [ -L "$TARGET_DIR/app" ]
    list -G pkg
    expect $'blocked\tapp/rc\t'"$TARGET_DIR/app is not a directory"
    run stow -G -n -R pkg
    [ "$status" -eq 1 ]
}

@test "list: blocked — a symlink of the user to another directory of the package" {
    put "$PKG/app/rc" "$PKG/app/more" "$PKG/lib/rc"
    ln -s ../dotfiles/pkg/lib "$TARGET_DIR/app"
    list -G -I 'lib/*' pkg
    expect $'blocked\tapp/more\t'"$TARGET_DIR/app leads into the source directory" $'blocked\tapp/rc\tfile'
    run stow -G -n -R -I 'lib/*' pkg
    [ "$status" -eq 1 ]
}

@test "list: other — a link of another package" {
    put "$PKG/.rc" "$SOURCE_DIR/extra/.rc"
    stow -G extra
    list -G pkg
    expect $'other\t.rc\tpackage extra'
}

@test "list: other — a file behind a fold point, of a nested package that the run names" {
    put "$PKG/app/rc" "$SOURCE_DIR/tools/vim/app/rc"
    stow -G tools/vim
    [ -L "$TARGET_DIR/app" ]
    list -G pkg tools/vim
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = $'other\tpkg\t'"$TARGET_DIR/app/rc"$'\tpackage tools/vim, via '"$TARGET_DIR/app" ]
    [ "${lines[1]}" = $'folded\tvim\t'"$TARGET_DIR/app/rc"$'\tvia '"$TARGET_DIR/app" ]
    [ "${#lines[@]}" -eq 2 ]
}

@test "list: other — a symlink of another package behind its fold point" {
    put "$PKG/app/rc" "$SOURCE_DIR/extra/app/real"
    ln -s real "$SOURCE_DIR/extra/app/rc"
    stow -G extra
    list -G pkg
    expect $'other\tapp/rc\tpackage extra, via '"$TARGET_DIR/app"
}

@test "list: other — the file of the other package is a hard link of this one" {
    put "$PKG/.rc" "$PKG/app/rc"
    mkdir -p "$SOURCE_DIR/extra/app"
    ln "$PKG/.rc" "$SOURCE_DIR/extra/.rc"
    ln "$PKG/app/rc" "$SOURCE_DIR/extra/app/rc"
    stow -G extra
    list -G pkg
    expect $'other\t.rc\tpackage extra' $'other\tapp/rc\tpackage extra, via '"$TARGET_DIR/app"
}

@test "list: blocked — a file, a directory, a hard link and a symlink of the user" {
    put "$PKG/dir" "$PKG/file" "$PKG/hard" "$PKG/sym" "$TARGET_DIR/file" "$TARGET_DIR/dir/x"
    ln "$PKG/hard" "$TARGET_DIR/hard"
    ln -s nowhere "$TARGET_DIR/sym"
    list -G pkg
    expect $'blocked\tdir\tdirectory' $'blocked\tfile\tfile' $'blocked\thard\tfile' \
        $'blocked\tsym\tsymlink -> nowhere'
}

@test "list: blocked — a hand-made link into a nested directory" {
    put "$PKG/.rc" "$SOURCE_DIR/tools/vim/.rc"
    ln -s ../dotfiles/tools/vim/.rc "$TARGET_DIR/.rc"
    list -G pkg
    expect $'blocked\t.rc\tsymlink -> ../dotfiles/tools/vim/.rc'
}

@test "list: blocked — a parent that is a file, or a dangling symlink" {
    put "$PKG/app/sub/rc" "$PKG/gone/rc" "$TARGET_DIR/app"
    ln -s nowhere "$TARGET_DIR/gone"
    list -G pkg
    expect $'blocked\tapp/sub/rc\t'"$TARGET_DIR/app is not a directory" \
        $'blocked\tgone/rc\t'"$TARGET_DIR/gone is not a directory"
}

@test "list: blocked — a link path in the source directory" {
    put "$PKG/app/rc" "$PKG/dotfiles/pkg/rc" "$SOURCE_DIR/extra/other/x"
    ln -s ../dotfiles/extra/other "$TARGET_DIR/app"
    run --separate-stderr "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TEST_DIR" -L pkg
    [ "$status" -eq 0 ]
    [ "${lines[1]}" = $'blocked\tpkg\t'"$PKG/rc"$'\t'"$PKG/rc is in the source directory" ]
    run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TEST_DIR" -n pkg
    [ "$status" -eq 1 ]

    rm -r "$PKG/dotfiles"
    list -G pkg
    expect $'blocked\tapp/rc\t'"$TARGET_DIR/app leads into the source directory"
    run stow -G -n pkg
    [ "$status" -eq 1 ]
}

@test "list: skipped — a false variant next to the linked true one" {
    put "$PKG/.rc##no" "$PKG/.rc##!no"
    stow -G pkg
    list -G pkg
    expect $'linked\t.rc' $'skipped\t.rc\tcondition false: .rc##no'
}

@test "list: ignored — a link and a fold point from before the filter" {
    put "$PKG/.rc" "$PKG/app/keep" "$PKG/app/log"
    stow -G pkg
    list -G -I .rc -I app/log pkg
    expect $'ignored\t.rc' $'folded\tapp/keep\tvia '"$TARGET_DIR/app" \
        $'ignored\tapp/log\tvia '"$TARGET_DIR/app"
}

@test "list: ignored — no record for a file that is not at the target" {
    put "$PKG/.rc" "$PKG/log" "$PKG/.stowignore" "$TARGET_DIR/log"
    echo log > "$PKG/.stowignore"
    list -G pkg
    expect $'missing\t.rc'
}

# --- Packages, options and names ---

@test "list: self-stow gives the directory name and no .git record" {
    rmdir "$PKG"
    put "$SOURCE_DIR/.rc" "$SOURCE_DIR/.gitignore"
    git -C "$SOURCE_DIR" init -q
    list
    [ "$status" -eq 0 ]
    [ "$output" = $'missing\tdotfiles\t'"$TARGET_DIR/.rc" ]
}

@test "list: packages keep the order of the command line, files are sorted" {
    put "$PKG/b" "$PKG/a/z" "$PKG/a.x" "$PKG/B" "$SOURCE_DIR/extra/1"
    list -G pkg extra
    [ "$status" -eq 0 ]
    [ "$(cut -f2,3 <<< "$output")" = "$(printf '%s\t%s\n' pkg "$TARGET_DIR/B" pkg "$TARGET_DIR/a.x" \
        pkg "$TARGET_DIR/a/z" pkg "$TARGET_DIR/b" extra "$TARGET_DIR/1")" ]
}

@test "list: a control character in a path or a link text keeps one line" {
    put "$PKG/"$'a\nb\tc' "$PKG/sym"
    ln -s $'x\ny' "$TARGET_DIR/sym"
    list -G pkg
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq 2 ]
    [[ "${lines[0]}" == $'missing\tpkg\t'*'a\nb\tc'* ]]
    [[ "${lines[1]}" == $'blocked\tpkg\t'*$'\tsymlink -> '*'x\ny'* ]]
}

@test "list: a name that looks like a command runs nothing" {
    put "$PKG/\$(touch hacked)/\$(touch hacked)"
    cd "$TEST_DIR"
    stow -G pkg
    list -G pkg
    expect $'folded\t$(touch hacked)/$(touch hacked)\tvia '"$TARGET_DIR/\$(touch hacked)"
    [ ! -e "$TEST_DIR/hacked" ]
}

@test "list: --color colors the state only" {
    put "$PKG/.rc"
    list -G --color=never pkg
    expect $'missing\t.rc'
    list -G --color=always pkg
    [ "$output" = $'\e[33mmissing\e[0m\tpkg\t'"$TARGET_DIR/.rc" ]
}

@test "list: --dotfiles gives the translated name" {
    put "$PKG/dot-rc##!no" "$PKG/dot-app/rc"
    stow -G --dotfiles pkg
    list -G --dotfiles pkg
    expect $'folded\t.app/rc\tvia '"$TARGET_DIR/.app" $'linked\t.rc'
}

@test "list: a symlink of the user above the links is not a fold point" {
    put "$PKG/.config/app/rc" "$PKG/.config/rc" "$PKG/.config/theirs"
    export XDG_CONFIG_HOME="$TARGET_DIR/.config"
    put "$TARGET_DIR/cfg/theirs"
    ln -s cfg "$TARGET_DIR/.config"
    list -G pkg
    expect $'missing\t.config/app/rc' $'missing\t.config/rc' $'blocked\t.config/theirs\tfile'
    rm "$TARGET_DIR/cfg/theirs"
    stow -G pkg
    list -G pkg
    expect $'folded\t.config/app/rc\tvia '"$TARGET_DIR/.config/app" $'linked\t.config/rc' \
        $'linked\t.config/theirs'
}

@test "list: after a stow, each record is linked or folded" {
    put "$PKG/.rc" "$PKG/app/rc" "$PKG/.config/x/y" "$PKG/a b/c##!no"
    stow -G -S pkg
    list -G pkg
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq 4 ]
    local line
    for line in "${lines[@]}"; do
        [[ "$line" == linked$'\t'* || "$line" == folded$'\t'* ]]
    done
}

@test "list: the first field is always one of the eight states" {
    put "$PKG/.rc" "$PKG/app/rc" "$PKG/x##no" "$PKG/log" "$TARGET_DIR/.rc"
    ln -s "$PKG/log" "$TARGET_DIR/log"
    list -G -i log pkg
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq 4 ]
    local line tabs
    for line in "${lines[@]}"; do
        [[ "$line" =~ ^(linked|folded|missing|stale|other|blocked|skipped|ignored)$'\t'pkg$'\t'/ ]]
        tabs="${line//[!$'\t']/}"
        [ "${#tabs}" -eq 2 ] || [ "${#tabs}" -eq 3 ]
    done
}

@test "list: an unknown package is an error" {
    list -G nothing
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    [[ "$stderr" == *"Package 'nothing' not found"* ]]
}

@test "list: a package that the scan cannot read is an error, and the others are listed" {
    # As root, no permission stops find, so a wrapper fails for one package.
    put "$PKG/.rc" "$SOURCE_DIR/extra/.rc"
    mkdir "$TEST_DIR/bin"
    printf '#!/bin/sh\ncase "$1" in */extra) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v find)" > "$TEST_DIR/bin/find"
    chmod +x "$TEST_DIR/bin/find"
    PATH="$TEST_DIR/bin:$PATH" run --separate-stderr stow -G -L extra pkg
    [ "$status" -eq 1 ]
    [ "$output" = $'missing\tpkg\t'"$TARGET_DIR/.rc" ]
}

# --- A list changes nothing (each call of list compares the trees too) ---

# A git source with a stale fold point, an application file in it, and one path
# for each other state.
mixed_tree() {
    put "$PKG/.gitignore" "$PKG/app/rc" "$PKG/.rc" "$PKG/.file" "$PKG/.gone" "$PKG/x##no" "$SOURCE_DIR/extra/.rc"
    echo '*.log' > "$PKG/.gitignore"
    git -C "$SOURCE_DIR" init -q
    git -C "$SOURCE_DIR" add -A
    stow -G extra
    ln -s ../dotfiles/pkg/app "$TARGET_DIR/app"
    ln -s "../dotfiles/pkg/x##no" "$TARGET_DIR/x"
    ln -s nowhere "$TARGET_DIR/.gone"
    put "$TARGET_DIR/.file" "$TARGET_DIR/app/state.log"
    mkdir "$TARGET_DIR/empty"
}

mixed_records() {
    expect $'blocked\t.file\tfile' $'blocked\t.gone\tsymlink -> nowhere' $'other\t.rc\tpackage extra' \
        $'folded\tapp/rc\tvia '"$TARGET_DIR/app" $'ignored\tapp/state.log\tvia '"$TARGET_DIR/app" \
        $'stale\tx\tcondition false'
}

@test "list: read-only — a stale fold point stays, with its files" {
    mixed_tree
    list pkg
    mixed_records
    # The same tree makes a restow move the file, so the state is a real one.
    rm "$TARGET_DIR/.file" "$TARGET_DIR/.gone" "$TARGET_DIR/.rc"
    stow -R pkg
    [ ! -L "$TARGET_DIR/app" ]
    [ -f "$TARGET_DIR/app/state.log" ]
}

@test "list: read-only — the options that change files have no effect" {
    mixed_tree
    local option
    for option in -f --adopt --evict --no-evict --no-folding --no-xdg '--override=.*' '--defer=.*' -n; do
        list "$option" pkg
        mixed_records
    done
    list -f --evict '--override=.*' pkg
    mixed_records
}

@test "list: read-only — a target and a source without write permission" {
    mixed_tree
    chmod 555 "$TARGET_DIR" "$PKG" "$PKG/app"
    list pkg
    mixed_records
}

@test "list: read-only — a target that does not exist stays absent" {
    put "$PKG/app/rc"
    rmdir "$TARGET_DIR"
    list -G pkg
    expect $'missing\tapp/rc'
    [ ! -e "$TARGET_DIR" ]
}

@test "list: read-only — all packages, below a symlink of the user" {
    mixed_tree
    put "$SOURCE_DIR/deep/.config/a/b" "$SOURCE_DIR/deep/.config/c"
    mkdir "$TARGET_DIR/cfg"
    ln -s cfg "$TARGET_DIR/.config"
    list
    [ "$status" -eq 0 ]
    [ "$(cut -f2 <<< "$output" | sort -u | tr '\n' ' ')" = "deep extra pkg " ]
}

@test "list: the bundle prints the same list" {
    mixed_tree
    local bundle="$BATS_TEST_TMPDIR/stow.sh"
    "$BATS_TEST_DIRNAME/../scripts/bundle.sh" "$bundle"
    list pkg
    local expected="$output"
    run --separate-stderr "$bundle" -d "$SOURCE_DIR" -t "$TARGET_DIR" -L pkg
    [ "$status" -eq 0 ]
    [ "$output" = "$expected" ]
    [ -z "$stderr" ]
}
