#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# Tests for src/path.sh — fork-free path and directory helpers

bats_require_minimum_version 1.5.0

setup() {
    source "$BATS_TEST_DIRNAME/../src/path.sh"
    DIR="$BATS_TEST_TMPDIR/dir"
    mkdir -p "$DIR"
}

# Helper: assert the parent that __parent_of computes.
assert_parent() {
    stow_sh::__parent_of "$1"
    [ "$_stow_sh_parent" = "$2" ]
}

# Helper: assert the relative path that __relpath computes.
assert_rel() {
    stow_sh::__relpath "$1" "$2"
    [ "$_stow_sh_rel" = "$3" ]
}

@test "__parent_of handles absolute and relative paths" {
    assert_parent "/a/b" "/a"
    assert_parent "/a" "/"
    assert_parent "a/b/c" "a/b"
    assert_parent "a" "."
    assert_parent "with space/x" "with space"
}

@test "__relpath computes relative paths between canonical paths" {
    assert_rel "/home/u/t/.config" "/home/u/pkgs/big/file" "../../pkgs/big/file"
    assert_rel "/home/u" "/home/u/pkgs/file" "pkgs/file"
    assert_rel "/home/u" "/home/u" "."
    assert_rel "/a/b" "/a" ".."
    # A shared name prefix is not a shared directory
    assert_rel "/p/vim" "/p/vim-extra/x" "../vim-extra/x"
}

@test "__relpath handles paths that share only the root directory" {
    assert_rel "/a" "/b" "../b"
    assert_rel "/home/u/.config" "/opt/dotfiles/vim/x" "../../../opt/dotfiles/vim/x"
    assert_rel "/" "/opt/x" "opt/x"
}

@test "__is_within matches the directory and paths below it" {
    stow_sh::__is_within "/p/vim" "/p/vim"
    stow_sh::__is_within "/p/vim/.config/x" "/p/vim"
}

@test "__is_within rejects a sibling with the same name prefix" {
    run ! stow_sh::__is_within "/p/vim-extra/.config" "/p/vim"
    run ! stow_sh::__is_within "/p" "/p/vim"
}

@test "__is_within treats glob characters in the directory as literal" {
    run ! stow_sh::__is_within "/p/abc/x" "/p/a*"
    stow_sh::__is_within "/p/a*/x" "/p/a*"
}

@test "__mark_ancestors records ancestors and not the path itself" {
    local -A seen=()
    stow_sh::__mark_ancestors "a/b/c/file" seen
    [ "${#seen[@]}" -eq 3 ]
    [ -n "${seen[a]}" ] && [ -n "${seen[a/b]}" ] && [ -n "${seen[a/b/c]}" ]

    # A second path adds only its own directories
    stow_sh::__mark_ancestors "a/x/file" seen
    [ "${#seen[@]}" -eq 4 ]
    [ -n "${seen[a/x]}" ]
}

@test "__mark_ancestors records nothing for a top-level path" {
    local -A seen=()
    stow_sh::__mark_ancestors "file" seen
    stow_sh::__mark_ancestors "/file" seen
    [ "${#seen[@]}" -eq 0 ]
}

@test "__mark_ancestors stops before the stop directory" {
    local -A seen=()
    stow_sh::__mark_ancestors "/home/u/.config/app/x" seen "/home/u"
    [ "${#seen[@]}" -eq 2 ]
    [ -n "${seen[/home/u/.config]}" ] && [ -n "${seen[/home/u/.config/app]}" ]
}

@test "__has_ancestor_in finds a near and a far ancestor" {
    local -A set=(["a"]=1 ["x/y"]=1)
    stow_sh::__has_ancestor_in "a/b/c/file" set
    stow_sh::__has_ancestor_in "x/y/file" set
}

@test "__has_ancestor_in ignores the path itself and siblings" {
    local -A set=(["x/y"]=1)
    run ! stow_sh::__has_ancestor_in "x/y" set
    run ! stow_sh::__has_ancestor_in "x/yz/file" set
    run ! stow_sh::__has_ancestor_in "file" set
}

