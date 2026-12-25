#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

setup() {
    export STOW_ROOT="$BATS_TEST_DIRNAME/.."
    source "$BATS_TEST_DIRNAME/../src/log.sh"
    source "$BATS_TEST_DIRNAME/../src/conditions.sh"
    stow_sh::load_condition_plugins
}

# --- stow_sh::has_annotation ---

@test "has_annotation returns 0 for annotated filename" {
    run stow_sh::has_annotation "file##os.linux"
    [ "$status" -eq 0 ]
}

@test "has_annotation returns 1 for plain filename" {
    run stow_sh::has_annotation "file.txt"
    [ "$status" -eq 1 ]
}

@test "has_annotation returns 0 for annotated path segment" {
    run stow_sh::has_annotation "dir##docker/file.txt"
    [ "$status" -eq 0 ]
}

# --- stow_sh::any_has_annotation ---

@test "any_has_annotation returns 0 when one path has ##" {
    run stow_sh::any_has_annotation "foo.txt" "bar##os.linux" "baz.sh"
    [ "$status" -eq 0 ]
}

@test "any_has_annotation returns 1 when no paths have ##" {
    run stow_sh::any_has_annotation "foo.txt" "bar.sh" "baz/qux.conf"
    [ "$status" -eq 1 ]
}

# --- stow_sh::extract_conditions ---

@test "extract_conditions returns condition string" {
    run stow_sh::extract_conditions "file##os.linux,shell.bash"
    [ "$status" -eq 0 ]
    [ "$output" = "os.linux,shell.bash" ]
}

@test "extract_conditions handles negated conditions" {
    run stow_sh::extract_conditions "file##!docker"
    [ "$status" -eq 0 ]
    [ "$output" = "!docker" ]
}

@test "extract_conditions returns empty for plain path" {
    run stow_sh::extract_conditions "file.txt"
    [ "$status" -eq 0 ]
    [ "$output" = "" ]
}

@test "extract_conditions uses basename only" {
    run stow_sh::extract_conditions "dir##os.linux/file##shell.bash"
    [ "$status" -eq 0 ]
    [ "$output" = "shell.bash" ]
}

# --- stow_sh::sanitize_path ---

@test "sanitize_path strips single annotation" {
    run stow_sh::sanitize_path "file##os.linux"
    [ "$status" -eq 0 ]
    [ "$output" = "file" ]
}

@test "sanitize_path strips multiple annotations in path" {
    run stow_sh::sanitize_path "foo##os.linux/bar##wm.sway"
    [ "$status" -eq 0 ]
    [ "$output" = "foo/bar" ]
}

@test "sanitize_path passes through plain paths unchanged" {
    run stow_sh::sanitize_path "foo/bar/baz.txt"
    [ "$status" -eq 0 ]
    [ "$output" = "foo/bar/baz.txt" ]
}

@test "sanitize_path handles mixed annotated and plain segments" {
    run stow_sh::sanitize_path ".config/mise/conf.d/20-desktop.toml##!docker"
    [ "$status" -eq 0 ]
    [ "$output" = ".config/mise/conf.d/20-desktop.toml" ]
}

# --- stow_sh::check_conditions ---

@test "check_conditions returns 0 for plain path (no conditions)" {
    run stow_sh::check_conditions "file.txt"
    [ "$status" -eq 0 ]
}

@test "check_conditions returns 0 for exe condition when command exists" {
    run stow_sh::check_conditions "file##exe.bash"
    [ "$status" -eq 0 ]
}

@test "check_conditions returns 1 for exe condition when command missing" {
    run stow_sh::check_conditions "file##exe.nonexistent_binary_xyz_999"
    [ "$status" -eq 1 ]
}

@test "check_conditions returns 0 for negated condition that fails" {
    # !exe.nonexistent → condition fails → negation makes it pass
    run stow_sh::check_conditions "file##!exe.nonexistent_binary_xyz_999"
    [ "$status" -eq 0 ]
}

@test "check_conditions returns 1 for negated condition that passes" {
    # !exe.bash → condition passes → negation makes it fail
    run stow_sh::check_conditions "file##!exe.bash"
    [ "$status" -eq 1 ]
}

@test "check_conditions returns 1 for unknown condition type" {
    run stow_sh::check_conditions "file##unknown.value"
    [ "$status" -eq 1 ]
}

