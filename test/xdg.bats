#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

load helpers

setup() {
    source "$BATS_TEST_DIRNAME/../src/log.sh"
    source "$BATS_TEST_DIRNAME/../src/path.sh"
    source "$BATS_TEST_DIRNAME/../src/xdg.sh"
}

# --- compute_xdg_barriers ---

@test "compute_xdg_barriers returns .config when XDG_CONFIG_HOME is under target" {
    XDG_CONFIG_HOME="/home/user/.config" \
        run as_lines stow_sh::compute_xdg_barriers "/home/user"
    [ "$status" -eq 0 ]
    [[ "$output" == *".config"* ]]
}

@test "compute_xdg_barriers returns .local/share for XDG_DATA_HOME" {
    XDG_DATA_HOME="/home/user/.local/share" \
        run as_lines stow_sh::compute_xdg_barriers "/home/user"
    [ "$status" -eq 0 ]
    [[ "$output" == *".local/share"* ]]
}

@test "compute_xdg_barriers returns multiple barriers for multiple XDG vars" {
    XDG_CONFIG_HOME="/home/user/.config" \
    XDG_DATA_HOME="/home/user/.local/share" \
    XDG_CACHE_HOME="/home/user/.cache" \
        run as_lines stow_sh::compute_xdg_barriers "/home/user"
    [ "$status" -eq 0 ]
    [[ "$output" == *".config"* ]]
    [[ "$output" == *".local/share"* ]]
    [[ "$output" == *".cache"* ]]
}

@test "compute_xdg_barriers skips unset variables" {
    unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_BIN_HOME XDG_RUNTIME_DIR
    run as_lines stow_sh::compute_xdg_barriers "/home/user"
    [ "$status" -eq 0 ]
    [ "$output" = "" ]
}

@test "compute_xdg_barriers skips XDG dirs not under target" {
    XDG_CONFIG_HOME="/other/path/.config" \
    XDG_RUNTIME_DIR="/run/user/1000" \
        run as_lines stow_sh::compute_xdg_barriers "/home/user"
    [ "$status" -eq 0 ]
    [ "$output" = "" ]
}

@test "compute_xdg_barriers handles XDG_BIN_HOME" {
    XDG_BIN_HOME="/home/user/.local/bin" \
        run as_lines stow_sh::compute_xdg_barriers "/home/user"
    [ "$status" -eq 0 ]
    [[ "$output" == *".local/bin"* ]]
}

@test "compute_xdg_barriers handles XDG_STATE_HOME" {
    XDG_STATE_HOME="/home/user/.local/state" \
        run as_lines stow_sh::compute_xdg_barriers "/home/user"
    [ "$status" -eq 0 ]
    [[ "$output" == *".local/state"* ]]
}

@test "compute_xdg_barriers handles non-standard XDG paths" {
    XDG_CONFIG_HOME="/home/user/myconfig" \
        run as_lines stow_sh::compute_xdg_barriers "/home/user"
    [ "$status" -eq 0 ]
    [[ "$output" == *"myconfig"* ]]
}

@test "compute_xdg_barriers handles target with trailing slash" {
    XDG_CONFIG_HOME="/home/user/.config" \
        run as_lines stow_sh::compute_xdg_barriers "/home/user/"
    [ "$status" -eq 0 ]
    [[ "$output" == *".config"* ]]
}

@test "compute_xdg_barriers: real-world scenario with all common XDG vars" {
    XDG_CONFIG_HOME="/home/user/.config" \
    XDG_DATA_HOME="/home/user/.local/share" \
    XDG_STATE_HOME="/home/user/.local/state" \
    XDG_CACHE_HOME="/home/user/.cache" \
    XDG_BIN_HOME="/home/user/.local/bin" \
    XDG_RUNTIME_DIR="/run/user/1000" \
        run as_lines stow_sh::compute_xdg_barriers "/home/user"
    [ "$status" -eq 0 ]
    [[ "$output" == *".config"* ]]
    [[ "$output" == *".local/share"* ]]
    [[ "$output" == *".local/state"* ]]
    [[ "$output" == *".cache"* ]]
    [[ "$output" == *".local/bin"* ]]
    # XDG_RUNTIME_DIR is /run/... — not under /home/user, should be absent
    [[ "$output" != *"/run/"* ]]
}

@test "compute_xdg_barriers keeps the written path of a symlink below the target" {
    local dir="$BATS_TEST_TMPDIR"
    mkdir -p "$dir/home/real" "$dir/ext"
    ln -s ../ext "$dir/home/.config"
    ln -s real "$dir/home/.local"
    ln -s home "$dir/alias"

    # The symlink leads out of the target.
    XDG_CONFIG_HOME="$dir/home/.config" run as_lines stow_sh::compute_xdg_barriers "$dir/home"
    [ "$status" -eq 0 ]
    [ "$output" = ".config" ]
    # The same through a symlinked $HOME, for each form of the target.
    XDG_CONFIG_HOME="$dir/alias/.config" run as_lines stow_sh::compute_xdg_barriers "$dir/home"
    [ "$output" = ".config" ]
    XDG_CONFIG_HOME="$dir/home/.config" run as_lines stow_sh::compute_xdg_barriers "$dir/alias"
    [ "$output" = ".config" ]
    # The symlink stays below the target: both paths name the directory.
    XDG_DATA_HOME="$dir/alias/.local/share" run as_lines stow_sh::compute_xdg_barriers "$dir/home"
    [ "$(sort <<< "$output")" = $'.local/share\nreal/share' ]
    # A path that only resolves into another directory is no barrier.
    XDG_CONFIG_HOME="$dir/ext" run as_lines stow_sh::compute_xdg_barriers "$dir/home"
    [ "$output" = "" ]
}

@test "compute_xdg_barriers handles a directory name with a newline" {
    local -a barriers
    mapfile -d '' -t barriers < <(XDG_CONFIG_HOME=$'/home/user/.con\nfig\n' stow_sh::compute_xdg_barriers "/home/user")
    [ "${#barriers[@]}" -eq 1 ]
    [ "${barriers[0]}" = $'.con\nfig\n' ]
}
