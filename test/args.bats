#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# Helper: reset all args.sh state between tests.
# args.sh uses global variables, so we must re-source to get clean defaults.
setup() {
    # Source fresh copies — order matters: log first, then args
    source "$BATS_TEST_DIRNAME/../src/log.sh"
    source "$BATS_TEST_DIRNAME/../src/path.sh"
    source "$BATS_TEST_DIRNAME/../src/args.sh"

    # Disable git auto-detection by forcing --no-git in most tests
    # (we're inside a git repo, so auto-detect would trigger git validation)
}

# Helper to parse with git disabled (avoids git auto-detect side effects)
parse_no_git() {
    stow_sh::parse_args -G "$@"
}

# --- Simple flag tests ---

@test "parse_args: -f sets force mode" {
    parse_no_git -f -S pkg
    [[ "$(stow_sh::get_force)" == "true" ]]
}

@test "parse_args: --dotfiles enables dotfiles translation" {
    parse_no_git --dotfiles -S pkg
    stow_sh::is_dotfiles
}

@test "parse_args: dotfiles is off by default" {
    parse_no_git -S pkg
    ! stow_sh::is_dotfiles
}

@test "parse_args: --force sets force mode" {
    parse_no_git --force -S pkg
    [[ "$(stow_sh::get_force)" == "true" ]]
}

@test "parse_args: -n sets dry-run mode" {
    parse_no_git -n -S pkg
    [[ "$(stow_sh::get_dry_run)" == "true" ]]
}

@test "parse_args: --no sets dry-run mode" {
    parse_no_git --no -S pkg
    [[ "$(stow_sh::get_dry_run)" == "true" ]]
}

@test "parse_args: --adopt sets adopt mode" {
    parse_no_git --adopt -S pkg
    [[ "$_stow_sh_adopt" == "true" ]]
}

@test "parse_args: --no-folding disables folding" {
    parse_no_git --no-folding -S pkg
    stow_sh::is_folding_disabled
}

@test "parse_args: --no-xdg disables XDG mode" {
    parse_no_git --no-xdg -S pkg
    ! stow_sh::is_xdg_mode
}

@test "parse_args: XDG mode is on by default" {
    parse_no_git -S pkg
    stow_sh::is_xdg_mode
}

# --- Verbosity ---

@test "parse_args: -v increments debug level" {
    parse_no_git -v -S pkg
    [[ "$(stow_sh::get_debug)" == "1" ]]
}

@test "parse_args: -v -v increments debug level twice" {
    parse_no_git -v -v -S pkg
    [[ "$(stow_sh::get_debug)" == "2" ]]
}

@test "parse_args: --verbose=3 sets debug level directly" {
    parse_no_git --verbose=3 -S pkg
    [[ "$(stow_sh::get_debug)" == "3" ]]
}

@test "parse_args: --verbose increments debug level" {
    parse_no_git --verbose -v --verbose -S pkg
    [[ "$(stow_sh::get_debug)" == "3" ]]
}

@test "parse_args: --color=never sets color mode" {
    parse_no_git --color=never -S pkg
    [[ "$(stow_sh::get_color_mode)" == "never" ]]
}

# --- Stow targets ---