@test "check_conditions handles comma-separated conditions (all pass)" {
    run stow_sh::check_conditions "file##exe.bash,extension.sh"
    [ "$status" -eq 0 ]
}

@test "check_conditions fails if any condition in comma list fails" {
    run stow_sh::check_conditions "file##exe.bash,exe.nonexistent_binary_xyz_999"
    [ "$status" -eq 1 ]
}

@test "check_conditions returns 0 for docker negation outside docker" {
    # We're not inside docker (no /.dockerenv), so !docker should pass
    if [[ -f /.dockerenv ]]; then
        skip "Running inside Docker — cannot test !docker"
    fi
    run stow_sh::check_conditions "20-desktop.toml##!docker"
    [ "$status" -eq 0 ]
}

# --- stow_sh::condition::container ---

@test "condition::container returns 0 when \$container is set" {
    container=podman run stow_sh::condition::container
    [ "$status" -eq 0 ]
}

@test "condition::container returns 1 outside any container" {
    if [[ -f /.dockerenv || -f /run/.containerenv || -n ${container:-} ]]; then
        skip "Running inside a container — cannot test negative case"
    fi
    container='' run stow_sh::condition::container
    [ "$status" -eq 1 ]
}

@test "check_conditions returns 0 for container negation outside containers" {
    if [[ -f /.dockerenv || -f /run/.containerenv || -n ${container:-} ]]; then
        skip "Running inside a container — cannot test !container"
    fi
    run stow_sh::check_conditions "20-desktop.toml##!container"
    [ "$status" -eq 0 ]
}

# --- stow_sh::condition::extension ---

@test "condition::extension always returns 0" {
    run stow_sh::condition::extension
    [ "$status" -eq 0 ]
}

# --- stow_sh::condition::no ---

@test "condition::no always returns 1" {
    run stow_sh::condition::no
    [ "$status" -eq 1 ]
}

@test "check_conditions skips file annotated with ##no" {
    run stow_sh::check_conditions "lazy-lock.json##no"
    [ "$status" -eq 1 ]
}

@test "check_conditions deploys file annotated with ##!no (negated)" {
    run stow_sh::check_conditions "important.json##!no"
    [ "$status" -eq 0 ]
}

# --- stow_sh::condition::shell ---

@test "condition::shell matches current shell" {
    local expected
    expected="$(basename "$SHELL")"
    run stow_sh::condition::shell "$expected"
    [ "$status" -eq 0 ]
}

@test "condition::shell rejects non-matching shell" {
    run stow_sh::condition::shell "nonexistent_shell_xyz"
    [ "$status" -eq 1 ]
}

# --- stow_sh::condition::exe ---

@test "condition::exe returns 0 for existing command" {
    run stow_sh::condition::exe "bash"
    [ "$status" -eq 0 ]
}

@test "condition::exe returns 1 for missing command" {
    run stow_sh::condition::exe "nonexistent_binary_xyz_999"
    [ "$status" -eq 1 ]
}

# --- stow_sh::load_condition_plugins ---

@test "load_condition_plugins loads custom condition from XDG dir" {
    local tmpdir
    tmpdir="$(mktemp -d)"
    mkdir -p "$tmpdir/stow.sh/conditions"

    cat > "$tmpdir/stow.sh/conditions/greeting.sh" <<'PLUGIN'
stow_sh::condition::greeting() {
    [[ "$1" == "hello" ]]
}
PLUGIN

    XDG_CONFIG_HOME="$tmpdir" stow_sh::load_condition_plugins

    # The plugin should now be callable
    run stow_sh::condition::greeting "hello"
    [ "$status" -eq 0 ]

    run stow_sh::condition::greeting "goodbye"
    [ "$status" -eq 1 ]

    rm -rf "$tmpdir"
}

@test "load_condition_plugins makes custom condition usable via check_conditions" {
    local tmpdir
    tmpdir="$(mktemp -d)"
    mkdir -p "$tmpdir/stow.sh/conditions"

    cat > "$tmpdir/stow.sh/conditions/testcond.sh" <<'PLUGIN'
stow_sh::condition::testcond() {
    [[ "$1" == "yes" ]]
}
PLUGIN

    XDG_CONFIG_HOME="$tmpdir" stow_sh::load_condition_plugins

    # Use it through the full check_conditions pipeline
    run stow_sh::check_conditions "file##testcond.yes"
    [ "$status" -eq 0 ]

    run stow_sh::check_conditions "file##testcond.no"
    [ "$status" -eq 1 ]

    # Negation should work too
    run stow_sh::check_conditions "file##!testcond.no"
    [ "$status" -eq 0 ]

    rm -rf "$tmpdir"
}

