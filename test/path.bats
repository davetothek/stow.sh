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

# --- __canonical_path ---

# Make a tree with links of each kind, and enter it. ROOT is its canonical path.
canonical_tree() {
    mkdir -p "$DIR/a/b/c" "$DIR/s p" "$DIR/"$'end\n'
    cd "$DIR"
    ROOT="$(pwd -P)"
    touch f a/f $'end\n/f\n'
    ln -s a la
    ln -s la chain
    ln -s ../a/b a/up
    ln -s "$ROOT/a/b" abs
    ln -s 's p' space
    ln -s $'end\n' newline
    ln -s missing dangling
    ln -s missing/x broken
    ln -s loop loop
    ln -s l2 l1
    ln -s l1 l2
    ln -s f lf
}

# Helper: assert the canonical path in one mode. A "@" at the start of the
# expected path stands for ROOT.
assert_canonical() {
    local mode="$1" path="$2" expected="$3"
    [[ "$expected" != @* ]] || expected="$ROOT${expected#@}"
    stow_sh::__canonical_path "$path" "$mode"
    [[ "$_stow_sh_canonical" == "$expected" ]] && return 0
    printf '%s %q: got %q, expected %q\n' "$mode" "$path" "$_stow_sh_canonical" "$expected"
    return 1
}

@test "__canonical_path resolves symlinks, and only the last component can be missing" {
    canonical_tree
    stow_sh::__canonical_path "$ROOT/la/f"
    [ "$_stow_sh_canonical" = "$ROOT/a/f" ]

    assert_canonical parents / /
    assert_canonical parents //.. /
    assert_canonical parents . @
    assert_canonical parents "$ROOT/chain/b" @/a/b
    assert_canonical parents "$ROOT//la/.//b/" @/a/b
    # ".." applies to the directory that the link leads to
    assert_canonical parents a/up/../f @/a/f
    assert_canonical parents abs/.. @/a
    assert_canonical parents 'space/x y' '@/s p/x y'
    assert_canonical parents newline $'@/end\n'
    assert_canonical parents newline/$'f\n' $'@/end\n/f\n'
    assert_canonical parents dangling @/missing
    assert_canonical parents missing/ @/missing

    local path
    for path in "" missing/x missing/. broken f/ f/x lf/ f/.. loop loop/x l1; do
        assert_canonical parents "$path" ""
    done
}

@test "__canonical_path missing resolves symlinks and accepts missing components" {
    canonical_tree
    assert_canonical missing chain/x/y/../z @/a/x/z
    assert_canonical missing broken/deep @/missing/x/deep
    assert_canonical missing dangling/../f @/f
    assert_canonical missing f/x @/f/x
    assert_canonical missing loop/x @/loop/x
    assert_canonical missing newline/$'x\n' $'@/end\n/x\n'
    assert_canonical missing /none/../.. /
}

@test "__canonical_path lexical keeps symlinks and does not read the disk" {
    canonical_tree
    readlink() { return 1; }
    assert_canonical lexical chain/../f @/f
    assert_canonical lexical a/up/.. @/a
    assert_canonical lexical "$ROOT/./loop//x/" @/loop/x
    assert_canonical lexical newline/$'x\n' $'@/newline/x\n'
    assert_canonical lexical /../a/. /a
}

@test "__canonical_path starts at the physical working directory" {
    canonical_tree
    cd "$ROOT/abs"
    assert_canonical parents ../f @/a/f
    assert_canonical lexical ../f @/a/f
}

# Print the name of a GNU tool. A system with other coreutils can have the GNU
# one under the prefix "gnu" (Ubuntu) or "g" (Homebrew, BSD).
find_gnu() {
    local name
    for name in "$1" "gnu$1" "g$1"; do
        if "$name" --version 2> /dev/null | grep -q 'GNU coreutils'; then
            printf '%s' "$name"
            return 0
        fi
    done
    return 1
}

@test "__canonical_path agrees with GNU readlink and realpath" {
    local gnu_readlink gnu_realpath expected
    gnu_readlink="$(find_gnu readlink)" && gnu_realpath="$(find_gnu realpath)" \
        || skip "needs GNU realpath and readlink"
    canonical_tree
    local first second tail path
    for first in "$ROOT/chain" abs a/up newline dangling broken loop f missing .; do
        for second in "" b/. .. f; do
            for tail in "" /; do
                path="$first/$second$tail"
                IFS= read -r -d '' expected < <("$gnu_readlink" -z -f -- "$path") || expected=""
                assert_canonical parents "$path" "$expected"
                IFS= read -r -d '' expected < <("$gnu_realpath" -z -m -- "$path")
                assert_canonical missing "$path" "$expected"
                IFS= read -r -d '' expected < <("$gnu_realpath" -z -ms -- "$path")
                assert_canonical lexical "$path" "$expected"
            done
        done
    done
}

@test "__canonical_path follows a chain of 40 links and no more" {
    local i
    cd "$DIR"
    touch 0
    for i in {1..41}; do ln -s "$((i - 1))" "$i"; done
    ROOT="$(pwd -P)"
    assert_canonical parents 40 @/0
    assert_canonical parents 41 ""
}

@test "__canonical_path runs no process for an absolute path without a symlink" {
    canonical_tree
    PATH="$DIR/none" assert_canonical parents "$ROOT/a/b/c" @/a/b/c
}

# --- __read_link ---

@test "__read_link keeps each byte of the content" {
    ln -s $'a b\n' "$DIR/newline"
    stow_sh::__read_link "$DIR/newline"
    [ "$_stow_sh_link_text" = $'a b\n' ]

    ln -s -- '-n $(x)' "$DIR/dash"
    stow_sh::__read_link "$DIR/dash"
    [ "$_stow_sh_link_text" = '-n $(x)' ]

    touch "$DIR/file"
    stow_sh::__read_link "$DIR/file"
    [ -z "$_stow_sh_link_text" ]
}