@test "__list_dir lists visible, hidden, and dangling entries in order" {
    touch "$DIR/b" "$DIR/a" "$DIR/.hidden" "$DIR/..odd" "$DIR/with space"
    mkdir "$DIR/sub"
    ln -s /nonexistent "$DIR/dangling"

    stow_sh::__list_dir "$DIR"
    [ "${#_stow_sh_entries[@]}" -eq 7 ]
    # Visible entries precede hidden ones
    [[ " ${_stow_sh_entries[*]:0:5} " == *" $DIR/a $DIR/b $DIR/dangling $DIR/sub $DIR/with space "* ]]
    [[ " ${_stow_sh_entries[*]:5} " == *" $DIR/.hidden "* ]]
    [[ " ${_stow_sh_entries[*]:5} " == *" $DIR/..odd "* ]]
}

@test "__list_dir gives an empty array for an empty or missing directory" {
    _stow_sh_entries=(stale)
    stow_sh::__list_dir "$DIR"
    [ "${#_stow_sh_entries[@]}" -eq 0 ]

    _stow_sh_entries=(stale)
    stow_sh::__list_dir "$DIR/missing"
    [ "${#_stow_sh_entries[@]}" -eq 0 ]
}

@test "__list_dir is safe when the loop body recurses" {
    mkdir -p "$DIR/a/a1" "$DIR/b/b1"
    touch "$DIR/a/a1/f" "$DIR/b/b1/f" "$DIR/c"

    local -a visited=()
    walk() {
        local entry
        stow_sh::__list_dir "$1"
        for entry in "${_stow_sh_entries[@]}"; do
            visited+=("${entry#"$DIR"/}")
            if [[ -d "$entry" ]]; then walk "$entry"; fi
        done
    }
    walk "$DIR"
    [ "${visited[*]}" = "a a/a1 a/a1/f b b/b1 b/b1/f c" ]
}

@test "__is_dir_empty tells empty from hidden or dangling content" {
    stow_sh::__is_dir_empty "$DIR"

    ln -s /nonexistent "$DIR/.dangling"
    run ! stow_sh::__is_dir_empty "$DIR"
    run ! stow_sh::__is_dir_empty "$DIR/missing"
}

@test "__is_within holds each absolute path for the root directory" {
    stow_sh::__is_within "/" "/"
    stow_sh::__is_within "/a" "/"
    stow_sh::__is_within "/a/b" "/"
}

@test "__is_within rejects an empty directory name" {
    run stow_sh::__is_within "/a" ""
    [ "$status" -eq 1 ]
    run stow_sh::__is_within "" ""
    [ "$status" -eq 1 ]
}

@test "__has_ancestor_in stops at the stop directory and names the match" {
    declare -A dirs=([/t]=1 [/t/u/a]=1)
    stow_sh::__has_ancestor_in "/t/u/a/b/c" dirs "/t/u"
    [ "$_stow_sh_parent" = "/t/u/a" ]
    run stow_sh::__has_ancestor_in "/t/u/x/y" dirs "/t/u"
    [ "$status" -eq 1 ]
}

@test "__is_dir_empty does not list a directory again for each deletion" {
    local dir="$BATS_TEST_TMPDIR/d" listings=0 i
    mkdir "$dir"
    touch "$dir"/f{1..9} "$dir/.hidden"
    eval "original_$(declare -f stow_sh::__list_dir)"
    stow_sh::__list_dir() {
        listings=$((listings + 1))
        original_stow_sh::__list_dir "$@"
    }

    for i in {1..9}; do
        rm "$dir/f$i"
        ! stow_sh::__is_dir_empty "$dir" || false
    done
    [ "$listings" -eq 1 ]

    # A new entry counts, also after the remembered one is gone
    ln -s nowhere "$dir/new"
    rm "$dir/.hidden"
    ! stow_sh::__is_dir_empty "$dir" || false
    rm "$dir/new"
    stow_sh::__is_dir_empty "$dir"
}