@test "load_condition_plugins succeeds silently when dir does not exist" {
    local tmpdir
    tmpdir="$(mktemp -d)"
    # Don't create the conditions dir
    run bash -c "source '$BATS_TEST_DIRNAME/../src/log.sh'; source '$BATS_TEST_DIRNAME/../src/conditions.sh'; XDG_CONFIG_HOME='$tmpdir' stow_sh::load_condition_plugins"
    [ "$status" -eq 0 ]
    rm -rf "$tmpdir"
}

@test "load_condition_plugins ignores non-.sh files" {
    local tmpdir
    tmpdir="$(mktemp -d)"
    mkdir -p "$tmpdir/stow.sh/conditions"

    # .txt file should be ignored
    cat > "$tmpdir/stow.sh/conditions/notes.txt" <<'FILE'
stow_sh::condition::shouldnotload() { return 0; }
FILE

    XDG_CONFIG_HOME="$tmpdir" stow_sh::load_condition_plugins

    # The function should NOT have been loaded
    run stow_sh::check_conditions "file##shouldnotload"
    [ "$status" -eq 1 ]

    rm -rf "$tmpdir"
}

# --- Directory-level condition propagation ---

@test "check_conditions propagates ##no from directory segment to file" {
    run stow_sh::check_conditions "lib##no/src/main.sh"
    [ "$status" -eq 1 ]
}

@test "check_conditions propagates condition from parent dir to nested file" {
    run stow_sh::check_conditions "tools##exe.nonexistent_tool_xyz/config.toml"
    [ "$status" -eq 1 ]
}

@test "check_conditions passes when directory condition is met" {
    run stow_sh::check_conditions "tools##exe.ls/config.toml"
    [ "$status" -eq 0 ]
}

@test "check_conditions evaluates conditions on multiple path segments" {
    # dir condition passes (ls exists), file condition fails (nonexistent)
    run stow_sh::check_conditions "tools##exe.ls/config##exe.nonexistent_xyz"
    [ "$status" -eq 1 ]
}

@test "check_conditions passes when all segment conditions pass" {
    run stow_sh::check_conditions "tools##exe.ls/config##extension.sh"
    [ "$status" -eq 0 ]
}

# --- stow_sh::condition::os ---

# Point the os condition at a sample os-release and a fixed kernel name.
fake_os() {
    _stow_sh_os_release_file="$BATS_TEST_TMPDIR/os-release"
    printf '%s\n' "$@" > "$_stow_sh_os_release_file"
    uname() { echo "Linux"; }
}

@test "condition::os matches ID" {
    fake_os 'NAME="Arch Linux"' 'ID=arch'
    run stow_sh::condition::os "arch"
    [ "$status" -eq 0 ]
}

@test "condition::os ignores ID_LIKE" {
    fake_os 'ID=ubuntu' 'ID_LIKE=debian'
    run stow_sh::condition::os "debian"
    [ "$status" -eq 1 ]
}

@test "condition::os matches the lowercased NAME" {
    fake_os "NAME='Fancy Distro'" 'ID=fancy'
    run stow_sh::condition::os "fancy distro"
    [ "$status" -eq 0 ]
}

@test "condition::os matches the kernel name" {
    fake_os 'NAME="Ubuntu"' 'ID=ubuntu'
    run stow_sh::condition::os "linux"
    [ "$status" -eq 0 ]
}

@test "condition::os ignores the case of the argument" {
    fake_os 'ID=ubuntu'
    run stow_sh::condition::os "Ubuntu"
    [ "$status" -eq 0 ]
}

@test "condition::os rejects another OS" {
    fake_os 'NAME="Ubuntu"' 'ID=ubuntu' 'ID_LIKE=debian' 'VERSION_ID="24.04"'
    run stow_sh::condition::os "arch"
    [ "$status" -eq 1 ]
    run stow_sh::condition::os "24.04"
    [ "$status" -eq 1 ]
}