@test "parse_args: -S adds stow packages" {
    parse_no_git -S vim bash
    local -a pkgs
    mapfile -t pkgs < <(stow_sh::get_stow_packages)
    [[ ${#pkgs[@]} -eq 2 ]]
    [[ "${pkgs[0]}" == "vim" ]]
    [[ "${pkgs[1]}" == "bash" ]]
}

@test "parse_args: --stow adds stow packages" {
    parse_no_git --stow vim bash
    local -a pkgs
    mapfile -t pkgs < <(stow_sh::get_stow_packages)
    [[ ${#pkgs[@]} -eq 2 ]]
}

@test "parse_args: positional arg becomes stow package" {
    parse_no_git vim
    local -a pkgs
    mapfile -t pkgs < <(stow_sh::get_stow_packages)
    [[ "${pkgs[*]}" == *"vim"* ]]
}

# --- Unstow / Restow ---

@test "parse_args: -D adds unstow targets" {
    parse_no_git -D vim bash
    [[ "${_stow_sh_unstow_targets[0]}" == "vim" ]]
    [[ "${_stow_sh_unstow_targets[1]}" == "bash" ]]
}

@test "parse_args: -R adds restow targets" {
    parse_no_git -R vim
    [[ "${_stow_sh_restow_targets[0]}" == "vim" ]]
}

# --- Dir and target ---

@test "parse_args: -d sets source dir" {
    parse_no_git -d /tmp/dotfiles -S pkg
    [[ "$(stow_sh::get_dir)" == "/tmp/dotfiles" ]]
}

@test "parse_args: -t sets target dir" {
    parse_no_git -t /home/user -S pkg
    [[ "$(stow_sh::get_target)" == "/home/user" ]]
}

# --- Ignore patterns ---

@test "parse_args: -i adds regex ignore patterns" {
    parse_no_git -i 'README.*' -i 'LICENSE' -S pkg
    local -a pats
    mapfile -t pats < <(stow_sh::get_ignore)
    [[ ${#pats[@]} -eq 2 ]]
    [[ "${pats[0]}" == "README.*" ]]
    [[ "${pats[1]}" == "LICENSE" ]]
}

@test "parse_args: -i takes one pattern, the next word is a package" {
    parse_no_git -D -i 'README.*' vim
    local -a pats pkgs
    mapfile -t pats < <(stow_sh::get_ignore)
    mapfile -t pkgs < <(stow_sh::get_unstow_packages)
    [[ ${#pats[@]} -eq 1 && "${pats[0]}" == "README.*" ]]
    [[ ${#pkgs[@]} -eq 1 && "${pkgs[0]}" == "vim" ]]
}

@test "parse_args: -I takes one pattern, the next word is a package" {
    parse_no_git -D -I '*.md' vim
    local -a pats pkgs
    mapfile -t pats < <(stow_sh::get_ignore_glob)
    mapfile -t pkgs < <(stow_sh::get_unstow_packages)
    [[ ${#pats[@]} -eq 1 && "${pats[0]}" == "*.md" ]]
    [[ ${#pkgs[@]} -eq 1 && "${pkgs[0]}" == "vim" ]]
}

@test "parse_args: -i without a pattern is an error" {
    run stow_sh::parse_args -G -S pkg -i
    [ "$status" -eq 1 ]
    [[ "$output" == *"requires a value"* ]]
}

@test "parse_args: --ignore= adds regex ignore pattern" {
    parse_no_git --ignore='README.*' -S pkg
    local -a pats
    mapfile -t pats < <(stow_sh::get_ignore)
    [[ "${pats[0]}" == "README.*" ]]
}

@test "parse_args: -I adds glob ignore patterns" {
    parse_no_git -I '*.md' -I '*.txt' -S pkg
    local -a pats
    mapfile -t pats < <(stow_sh::get_ignore_glob)
    [[ ${#pats[@]} -eq 2 ]]
    [[ "${pats[0]}" == "*.md" ]]
}

@test "parse_args: --ignore-glob= adds glob ignore pattern" {
    parse_no_git --ignore-glob='*.bak' -S pkg
    local -a pats
    mapfile -t pats < <(stow_sh::get_ignore_glob)
    [[ "${pats[0]}" == "*.bak" ]]
}

# --- Short-flag expansion ---

@test "parse_args: combined short flags -fn expands to -f -n" {
    parse_no_git -fn -S pkg
    [[ "$(stow_sh::get_force)" == "true" ]]
    [[ "$(stow_sh::get_dry_run)" == "true" ]]
}

@test "parse_args: combined short flags -vvv gives debug level 3" {
    parse_no_git -vvv -S pkg
    [[ "$(stow_sh::get_debug)" == "3" ]]
}

# --- Git mode ---

@test "parse_args: -g enables git mode" {
    stow_sh::parse_args -g -S pkg
    [[ "$(stow_sh::get_git_mode)" == "true" ]]
}

@test "parse_args: git auto-detect anchors at the source dir" {
    local tmp
    tmp="$(mktemp -d)"
    mkdir -p "$tmp/repo/pkg" "$tmp/elsewhere"
    git -C "$tmp/repo" init -q
    cd "$tmp/elsewhere"
    stow_sh::parse_args -d "$tmp/repo" -S pkg
    [[ "$(stow_sh::get_git_mode)" == "true" ]]
    cd "$BATS_TEST_DIRNAME"
    rm -rf "$tmp"
}

@test "parse_args: -G disables git mode" {
    stow_sh::parse_args -G -S pkg
    [[ "$(stow_sh::get_git_mode)" == "false" ]]
}

# --- Default-to-. when -S/-D/-R given without packages ---

@test "parse_args: -S without packages auto-discovers subdirs" {
    local tmpdir
    tmpdir="$(mktemp -d)"
    mkdir "$tmpdir/vim" "$tmpdir/bash"
    cd "$tmpdir"
    parse_no_git -S
    local -a pkgs
    mapfile -t pkgs < <(stow_sh::get_stow_packages)
    [[ ${#pkgs[@]} -eq 2 ]]
    cd - >/dev/null
    rm -rf "$tmpdir"
}

@test "parse_args: -S without packages defaults to . when no subdirs" {
    local tmpdir
    tmpdir="$(mktemp -d)"
    cd "$tmpdir"
    parse_no_git -S
    local -a pkgs
    mapfile -t pkgs < <(stow_sh::get_stow_packages)
    [[ ${#pkgs[@]} -eq 1 ]]
    [[ "${pkgs[0]}" == "." ]]
    cd - >/dev/null
    rm -rf "$tmpdir"
}

@test "parse_args: -D without packages auto-discovers subdirs" {
    local tmpdir
    tmpdir="$(mktemp -d)"
    mkdir "$tmpdir/vim" "$tmpdir/bash"
    cd "$tmpdir"
    parse_no_git -D
    [[ ${#_stow_sh_unstow_targets[@]} -eq 2 ]]
    cd - >/dev/null
    rm -rf "$tmpdir"
}

@test "parse_args: -D without packages defaults to . when no subdirs" {
    local tmpdir
    tmpdir="$(mktemp -d)"
    cd "$tmpdir"
    parse_no_git -D
    [[ ${#_stow_sh_unstow_targets[@]} -eq 1 ]]
    [[ "${_stow_sh_unstow_targets[0]}" == "." ]]
    cd - >/dev/null
    rm -rf "$tmpdir"
}

@test "parse_args: -R without packages auto-discovers subdirs" {
    local tmpdir
    tmpdir="$(mktemp -d)"
    mkdir "$tmpdir/vim" "$tmpdir/bash"
    cd "$tmpdir"
    parse_no_git -R
    [[ ${#_stow_sh_restow_targets[@]} -eq 2 ]]
    cd - >/dev/null
    rm -rf "$tmpdir"
}

@test "parse_args: -R without packages defaults to . when no subdirs" {
    local tmpdir
    tmpdir="$(mktemp -d)"
    cd "$tmpdir"
    parse_no_git -R
    [[ ${#_stow_sh_restow_targets[@]} -eq 1 ]]
    [[ "${_stow_sh_restow_targets[0]}" == "." ]]
    cd - >/dev/null
    rm -rf "$tmpdir"
}

@test "parse_args: -S with packages does NOT default to ." {
    parse_no_git -S vim
    local -a pkgs
    mapfile -t pkgs < <(stow_sh::get_stow_packages)
    [[ ${#pkgs[@]} -eq 1 ]]
    [[ "${pkgs[0]}" == "vim" ]]
}

@test "parse_args: --dry-run sets dry-run mode" {
    parse_no_git --dry-run -S pkg
    [[ "$(stow_sh::get_dry_run)" == "true" ]]
}

# --- Mutual exclusion checks ---

@test "parse_args: --force and --adopt are mutually exclusive" {
    run parse_no_git --force --adopt -S pkg
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"mutually exclusive"* ]]
}

@test "parse_args: -g and -G are mutually exclusive" {
    run stow_sh::parse_args -g -G -S pkg
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"mutually exclusive"* ]]
}

@test "parse_args: evict is on by default" {
    stow_sh::parse_args -S pkg
    stow_sh::is_evict
}

@test "parse_args: --no-evict disables evict mode" {
    stow_sh::parse_args --no-evict -S pkg
    ! stow_sh::is_evict
}

@test "parse_args: --evict and --no-evict are mutually exclusive" {
    run stow_sh::parse_args --evict --no-evict -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"mutually exclusive"* ]]
}

@test "parse_args: --force alone is allowed" {
    parse_no_git --force -S pkg
    [[ "$(stow_sh::get_force)" == "true" ]]
}

@test "parse_args: --adopt alone is allowed" {
    parse_no_git --adopt -S pkg
    [[ "$(stow_sh::is_adopt && echo true || echo false)" == "true" ]]
}

# --- setup_paths ---

@test "setup_paths: defaults source to pwd" {
    parse_no_git -S .
    stow_sh::setup_paths
    [[ "$(stow_sh::get_source)" == "$(pwd)" ]]
}

@test "setup_paths: defaults target to parent of source" {
    parse_no_git -S .
    stow_sh::setup_paths
    [[ "$(stow_sh::get_target)" == "$(dirname "$(pwd)")" ]]
}

@test "setup_paths: uses -d for source" {
    parse_no_git -d /tmp -S .
    stow_sh::setup_paths
    [[ "$(stow_sh::get_source)" == "/tmp" ]]
}

@test "setup_paths: uses -t for target" {
    parse_no_git -t /tmp -S .
    stow_sh::setup_paths
    [[ "$(stow_sh::get_target)" == "/tmp" ]]
}

@test "setup_paths: canonicalizes a symlinked target (relpath invariant)" {
    # The pure-bash relative-path fast path in src/stow.sh relies on the
    # target dir being canonical (no symlink components). This pins the
    # invariant so a future setup_paths change can't silently break it.
    tmp="$(mktemp -d)"
    mkdir -p "$tmp/real_target"
    ln -s "$tmp/real_target" "$tmp/link_target"

    parse_no_git -t "$tmp/link_target" -S .
    stow_sh::setup_paths
    [[ "$(stow_sh::get_target)" == "$(readlink -f "$tmp/real_target")" ]]

    rm -rf "$tmp"
}

@test "setup_paths: rejects a target that is the source" {
    tmp="$(mktemp -d)"
    mkdir -p "$tmp/s/pkg"
    parse_no_git -d "$tmp/s" -t "$tmp/s" -S pkg
    run stow_sh::setup_paths
    rm -rf "$tmp"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Target directory"* ]]
}

@test "setup_paths: rejects a target inside the source or a package" {
    tmp="$(mktemp -d)"
    mkdir -p "$tmp/s/pkg/sub" "$tmp/s/other" "$tmp/outside/sub"
    ln -s "$tmp/outside" "$tmp/s/linked"

    local args
    for args in "$tmp/s/other pkg" "$tmp/s/pkg/sub pkg" "$tmp/outside linked" "$tmp/outside/sub linked"; do
        run bash -c 'source "$1/log.sh"; source "$1/path.sh"; source "$1/args.sh"
            stow_sh::parse_args -G -d "$2" -t "$3" -D "$4"; stow_sh::setup_paths' \
            _ "$BATS_TEST_DIRNAME/../src" "$tmp/s" ${args}
        [ "$status" -eq 1 ]
        [[ "$output" == *"Target directory"* ]]
    done
    rm -rf "$tmp"
}

@test "setup_paths: a target that shares a name prefix with a package is allowed" {
    tmp="$(mktemp -d)"
    mkdir -p "$tmp/s/vi" "$tmp/s-home"
    parse_no_git -d "$tmp/s" -t "$tmp/s-home" -S vi
    stow_sh::setup_paths
    rm -rf "$tmp"
}

@test "setup_paths: reports a missing package by name" {
    local name
    for name in nosuch no/such; do
        run bash -c 'source "$1/log.sh"; source "$1/path.sh"; source "$1/args.sh"
            stow_sh::parse_args -G -S "$2"; stow_sh::setup_paths' \
            _ "$BATS_TEST_DIRNAME/../src" "$name"
        [ "$status" -eq 1 ]
        [[ "$output" == *"Package '$name' not found"* ]]
    done
}

# --- Positional packages ---

@test "parse_args: several positional args become stow packages" {
    parse_no_git vim bash
    [[ "${_stow_sh_stow_packages[*]}" == "vim bash" ]]
}

@test "parse_args: options after positional packages are parsed" {
    parse_no_git vim -n bash
    [[ "${_stow_sh_stow_packages[*]}" == "vim bash" ]]
    stow_sh::is_dry_run
}

@test "parse_args: arguments after -- are packages" {
    parse_no_git -- vim -odd
    [[ "${_stow_sh_stow_packages[*]}" == "vim -odd" ]]
}

# --- Action flags apply to the packages that follow ---

# Print the three package lists as "stow|unstow|restow".
ops() {
    echo "${_stow_sh_stow_packages[*]}|${_stow_sh_unstow_targets[*]}|${_stow_sh_restow_targets[*]}"
}

@test "parse_args: an option between an action flag and its package keeps the action" {
    parse_no_git -Dv vim
    [[ "$(ops)" == "|vim|" ]]
}

@test "parse_args: arguments after -- belong to the current action" {
    parse_no_git -D -- vim
    [[ "$(ops)" == "|vim|" ]]
}

@test "parse_args: an action covers packages after intervening options" {
    parse_no_git -D vim -n bash
    [[ "$(ops)" == "|vim bash|" ]]
    stow_sh::is_dry_run
}

@test "parse_args: packages before the first action flag are stowed" {
    parse_no_git vim -D bash -R zsh
    [[ "$(ops)" == "vim|bash|zsh" ]]
}

@test "parse_args: an action flag without a package is an error" {
    local args
    for args in "vim -D" "-D vim -R" "-S -D vim"; do
        # shellcheck disable=SC2086
        run parse_no_git $args
        [[ "$status" -eq 1 ]]
        [[ "$output" == *"[ERR] No package follows"* ]]
    done
}

@test "parse_args: auto-discovery applies to the last action flag" {
    mkdir "$BATS_TEST_TMPDIR/vim"
    parse_no_git -d "$BATS_TEST_TMPDIR" -S -D
    [[ "$(ops)" == "|vim|" ]]
}

# --- Parse-time debug output ---

@test "parse_args: -v flags enable later parse-time debug lines" {
    run parse_no_git -vv -f -S pkg
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Enabled force mode"* ]]
}

@test "parse_args: --verbose=N enables later parse-time debug lines" {
    run parse_no_git --verbose=2 -n -S pkg
    [[ "$output" == *"Enabled dry-run mode"* ]]
}

# --- Argument validation ---

@test "parse_args: -d, -t, --dir and --target require a value" {
    local opt
    for opt in -d --dir --dir= -t --target --target=; do
        run parse_no_git "$opt"
        [[ "$status" -eq 1 ]]
        [[ "$output" == *"requires a value"* ]]
    done
}

@test "parse_args: --dir= and --target= set the directories" {
    parse_no_git --dir=/tmp/dotfiles --target=/home/user -S pkg
    [[ "$(stow_sh::get_dir)" == "/tmp/dotfiles" ]]
    [[ "$(stow_sh::get_target)" == "/home/user" ]]
}

@test "parse_args: --verbose rejects a non-numeric level" {
    run parse_no_git --verbose=abc -S pkg
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"[ERR] Invalid verbosity level"* ]]
}

@test "parse_args: --color rejects an unknown mode" {
    run parse_no_git --color=bogus -S pkg
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"[ERR] Invalid color mode"* ]]
}

@test "getters: a value that looks like an echo option is printed" {
    parse_no_git -d -n -t -e -S pkg
    [ "$(stow_sh::get_dir)" = "-n" ]
    [ "$(stow_sh::get_target)" = "-e" ]
}

@test "parse_args: an invalid ignore regex is an error that names it" {
    local form
    for form in "-i (" "--ignore (" "--ignore=("; do
        # shellcheck disable=SC2086
        run parse_no_git $form -S pkg
        [ "$status" -eq 1 ]
        [[ "$output" == *"Invalid ignore regex: '('"* ]]
    done
}

@test "parse_args: an empty --ignore= value is an error" {
    run parse_no_git --ignore= -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"requires a value"* ]]
}

@test "parse_args: an empty --ignore-glob= value is an error" {
    run stow_sh::parse_args -G --ignore-glob= -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"requires a value"* ]]
}

@test "parse_args: a short option takes an attached value" {
    parse_no_git -d/src -t/dst -i'\.bak$' -I'*.md' -S pkg
    [ "$_stow_sh_dir" = "/src" ]
    [ "$_stow_sh_target" = "/dst" ]
    [ "${_stow_sh_ignore[*]}" = '\.bak$' ]
    [ "${_stow_sh_ignore_glob[*]}" = '*.md' ]
}

@test "parse_args: an attached value ends a group of combined flags" {
    parse_no_git -vnt/dst -S pkg
    [ "$_stow_sh_target" = "/dst" ]
    stow_sh::is_dry_run
    [ "$_stow_sh_debug_level" -eq 1 ]
}

@test "parse_args: a value option at the end of a group takes the next word" {
    parse_no_git -nt /dst -S pkg
    [ "$_stow_sh_target" = "/dst" ]
    stow_sh::is_dry_run
}

@test "parse_args: --defer and --override take both spellings and repeat" {
    local option
    for option in defer override; do
        local -n regexes="_stow_sh_$option"
        regexes=()
        parse_no_git "--$option" 'a|b' "--$option=\\.bashrc" -S pkg
        [ "${#regexes[@]}" -eq 2 ]
        [ "${regexes[0]}" = '^(a|b)' ]
        [ "${regexes[1]}" = '^(\.bashrc)' ]
    done
}

@test "parse_args: --defer and --override require a value" {
    local option
    for option in --defer --override; do
        run parse_no_git "$option"
        [ "$status" -eq 1 ]
        [[ "$output" == *"Option $option requires a value"* ]]
        run parse_no_git "$option=" -S pkg
        [ "$status" -eq 1 ]
        [[ "$output" == *"Option $option requires a value"* ]]
    done
}

@test "parse_args: an invalid --defer or --override regex is an error that names it" {
    local option
    for option in defer override; do
        run parse_no_git "--$option" '(' -S pkg
        [ "$status" -eq 1 ]
        [[ "$output" == *"Invalid $option regex: '('"* ]]
        run parse_no_git "--$option=a)|(b" -S pkg
        [ "$status" -eq 1 ]
        [[ "$output" == *"Invalid $option regex: 'a)|(b'"* ]]
    done
}

# --- List action ---

@test "parse_args: -L and --list collect packages to list" {
    local option
    for option in -L --list; do
        _stow_sh_list_packages=()
        parse_no_git "$option" vim -n bash
        [ "${_stow_sh_list_packages[*]}" = "vim bash" ]
        [ "$(ops)" = "||" ]
    done
    stow_sh::is_dry_run
}

@test "parse_args: -L without packages auto-discovers subdirs" {
    mkdir "$BATS_TEST_TMPDIR/vim"
    parse_no_git -d "$BATS_TEST_TMPDIR" -L
    [ "${_stow_sh_list_packages[*]}" = "vim" ]
    [ "$(ops)" = "||" ]
}

@test "parse_args: -L without packages defaults to . when no subdirs" {
    parse_no_git -d "$BATS_TEST_TMPDIR" -L
    [ "${_stow_sh_list_packages[*]}" = "." ]
}

@test "parse_args: -L does not combine with another action" {
    local args
    for args in "-L a -D b" "-R b -L a" "a -L b" "a -L" "-L -S" "-S -L" "-D --list"; do
        # shellcheck disable=SC2086
        run parse_no_git $args
        [ "$status" -eq 1 ]
        [[ "$output" == *"-L/--list cannot be combined with -S, -D or -R, or with a package before it"* ]]
        [[ "$output" != *"No package follows"* ]]
    done
}

@test "setup_paths: a package to list is one of the run, and the target must lie outside it" {
    mkdir -p "$BATS_TEST_TMPDIR/s" "$BATS_TEST_TMPDIR/outer/home"
    ln -s "$BATS_TEST_TMPDIR/outer" "$BATS_TEST_TMPDIR/s/pkg"
    parse_no_git -d "$BATS_TEST_TMPDIR/s" -L pkg
    stow_sh::setup_paths
    [ "${_stow_sh_run_packages[*]}" = "$(cd "$BATS_TEST_TMPDIR/outer" && pwd -P)" ]
    [ "${_stow_sh_package_names[list:0]}" = "pkg" ]

    _stow_sh_list_packages=(pkg)
    _stow_sh_target="$BATS_TEST_TMPDIR/outer/home"
    run stow_sh::setup_paths
    [ "$status" -eq 1 ]
    [[ "$output" == *"Target directory"* ]]
}

@test "discovery: packages are the visible directories, in sorted order" {
    local dir="$BATS_TEST_TMPDIR/s"
    mkdir -p "$dir/b" "$dir/a c" "$dir/-d" "$dir/"$'n\nl\n' "$dir/.hidden" "$dir/dot-x" "$dir/b/nested"
    touch "$dir/file"
    ln -s b "$dir/link"

    stow_sh::__discover_packages "$dir"
    [ "${#_stow_sh_discovered[@]}" -eq 5 ]
    [[ " ${_stow_sh_discovered[*]} " == *" -d "* ]]
    [[ " ${_stow_sh_discovered[*]} " == *" a c b "* ]]
    [[ " ${_stow_sh_discovered[*]} " == *$' n\nl\n '* ]]
    [[ " ${_stow_sh_discovered[*]} " == *" dot-x "* ]]

    _stow_sh_dotfiles=true
    stow_sh::__discover_packages "$dir"
    [ "${#_stow_sh_discovered[@]}" -eq 4 ]

    stow_sh::__discover_packages "$dir/b/nested"
    [ "${#_stow_sh_discovered[@]}" -eq 0 ]
}

@test "setup_paths: a source or a target that cannot be resolved is an error" {
    mkdir -p "$BATS_TEST_TMPDIR/s/pkg"
    parse_no_git -d "$BATS_TEST_TMPDIR/missing/s" pkg
    run stow_sh::setup_paths
    [ "$status" -eq 1 ]
    [[ "$output" == *"Cannot resolve the directory '$BATS_TEST_TMPDIR/missing/s'"* ]]

    _stow_sh_dir="$BATS_TEST_TMPDIR/s"
    _stow_sh_target="$BATS_TEST_TMPDIR/missing/t"
    run stow_sh::setup_paths
    [ "$status" -eq 1 ]
    [[ "$output" == *"Cannot resolve the directory '$BATS_TEST_TMPDIR/missing/t'"* ]]

# --- __scan_source_dir ---

@test "__scan_source_dir: finds the directory that parse_args finds" {
    local -a lines=(
        "-d X p" "-dX p" "-vdX p" "-vd X p" "-vnd X" "--dir X p" "--dir=X p"
        "-d A --dir=B p" "--dir A -dB p" "p -d X" "-S a -d X -D b"
        "-i -d p" "-i -d -d X p" "-I -dA p" "-id -t dY -d X p" "-vi -d p" "-t -d p"
        "--ignore -dA p" "--ignore-glob -d p" "--target -dA -d X p" "--defer -d p"
        "--override --dir=A p" "--ignore=-d p" "--dir -dX p" "-d --dir=X p" "-d -- p"
        "-- -d X" "-d A -- -d B" "-v-d A" "p -- --dir=X" "--dotfiles p" "p"
    )
    local line parsed
    for line in "${lines[@]}"; do
        # shellcheck disable=SC2086
        parsed="$(parse_no_git $line && printf '%s' "$_stow_sh_dir")"
        # shellcheck disable=SC2086
        stow_sh::__scan_source_dir $line
        echo "line: $line, parsed: $parsed, scanned: $_stow_sh_scanned_dir"
        [ "$_stow_sh_scanned_dir" = "$parsed" ]
    done
}

@test "__scan_source_dir: keeps the directory as typed and changes no option" {
    stow_sh::__scan_source_dir -vf -d '~/a b$(x)' --dotfiles
    [ "$_stow_sh_scanned_dir" = '~/a b$(x)' ]
    [ "$_stow_sh_scanned_dotfiles" = true ]
    [ -z "$_stow_sh_dir" ]
    ! stow_sh::is_dotfiles
    ! stow_sh::is_force

    stow_sh::__scan_source_dir
    [ -z "$_stow_sh_scanned_dir" ]
    [ "$_stow_sh_scanned_dotfiles" = false ]
}

@test "__scan_source_dir: accepts a line that ends before the value" {
    local line
    for line in "-d" "-vd" "--dir" "-t" "--defer" "-" "--dir="; do
        stow_sh::__scan_source_dir -d A "$line"
        [ "$line" = "--dir=" ] || [ "$_stow_sh_scanned_dir" = A ]
    done
    [ -z "$_stow_sh_scanned_dir" ]
}

@test "__scan_source_dir: finds --dotfiles only where it is an option" {
    stow_sh::__scan_source_dir -i --dotfiles p
    [ "$_stow_sh_scanned_dotfiles" = false ]
    stow_sh::__scan_source_dir -- --dotfiles
    [ "$_stow_sh_scanned_dotfiles" = false ]
}

# --- The usage text, the parser and the documentation hold the same options ---

# Print the option labels of the parser, one on each line, such as "--dir=*".
parser_labels() {
    declare -f stow_sh::parse_args | grep -E '^ *-[^ ]+( \| -[^ ]+)*\)$' \
        | tr -d ' )' | tr '|' '\n' | grep -v -x -e '--' -e '-\*' | sort -u
}

# Print the spellings of the usage text, one on each line, such as "--dir=".
usage_spellings() {
    source "$BATS_TEST_DIRNAME/../src/generate.sh"
    stow_sh::__usage_options
    printf '%s\n' "${_stow_sh_option_spellings[@]}" | tr ' ' '\n' | sort -u
}

@test "usage: the options are those of the parser" {
    local parser usage
    parser="$(parser_labels | sed 's/=\*$//' | sort -u)"
    usage="$(usage_spellings | sed 's/=$//' | sort -u)"
    diff <(echo "$parser") <(echo "$usage")
    [ "$(wc -l <<< "$usage")" -gt 30 ]
}

@test "usage: the options that take a value are those of the parser" {
    local i spelling shorts="" labels
    local -a longs=()
    labels="$(parser_labels)"
    source "$BATS_TEST_DIRNAME/../src/generate.sh"
    stow_sh::__usage_options
    for i in "${!_stow_sh_option_spellings[@]}"; do
        for spelling in ${_stow_sh_option_spellings[i]}; do
            if [[ -z "${_stow_sh_option_values[i]}" ]]; then
                # shellcheck disable=SC2076
                [[ "$spelling" != *= ]]
            elif [[ "$spelling" == *= ]]; then
                grep -q -x -F -e "$spelling*" <<< "$labels"
            elif [[ "$spelling" == --* ]]; then
                longs+=("$spelling")
                grep -q -x -F -e "$spelling=*" <<< "$labels"
            else
                shorts+="${spelling#-}"
            fi
        done
    done
    [ "$shorts" = "$_STOW_SH_VALUE_SHORTS" ]
    [ "${longs[*]}" = "${_STOW_SH_VALUE_LONGS[*]}" ]
}

@test "usage: the value words are the words that the parser accepts" {
    local word
    for word in ${_STOW_SH_VALUE_WORDS[WHEN]}; do
        parse_no_git "--color=$word" -S pkg
        [ "$(stow_sh::get_color_mode)" = "$word" ]
    done
    for word in sometimes "auto always" ""; do
        run parse_no_git "--color=$word" -S pkg
        [ "$status" -eq 1 ]
        [ "$output" = "[ERR] Invalid color mode: '$word' (expected auto, always or never)" ]
    done
}

@test "usage: docs/usage.md holds each long option" {
    local block spelling
    block="$(awk '/^```/ { n++; next } n == 1' "$BATS_TEST_DIRNAME/../docs/usage.md")"
    [ -n "$block" ]
    while IFS= read -r spelling; do
        echo "option: $spelling"
        grep -q -E -e "(^|[ /])${spelling}([ ,=]|\$)" <<< "$block"
    done < <(usage_spellings | grep '^--' | sed 's/=$//')
}