@test "condition::os reads a last line without a newline" {
    fake_os
    printf 'ID=alpine' > "$_stow_sh_os_release_file"
    run stow_sh::condition::os "alpine"
    [ "$status" -eq 0 ]
}

@test "condition::os matches the kernel name without an os-release file" {
    _stow_sh_os_release_file="$BATS_TEST_TMPDIR/missing"
    uname() { echo "Darwin"; }
    run stow_sh::condition::os "darwin"
    [ "$status" -eq 0 ]
    run stow_sh::condition::os "linux"
    [ "$status" -eq 1 ]
}

@test "condition::os does not execute os-release" {
    fake_os "ID=\$(touch $BATS_TEST_TMPDIR/executed)"
    run stow_sh::condition::os "linux"
    [ "$status" -eq 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/executed" ]
}

@test "condition::os caches the names for the run" {
    fake_os 'ID=arch'
    stow_sh::condition::os "arch"
    printf 'ID=debian\n' > "$_stow_sh_os_release_file"
    run stow_sh::condition::os "arch"
    [ "$status" -eq 0 ]
    run stow_sh::condition::os "debian"
    [ "$status" -eq 1 ]
}

# --- stow_sh::condition::os-like ---

@test "condition::os-like matches ID and every word of ID_LIKE" {
    fake_os 'ID=pop' 'ID_LIKE="ubuntu debian"'
    local name
    for name in pop ubuntu Debian; do
        run stow_sh::condition::os-like "$name"
        [ "$status" -eq 0 ]
    done
}

@test "condition::os-like ignores NAME and the kernel name" {
    fake_os 'NAME="Fancy"' 'ID=pop'
    run stow_sh::condition::os-like "fancy"
    [ "$status" -eq 1 ]
    run stow_sh::condition::os-like "linux"
    [ "$status" -eq 1 ]
}

@test "condition::os-like works when its plugin loads before os.sh" {
    unset -f stow_sh::condition::os stow_sh::condition::os-like
    source "$STOW_ROOT/conditions.d/os-like.sh"
    source "$STOW_ROOT/conditions.d/os.sh"
    fake_os 'ID=ubuntu' 'ID_LIKE=debian'
    run stow_sh::__eval_condition_string "os-like.debian,!os.debian" "file"
    [ "$status" -eq 0 ]
}

# --- stow_sh::condition::exe / wm with a dot in the name ---

@test "condition::exe and condition::wm use the full name of a program with dots" {
    mkdir "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/tool9.11"
    printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/plain9"
    chmod +x "$BATS_TEST_TMPDIR/bin/"*
    PATH="$BATS_TEST_TMPDIR/bin:$PATH"

    stow_sh::check_conditions "file##exe.tool9.11"
    stow_sh::check_conditions "file##wm.tool9.11"
    stow_sh::check_conditions "file##exe.plain9"
    # A program with the first part of the name is another program.
    ! stow_sh::check_conditions "file##exe.plain9.11" || false
    ! stow_sh::check_conditions "file##wm.plain9.11" || false
    ! stow_sh::check_conditions "file##exe.tool9" || false
    ! stow_sh::check_conditions "file##exe" || false
}

# --- stow_sh::condition::host / user / arch ---

# Evaluate an annotation as a stow does, with the state of the test shell.
_met() { stow_sh::check_conditions "file##$1"; }

@test "condition::host matches the full and the short name in any case" {
    uname() { [ "$1" = -n ] && echo "Thor.Example.com"; }
    scutil() { return 1; }
    _met host.thor
    _met host.THOR
    _met host.thor.example.com
    ! _met host.thor.example || false
    ! _met host.example.com || false
    ! _met host.tho || false
    ! _met host || false
    _met '!host.loki'
}

@test "condition::host matches the local name of a Mac, and asks once" {
    uname() { echo call >> "$BATS_TEST_TMPDIR/calls" && echo "dhcp-12.example.net"; }
    scutil() { [ "$*" = "--get LocalHostName" ] && echo "Davids-MacBook"; }
    _met host.davids-macbook
    _met host.dhcp-12
    ! _met host.other || false
    [ "$(grep -c call "$BATS_TEST_TMPDIR/calls")" -eq 1 ]
}

@test "condition::host is false when the name is not known" {
    uname() { return 1; }
    scutil() { return 1; }
    ! _met host.thor || false
    ! _met host || false
}

@test "condition::user matches the login name exactly" {
    id() { [ "$1" = -un ] && echo "first.last"; }
    _met user.first.last
    ! _met user.first || false
    ! _met user.First.Last || false
    ! _met user || false
    _met '!user.root'
}

@test "condition::user is false when the name is not known" {
    id() { return 1; }
    ! _met user.alice || false
}

@test "condition::arch matches both names of an architecture" {
    local machine
    for machine in arm64 aarch64; do
        uname() { [ "$1" = -m ] && echo "$machine"; }
        _stow_sh_arch=""
        _met arch.arm64
        _met arch.aarch64
        _met arch.ARM64
        ! _met arch.x86_64 || false
    done
    for machine in amd64 x86_64; do
        _stow_sh_arch=""
        _met arch.x86_64
        _met arch.amd64
        ! _met arch.arm64 || false
        ! _met arch || false
    done
}

@test "condition::host, user and arch match the system that runs the test" {
    _met "host.$(uname -n)"
    _met "user.$(id -un)"
    _met "arch.$(uname -m)"
}

# --- stow_sh::condition::desktop / laptop ---

# Give the laptop condition a system without /sys, and a pmset that prints the
# arguments and counts its calls.
_fake_mac() {
    _stow_sh_power_supply_dir="$BATS_TEST_TMPDIR/none"
    _stow_sh_has_battery=""
    _pmset_output="$1"
    pmset() {
        [ "$*" = "-g batt" ] || return 64
        echo call >> "$BATS_TEST_TMPDIR/calls"
        printf '%s\n' "$_pmset_output"
    }
}

@test "condition::laptop finds a battery of Linux" {
    _stow_sh_power_supply_dir="$BATS_TEST_TMPDIR/power"
    mkdir -p "$_stow_sh_power_supply_dir/AC" "$_stow_sh_power_supply_dir/hidpp_battery_0"
    _stow_sh_has_battery=""
    ! stow_sh::condition::laptop || false

    mkdir "$_stow_sh_power_supply_dir/BAT1"
    _stow_sh_has_battery=""
    stow_sh::condition::laptop
}

@test "condition::laptop finds the battery of a portable Mac, and asks once" {
    _fake_mac "Now drawing from 'AC Power'
 -InternalBattery-0 (id=22806627)	100%; charged; 0:00 remaining present: true"
    stow_sh::condition::laptop
    stow_sh::condition::laptop
    ! stow_sh::condition::desktop || false
    [ "$(grep -c call "$BATS_TEST_TMPDIR/calls")" -eq 1 ]
}

@test "condition::laptop is false on a desktop Mac, also with a UPS" {
    _fake_mac "Now drawing from 'AC Power'"
    ! stow_sh::condition::laptop || false
    stow_sh::condition::desktop

    _fake_mac "Now drawing from 'AC Power'
 -Back-UPS ES 700G FW:871.O4 .I USB FW:O4 (id=3997696)	100%; charging present: true"
    ! stow_sh::condition::laptop || false
}

@test "condition::laptop is false when the system has neither source" {
    _stow_sh_power_supply_dir="$BATS_TEST_TMPDIR/none"
    _stow_sh_has_battery=""
    pmset() { return 1; }
    ! stow_sh::condition::laptop || false
}

@test "condition::desktop is the inverse of condition::laptop" {
    stow_sh::condition::laptop() { return 0; }
    run stow_sh::condition::desktop
    [ "$status" -eq 1 ]

    stow_sh::condition::laptop() { return 1; }
    run stow_sh::condition::desktop
    [ "$status" -eq 0 ]
}

@test "annotations: a newline in a name stays in the name and in the condition" {
    stow_sh::__sanitize_path_var $'a\nb##os.linux/c\n'
    [ "$_stow_sh_sanitized" = $'a\nb/c\n' ]
    stow_sh::__sanitize_path_var $'a##os.linux\n/c'
    [ "$_stow_sh_sanitized" = "a/c" ]

    stow_sh::condition::is() { [[ "$1" == $'x\ny' ]]; }
    stow_sh::check_conditions $'d\n1/f##is.x\ny'
    ! stow_sh::check_conditions $'d\n1/f##is.x\nz'
    ! stow_sh::check_conditions $'d\n1##no/f'
}
