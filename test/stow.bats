#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

load helpers

# Tests for src/stow.sh — stow_package and unstow_package

setup() {
    source "$BATS_TEST_DIRNAME/../src/log.sh"
    source "$BATS_TEST_DIRNAME/../src/path.sh"
    source "$BATS_TEST_DIRNAME/../src/args.sh"
    source "$BATS_TEST_DIRNAME/../src/conditions.sh"
    source "$BATS_TEST_DIRNAME/../src/filter.sh"
    source "$BATS_TEST_DIRNAME/../src/scan.sh"
    source "$BATS_TEST_DIRNAME/../src/fold.sh"
    source "$BATS_TEST_DIRNAME/../src/dotfiles.sh"
    source "$BATS_TEST_DIRNAME/../src/resolve.sh"
    source "$BATS_TEST_DIRNAME/../src/stow.sh"

    # Load built-in condition plugins
    export STOW_ROOT="$BATS_TEST_DIRNAME/.."
    stow_sh::load_condition_plugins

    # Create a tmpdir for each test
    TEST_DIR="$(make_temp_dir)"
    PKG_DIR="$TEST_DIR/source/mypkg"
    TARGET_DIR="$TEST_DIR/target"
    mkdir -p "$PKG_DIR" "$TARGET_DIR"
}

teardown() {
    rm -rf "$TEST_DIR"
}

# =============================================================================
# stow_package — basic symlink creation
# =============================================================================

@test "stow_package creates symlink for a flat file" {
    echo "content" > "$PKG_DIR/.bashrc"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$PKG_DIR/.bashrc")" ]
}

@test "stow_package creates symlink for a directory (fold point)" {
    mkdir -p "$PKG_DIR/.config/nvim/lua"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"
    echo "plugins" > "$PKG_DIR/.config/nvim/lua/plugins.lua"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config/nvim" ]
    [ "$(readlink -f "$TARGET_DIR/.config/nvim")" = "$(readlink -f "$PKG_DIR/.config/nvim")" ]
    # Parent .config should be a real directory, not a symlink
    [ -d "$TARGET_DIR/.config" ]
    [ ! -L "$TARGET_DIR/.config" ]
}

@test "stow_package creates parent directories as needed" {
    mkdir -p "$PKG_DIR/.config/mise/conf.d"
    echo "core" > "$PKG_DIR/.config/mise/conf.d/00-core.toml"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/mise/conf.d/00-core.toml"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config/mise/conf.d/00-core.toml" ]
    [ -d "$TARGET_DIR/.config/mise/conf.d" ]
    [ ! -L "$TARGET_DIR/.config/mise/conf.d" ]
}

@test "stow_package handles multiple targets" {
    echo "bashrc" > "$PKG_DIR/.bashrc"
    mkdir -p "$PKG_DIR/.config/nvim"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc" ".config/nvim"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ -L "$TARGET_DIR/.config/nvim" ]
}

@test "stow_package skips already-stowed targets" {
    echo "content" > "$PKG_DIR/.bashrc"
    ln -s "$PKG_DIR/.bashrc" "$TARGET_DIR/.bashrc"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Already stowed"* ]] || [[ "$output" == *"already stowed"* ]] || [[ "$output" == "" ]]
    [ -L "$TARGET_DIR/.bashrc" ]
}

@test "stow_package returns error on source not found" {
    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" "nonexistent"
    [ "$status" -eq 1 ]
}

# =============================================================================
# stow_package — annotation handling
# =============================================================================

@test "stow_package strips ## annotation from link name" {
    mkdir -p "$PKG_DIR/.config/mise/conf.d"
    echo "core" > "$PKG_DIR/.config/mise/conf.d/20-desktop.toml##extension"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" \
        ".config/mise/conf.d/20-desktop.toml##extension"
    [ "$status" -eq 0 ]
    # Link should use sanitized name (no ##extension)
    [ -L "$TARGET_DIR/.config/mise/conf.d/20-desktop.toml" ]
    [ "$(readlink -f "$TARGET_DIR/.config/mise/conf.d/20-desktop.toml")" = \
      "$(readlink -f "$PKG_DIR/.config/mise/conf.d/20-desktop.toml##extension")" ]
}

@test "stow_package skips file when condition fails" {
    echo "content" > "$PKG_DIR/file##exe.this_command_definitely_does_not_exist_xyz"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" \
        "file##exe.this_command_definitely_does_not_exist_xyz"
    [ "$status" -eq 0 ]
    # File should NOT be linked — condition failed
    [ ! -e "$TARGET_DIR/file" ]
    [ ! -L "$TARGET_DIR/file" ]
}

@test "stow_package deploys file when condition passes" {
    # exe.bash should pass (bash is in PATH)
    echo "content" > "$PKG_DIR/file##exe.bash"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" "file##exe.bash"
    [ "$status" -eq 0 ]
    # Sanitized name "file" should exist as a symlink
    [ -L "$TARGET_DIR/file" ]
}

@test "stow_package handles negated condition" {
    echo "content" > "$PKG_DIR/file##!exe.this_command_definitely_does_not_exist_xyz"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" \
        "file##!exe.this_command_definitely_does_not_exist_xyz"
    [ "$status" -eq 0 ]
    # Negated condition for missing command should pass → file deployed
    [ -L "$TARGET_DIR/file" ]
}

# =============================================================================
# stow_package — conflict handling
# =============================================================================

@test "stow_package errors on conflict with existing file" {
    echo "pkg" > "$PKG_DIR/.bashrc"
    echo "existing" > "$TARGET_DIR/.bashrc"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict"* ]]
    # Original file should be untouched
    [ "$(cat "$TARGET_DIR/.bashrc")" = "existing" ]
}

@test "stow_package errors on conflict with wrong symlink" {
    echo "pkg" > "$PKG_DIR/.bashrc"
    ln -s "/some/other/path" "$TARGET_DIR/.bashrc"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict"* ]]
}

@test "stow_package --force overwrites conflicting symlink" {
    _stow_sh_force=true
    echo "pkg" > "$PKG_DIR/.bashrc"
    ln -s "/some/other/path" "$TARGET_DIR/.bashrc"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$PKG_DIR/.bashrc")" ]
}

@test "stow_package --force overwrites conflicting file" {
    _stow_sh_force=true
    echo "pkg" > "$PKG_DIR/.bashrc"
    echo "existing" > "$TARGET_DIR/.bashrc"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$PKG_DIR/.bashrc")" ]
}

@test "stow_package --adopt moves existing file into package" {
    _stow_sh_adopt=true
    echo "user content" > "$TARGET_DIR/.bashrc"
    echo "pkg content" > "$PKG_DIR/.bashrc"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    # The existing file should have been moved into the package
    [ "$(cat "$PKG_DIR/.bashrc")" = "user content" ]
    # And a symlink should now exist
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$PKG_DIR/.bashrc")" ]
}

# =============================================================================
# stow_package — dry-run mode
# =============================================================================

@test "stow_package --dry-run does not create symlinks" {
    _stow_sh_dry_run=true
    echo "content" > "$PKG_DIR/.bashrc"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD link"* ]]
    # No actual symlink should be created
    [ ! -e "$TARGET_DIR/.bashrc" ]
    [ ! -L "$TARGET_DIR/.bashrc" ]
}

@test "stow_package --dry-run reports conflict resolution with --force" {
    _stow_sh_dry_run=true
    _stow_sh_force=true
    echo "pkg" > "$PKG_DIR/.bashrc"
    ln -s "/some/other/path" "$TARGET_DIR/.bashrc"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD force"* ]]
    # Original symlink should be untouched
    [ "$(readlink "$TARGET_DIR/.bashrc")" = "/some/other/path" ]
}

@test "stow_package --dry-run reports adopt" {
    _stow_sh_dry_run=true
    _stow_sh_adopt=true
    echo "user content" > "$TARGET_DIR/.bashrc"
    echo "pkg content" > "$PKG_DIR/.bashrc"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD adopt"* ]]
    # Nothing should actually change
    [ "$(cat "$TARGET_DIR/.bashrc")" = "user content" ]
    [ "$(cat "$PKG_DIR/.bashrc")" = "pkg content" ]
}

# =============================================================================
# unstow_package — basic symlink removal
# =============================================================================

@test "unstow_package removes symlink pointing to package" {
    echo "content" > "$PKG_DIR/.bashrc"
    ln -s "$PKG_DIR/.bashrc" "$TARGET_DIR/.bashrc"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.bashrc" ]
    [ ! -L "$TARGET_DIR/.bashrc" ]
}

@test "unstow_package removes directory symlink" {
    mkdir -p "$PKG_DIR/.config/nvim"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"
    mkdir -p "$TARGET_DIR/.config"
    ln -s "$PKG_DIR/.config/nvim" "$TARGET_DIR/.config/nvim"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim"
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.config/nvim" ]
    [ ! -L "$TARGET_DIR/.config/nvim" ]
}

@test "unstow_package cleans up empty parent directories" {
    mkdir -p "$PKG_DIR/.config/mise/conf.d"
    echo "core" > "$PKG_DIR/.config/mise/conf.d/00-core.toml"
    mkdir -p "$TARGET_DIR/.config/mise/conf.d"
    ln -s "$PKG_DIR/.config/mise/conf.d/00-core.toml" "$TARGET_DIR/.config/mise/conf.d/00-core.toml"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".config/mise/conf.d/00-core.toml"
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.config/mise/conf.d/00-core.toml" ]
    # Empty dirs should be cleaned up
    [ ! -d "$TARGET_DIR/.config/mise/conf.d" ]
    [ ! -d "$TARGET_DIR/.config/mise" ]
    [ ! -d "$TARGET_DIR/.config" ]
}

@test "unstow_package does not remove non-empty parent directories" {
    mkdir -p "$PKG_DIR/.config/nvim"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"
    mkdir -p "$TARGET_DIR/.config"
    ln -s "$PKG_DIR/.config/nvim" "$TARGET_DIR/.config/nvim"
    echo "other" > "$TARGET_DIR/.config/other.conf"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim"
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.config/nvim" ]
    # .config should remain (has other.conf)
    [ -d "$TARGET_DIR/.config" ]
    [ -f "$TARGET_DIR/.config/other.conf" ]
}

@test "unstow_package handles already-unstowed target" {
    echo "content" > "$PKG_DIR/.bashrc"
    # No symlink exists — already unstowed

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
}

@test "unstow_package skips a symlink pointing elsewhere" {
    echo "content" > "$PKG_DIR/.bashrc"
    ln -s "/some/other/.bashrc" "$TARGET_DIR/.bashrc"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    [[ "$output" == *"~ skip $TARGET_DIR/.bashrc (not a link of "* ]]
    # Symlink should be untouched
    [ "$(readlink "$TARGET_DIR/.bashrc")" = "/some/other/.bashrc" ]
}

@test "unstow_package skips a non-symlink" {
    echo "content" > "$PKG_DIR/.bashrc"
    echo "real file" > "$TARGET_DIR/.bashrc"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    [[ "$output" == *"~ skip $TARGET_DIR/.bashrc (not a link of "* ]]
    # File should be untouched
    [ "$(cat "$TARGET_DIR/.bashrc")" = "real file" ]
}

# =============================================================================
# unstow_package — annotation handling
# =============================================================================

@test "unstow_package handles annotated targets (sanitized link name)" {
    mkdir -p "$PKG_DIR/.config/mise/conf.d"
    echo "content" > "$PKG_DIR/.config/mise/conf.d/20-desktop.toml##extension"
    mkdir -p "$TARGET_DIR/.config/mise/conf.d"
    ln -s "$PKG_DIR/.config/mise/conf.d/20-desktop.toml##extension" \
        "$TARGET_DIR/.config/mise/conf.d/20-desktop.toml"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" \
        ".config/mise/conf.d/20-desktop.toml##extension"
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.config/mise/conf.d/20-desktop.toml" ]
}

# =============================================================================
# unstow_package — dry-run mode
# =============================================================================

@test "unstow_package --dry-run does not remove symlinks" {
    _stow_sh_dry_run=true
    echo "content" > "$PKG_DIR/.bashrc"
    ln -s "$PKG_DIR/.bashrc" "$TARGET_DIR/.bashrc"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD unlink"* ]]
    # Symlink should still exist
    [ -L "$TARGET_DIR/.bashrc" ]
}

# =============================================================================
# stow_package — auto-unfold (fold point vs existing real directory)
# =============================================================================

@test "stow_package auto-unfolds fold point when target is a real directory" {
    # Package has a fold point (directory)
    mkdir -p "$PKG_DIR/.config/nvim/lua"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"
    echo "plugins" > "$PKG_DIR/.config/nvim/lua/plugins.lua"

    # Target already has .config/nvim as a real directory (e.g. app-created files)
    mkdir -p "$TARGET_DIR/.config/nvim"
    echo "app data" > "$TARGET_DIR/.config/nvim/shada"

    # Stow the fold point — should auto-unfold and link children
    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim"
    [ "$status" -eq 0 ]

    # init.lua should be an individual symlink (file)
    [ -L "$TARGET_DIR/.config/nvim/init.lua" ]
    [ "$(readlink -f "$TARGET_DIR/.config/nvim/init.lua")" = "$(readlink -f "$PKG_DIR/.config/nvim/init.lua")" ]

    # lua/ should be a directory symlink (folded — doesn't exist at target)
    [ -L "$TARGET_DIR/.config/nvim/lua" ]
    [ "$(readlink -f "$TARGET_DIR/.config/nvim/lua")" = "$(readlink -f "$PKG_DIR/.config/nvim/lua")" ]
    # Files inside should be accessible through the directory symlink
    [ -e "$TARGET_DIR/.config/nvim/lua/plugins.lua" ]

    # Existing app data should be untouched
    [ -f "$TARGET_DIR/.config/nvim/shada" ]
    [ "$(cat "$TARGET_DIR/.config/nvim/shada")" = "app data" ]

    # .config/nvim should still be a real directory, not a symlink
    [ -d "$TARGET_DIR/.config/nvim" ]
    [ ! -L "$TARGET_DIR/.config/nvim" ]
}

@test "stow_package auto-unfold handles already-stowed files inside real directory" {
    mkdir -p "$PKG_DIR/.config/nvim"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"

    # Target has the directory AND the file is already correctly symlinked
    mkdir -p "$TARGET_DIR/.config/nvim"
    ln -s "$PKG_DIR/.config/nvim/init.lua" "$TARGET_DIR/.config/nvim/init.lua"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim"
    [ "$status" -eq 0 ]
    # Should succeed without error — file already stowed
    [ -L "$TARGET_DIR/.config/nvim/init.lua" ]
}

@test "stow_package auto-unfold --dry-run reports individual links" {
    _stow_sh_dry_run=true
    mkdir -p "$PKG_DIR/.config/nvim"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"

    mkdir -p "$TARGET_DIR/.config/nvim"
    echo "app data" > "$TARGET_DIR/.config/nvim/shada"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim"
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD link"* ]]
    # No actual symlinks should be created
    [ ! -L "$TARGET_DIR/.config/nvim/init.lua" ]
}

@test "stow_package auto-unfold errors on file conflict inside directory" {
    mkdir -p "$PKG_DIR/.config/nvim"
    echo "pkg init" > "$PKG_DIR/.config/nvim/init.lua"

    # Target has a real file at the same path (not a symlink)
    mkdir -p "$TARGET_DIR/.config/nvim"
    echo "existing init" > "$TARGET_DIR/.config/nvim/init.lua"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict"* ]]
    # Original file should be untouched
    [ "$(cat "$TARGET_DIR/.config/nvim/init.lua")" = "existing init" ]
}

@test "stow_package auto-unfold with --force overwrites file conflict inside directory" {
    _stow_sh_force=true
    mkdir -p "$PKG_DIR/.config/nvim"
    echo "pkg init" > "$PKG_DIR/.config/nvim/init.lua"

    mkdir -p "$TARGET_DIR/.config/nvim"
    echo "existing init" > "$TARGET_DIR/.config/nvim/init.lua"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config/nvim/init.lua" ]
    [ "$(readlink -f "$TARGET_DIR/.config/nvim/init.lua")" = "$(readlink -f "$PKG_DIR/.config/nvim/init.lua")" ]
}

@test "stow_package still errors on file conflict (non-directory) without auto-unfold" {
    # Both source and target are files — should NOT auto-unfold
    echo "pkg" > "$PKG_DIR/.bashrc"
    echo "existing" > "$TARGET_DIR/.bashrc"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".bashrc"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict"* ]]
}

# =============================================================================
# unstow_package — auto-unfold (fold point vs existing real directory)
# =============================================================================

@test "unstow_package auto-unfolds when target is a real directory with individual links" {
    mkdir -p "$PKG_DIR/.config/nvim/lua"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"
    echo "plugins" > "$PKG_DIR/.config/nvim/lua/plugins.lua"

    # Target is a real directory with child symlinks (as created by auto-unfold stow):
    # init.lua is a file symlink, lua/ is a directory symlink (folded child)
    mkdir -p "$TARGET_DIR/.config/nvim"
    ln -s "$PKG_DIR/.config/nvim/init.lua" "$TARGET_DIR/.config/nvim/init.lua"
    ln -s "$PKG_DIR/.config/nvim/lua" "$TARGET_DIR/.config/nvim/lua"
    echo "app data" > "$TARGET_DIR/.config/nvim/shada"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim"
    [ "$status" -eq 0 ]

    # Symlinks should be removed
    [ ! -L "$TARGET_DIR/.config/nvim/init.lua" ]
    [ ! -L "$TARGET_DIR/.config/nvim/lua" ]

    # App data should be untouched
    [ -f "$TARGET_DIR/.config/nvim/shada" ]
    [ "$(cat "$TARGET_DIR/.config/nvim/shada")" = "app data" ]
}

@test "unstow_package auto-unfold cleans up empty subdirectories" {
    mkdir -p "$PKG_DIR/.config/nvim/lua"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"
    echo "plugins" > "$PKG_DIR/.config/nvim/lua/plugins.lua"

    # Target has only our symlinks (no app data) — lua is a dir symlink
    mkdir -p "$TARGET_DIR/.config/nvim"
    ln -s "$PKG_DIR/.config/nvim/init.lua" "$TARGET_DIR/.config/nvim/init.lua"
    ln -s "$PKG_DIR/.config/nvim/lua" "$TARGET_DIR/.config/nvim/lua"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim"
    [ "$status" -eq 0 ]

    # All symlinks should be removed
    [ ! -L "$TARGET_DIR/.config/nvim/init.lua" ]
    [ ! -L "$TARGET_DIR/.config/nvim/lua" ]
    # nvim/ should be cleaned up (empty after removing symlinks)
    [ ! -d "$TARGET_DIR/.config/nvim" ]
}

@test "unstow_package auto-unfold --dry-run reports individual unlinks" {
    _stow_sh_dry_run=true
    mkdir -p "$PKG_DIR/.config/nvim"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"

    mkdir -p "$TARGET_DIR/.config/nvim"
    ln -s "$PKG_DIR/.config/nvim/init.lua" "$TARGET_DIR/.config/nvim/init.lua"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim"
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD unlink"* ]]
    # Symlink should still exist
    [ -L "$TARGET_DIR/.config/nvim/init.lua" ]
}

# =============================================================================
# auto-unfold — child directory folding
# =============================================================================

@test "stow_package auto-unfold folds child dirs that don't exist at target" {
    # Package has two subdirectories inside the fold point
    mkdir -p "$PKG_DIR/.config/opencode/agents"
    mkdir -p "$PKG_DIR/.config/opencode/themes"
    echo "review" > "$PKG_DIR/.config/opencode/agents/review.md"
    echo "docs" > "$PKG_DIR/.config/opencode/agents/docs.md"
    echo "dark" > "$PKG_DIR/.config/opencode/themes/dark.json"
    echo "config" > "$PKG_DIR/.config/opencode/opencode.json"

    # Target has .config/opencode as a real directory with app-generated files
    mkdir -p "$TARGET_DIR/.config/opencode"
    echo "lockfile" > "$TARGET_DIR/.config/opencode/bun.lock"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/opencode"
    [ "$status" -eq 0 ]

    # agents/ and themes/ should be directory symlinks (folded — don't exist at target)
    [ -L "$TARGET_DIR/.config/opencode/agents" ]
    [ -L "$TARGET_DIR/.config/opencode/themes" ]
    [ "$(readlink -f "$TARGET_DIR/.config/opencode/agents")" = "$(readlink -f "$PKG_DIR/.config/opencode/agents")" ]
    [ "$(readlink -f "$TARGET_DIR/.config/opencode/themes")" = "$(readlink -f "$PKG_DIR/.config/opencode/themes")" ]

    # Files inside should be accessible through directory symlinks
    [ -e "$TARGET_DIR/.config/opencode/agents/review.md" ]
    [ -e "$TARGET_DIR/.config/opencode/agents/docs.md" ]
    [ -e "$TARGET_DIR/.config/opencode/themes/dark.json" ]

    # opencode.json should be an individual file symlink
    [ -L "$TARGET_DIR/.config/opencode/opencode.json" ]

    # App data should be untouched
    [ -f "$TARGET_DIR/.config/opencode/bun.lock" ]
}

@test "stow_package auto-unfold recursively unfolds child dirs that exist at target" {
    # Package has nested structure
    mkdir -p "$PKG_DIR/.config/opencode/agents"
    mkdir -p "$PKG_DIR/.config/opencode/themes"
    echo "review" > "$PKG_DIR/.config/opencode/agents/review.md"
    echo "dark" > "$PKG_DIR/.config/opencode/themes/dark.json"
    echo "config" > "$PKG_DIR/.config/opencode/opencode.json"

    # Target has .config/opencode AND agents/ as real directories
    mkdir -p "$TARGET_DIR/.config/opencode/agents"
    echo "custom" > "$TARGET_DIR/.config/opencode/agents/custom.md"
    echo "lockfile" > "$TARGET_DIR/.config/opencode/bun.lock"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/opencode"
    [ "$status" -eq 0 ]

    # agents/ should remain a real directory (exists at target) — recursively auto-unfolded
    [ -d "$TARGET_DIR/.config/opencode/agents" ]
    [ ! -L "$TARGET_DIR/.config/opencode/agents" ]
    [ -L "$TARGET_DIR/.config/opencode/agents/review.md" ]

    # themes/ should be a directory symlink (doesn't exist at target)
    [ -L "$TARGET_DIR/.config/opencode/themes" ]

    # opencode.json is an individual file symlink
    [ -L "$TARGET_DIR/.config/opencode/opencode.json" ]

    # Existing files untouched
    [ -f "$TARGET_DIR/.config/opencode/agents/custom.md" ]
    [ "$(cat "$TARGET_DIR/.config/opencode/agents/custom.md")" = "custom" ]
    [ -f "$TARGET_DIR/.config/opencode/bun.lock" ]
}

@test "stow_package auto-unfold handles dotfiles inside directory" {
    mkdir -p "$PKG_DIR/.gnupg"
    echo "pinentry" > "$PKG_DIR/.gnupg/gpg-agent.conf"
    echo "hidden" > "$PKG_DIR/.gnupg/.gpg-hidden"

    mkdir -p "$TARGET_DIR/.gnupg"
    echo "secret" > "$TARGET_DIR/.gnupg/trustdb.gpg"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".gnupg"
    [ "$status" -eq 0 ]

    # Both regular and dotfiles should be symlinked
    [ -L "$TARGET_DIR/.gnupg/gpg-agent.conf" ]
    [ -L "$TARGET_DIR/.gnupg/.gpg-hidden" ]
    # Secrets untouched
    [ -f "$TARGET_DIR/.gnupg/trustdb.gpg" ]
}

@test "unstow_package auto-unfold removes folded child dirs and file symlinks" {
    mkdir -p "$PKG_DIR/.config/opencode/agents"
    mkdir -p "$PKG_DIR/.config/opencode/themes"
    echo "review" > "$PKG_DIR/.config/opencode/agents/review.md"
    echo "dark" > "$PKG_DIR/.config/opencode/themes/dark.json"
    echo "config" > "$PKG_DIR/.config/opencode/opencode.json"

    # Set up target as auto-unfold stow would create it:
    # agents/ and themes/ are directory symlinks, opencode.json is a file symlink
    mkdir -p "$TARGET_DIR/.config/opencode"
    ln -s "$PKG_DIR/.config/opencode/agents" "$TARGET_DIR/.config/opencode/agents"
    ln -s "$PKG_DIR/.config/opencode/themes" "$TARGET_DIR/.config/opencode/themes"
    ln -s "$PKG_DIR/.config/opencode/opencode.json" "$TARGET_DIR/.config/opencode/opencode.json"
    echo "lockfile" > "$TARGET_DIR/.config/opencode/bun.lock"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".config/opencode"
    [ "$status" -eq 0 ]

    # All stow-created symlinks removed
    [ ! -L "$TARGET_DIR/.config/opencode/agents" ]
    [ ! -L "$TARGET_DIR/.config/opencode/themes" ]
    [ ! -L "$TARGET_DIR/.config/opencode/opencode.json" ]

    # App data untouched
    [ -f "$TARGET_DIR/.config/opencode/bun.lock" ]
}

# ============================================================
# Ancestor fold point detection during unstow
# ============================================================

@test "unstow_package detects ancestor fold point for individual files" {
    # Simulate: stow created .config -> pkg/.config (fold point),
    # but unstow is called with individual file targets (no-fold mode)
    mkdir -p "$PKG_DIR/.config/nvim"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"

    # Create the fold-point directory symlink manually
    ln -s "$PKG_DIR/.config" "$TARGET_DIR/.config"

    # Unstow with individual file target — should detect ancestor symlink
    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".config/nvim/init.lua"
    [ "$status" -eq 0 ]

    # The ancestor fold point should be removed
    [ ! -e "$TARGET_DIR/.config" ]
}

@test "unstow_package ancestor detection handles multiple files under same fold point" {
    # When multiple files share the same ancestor fold point,
    # the first removes it and the rest see "already unstowed"
    mkdir -p "$PKG_DIR/.config/nvim/lua"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"
    echo "plugins" > "$PKG_DIR/.config/nvim/lua/plugins.lua"

    # Create the fold-point directory symlink
    ln -s "$PKG_DIR/.config" "$TARGET_DIR/.config"

    # Unstow with multiple individual file targets
    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" \
        ".config/nvim/init.lua" ".config/nvim/lua/plugins.lua"
    [ "$status" -eq 0 ]

    # The ancestor fold point should be removed
    [ ! -e "$TARGET_DIR/.config" ]
}

@test "stow_package keeps an ancestor fold point that is still planned" {
    # The target list holds the fold point, so the run keeps it. Each file
    # below it is already stowed through the fold point.
    mkdir -p "$PKG_DIR/.config/nvim"
    echo "init" > "$PKG_DIR/.config/nvim/init.lua"

    # Create the fold-point directory symlink (as if stowed previously)
    ln -s "$PKG_DIR/.config" "$TARGET_DIR/.config"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" \
        ".config" ".config/nvim/init.lua"
    [ "$status" -eq 0 ]
    # Ancestor fold point should still be there (not unfolded, not duplicated)
    [ -L "$TARGET_DIR/.config" ]
    [ "$(readlink -f "$TARGET_DIR/.config")" = "$(readlink -f "$PKG_DIR/.config")" ]
}

# ============================================================
# Stale fold point re-evaluation
# ============================================================
#
# A fold point becomes stale when an earlier run folded a directory and the
# current run does not resolve that directory as a fold point. The usual
# cause is a file that the filter removes, such as a gitignored file. A fold
# point that stays serves that file from inside the package.

@test "stow_package unfolds a stale fold point and evicts unplanned files" {
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/.appdir/config.toml"
    echo "local" > "$PKG_DIR/.appdir/local.conf"

    # An earlier run folded the whole directory
    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    # This run resolves config.toml only. The filter removed local.conf.
    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".appdir/config.toml"
    [ "$status" -eq 0 ]

    # A real directory and a per-file link replace the fold point
    [ -d "$TARGET_DIR/.appdir" ] && [ ! -L "$TARGET_DIR/.appdir" ]
    [ -L "$TARGET_DIR/.appdir/config.toml" ]
    [ "$(readlink -f "$TARGET_DIR/.appdir/config.toml")" = "$(readlink -f "$PKG_DIR/.appdir/config.toml")" ]

    # The run moves the unplanned file out of the package to the target
    [ -f "$TARGET_DIR/.appdir/local.conf" ] && [ ! -L "$TARGET_DIR/.appdir/local.conf" ]
    [ "$(cat "$TARGET_DIR/.appdir/local.conf")" = "local" ]
    [ ! -e "$PKG_DIR/.appdir/local.conf" ]
}

@test "stow_package stale unfold recurses into subdirectories" {
    mkdir -p "$PKG_DIR/.appdir/sub"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/.appdir/sub/config.toml"
    echo "state" > "$PKG_DIR/.appdir/sub/state.db"
    echo "log" > "$PKG_DIR/.appdir/app.log"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".appdir/sub/config.toml"
    [ "$status" -eq 0 ]

    # Both levels become real directories
    [ -d "$TARGET_DIR/.appdir" ] && [ ! -L "$TARGET_DIR/.appdir" ]
    [ -d "$TARGET_DIR/.appdir/sub" ] && [ ! -L "$TARGET_DIR/.appdir/sub" ]
    [ -L "$TARGET_DIR/.appdir/sub/config.toml" ]

    # The run moves the unplanned files at both levels
    [ -f "$TARGET_DIR/.appdir/app.log" ] && [ ! -L "$TARGET_DIR/.appdir/app.log" ]
    [ -f "$TARGET_DIR/.appdir/sub/state.db" ] && [ ! -L "$TARGET_DIR/.appdir/sub/state.db" ]
    [ ! -e "$PKG_DIR/.appdir/app.log" ]
    [ ! -e "$PKG_DIR/.appdir/sub/state.db" ]
}

@test "stow_package stale unfold evicts an unplanned directory whole" {
    mkdir -p "$PKG_DIR/.appdir/cache/inner"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/.appdir/config.toml"
    echo "blob" > "$PKG_DIR/.appdir/cache/inner/blob.bin"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".appdir/config.toml"
    [ "$status" -eq 0 ]

    # The plan holds nothing under cache/, so the directory moves as a unit
    [ -d "$TARGET_DIR/.appdir/cache/inner" ] && [ ! -L "$TARGET_DIR/.appdir/cache" ]
    [ "$(cat "$TARGET_DIR/.appdir/cache/inner/blob.bin")" = "blob" ]
    [ ! -e "$PKG_DIR/.appdir/cache" ]
}

@test "stow_package stale unfold keeps a planned fold point inside it" {
    mkdir -p "$PKG_DIR/.appdir/sub"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/.appdir/sub/config.toml"
    echo "local" > "$PKG_DIR/.appdir/local.conf"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    # .appdir/sub is still foldable. Only .appdir became stale.
    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".appdir/sub"
    [ "$status" -eq 0 ]

    [ -d "$TARGET_DIR/.appdir" ] && [ ! -L "$TARGET_DIR/.appdir" ]
    # The run links the inner fold point and does not unfold it
    [ -L "$TARGET_DIR/.appdir/sub" ]
    [ "$(readlink -f "$TARGET_DIR/.appdir/sub")" = "$(readlink -f "$PKG_DIR/.appdir/sub")" ]
    [ ! -e "$PKG_DIR/.appdir/local.conf" ]
    [ -f "$TARGET_DIR/.appdir/local.conf" ]
}

@test "stow_package stale unfold reports one unfold for many files" {
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "a" > "$PKG_DIR/.appdir/a.toml"
    echo "b" > "$PKG_DIR/.appdir/b.toml"
    echo "local" > "$PKG_DIR/.appdir/local.conf"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" \
        ".appdir/a.toml" ".appdir/b.toml"
    [ "$status" -eq 0 ]
    [ "$(grep -c "unfold" <<< "$output")" -eq 1 ]
    [ -L "$TARGET_DIR/.appdir/a.toml" ]
    [ -L "$TARGET_DIR/.appdir/b.toml" ]
    [ -f "$TARGET_DIR/.appdir/local.conf" ]
}

@test "stow_package --dry-run reports a stale unfold without touching anything" {
    _stow_sh_dry_run=true
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/.appdir/config.toml"
    echo "local" > "$PKG_DIR/.appdir/local.conf"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".appdir/config.toml"
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD unfold"* ]]
    [[ "$output" == *"WOULD evict"* ]]

    # Nothing on disk changes
    [ -L "$TARGET_DIR/.appdir" ]
    [ -f "$PKG_DIR/.appdir/local.conf" ]
}

@test "stow_package stale unfold translates dot- names under --dotfiles" {
    _stow_sh_dotfiles=true
    mkdir -p "$PKG_DIR/dot-appdir"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/dot-appdir/config.toml"
    echo "local" > "$PKG_DIR/dot-appdir/local.conf"

    ln -s "$PKG_DIR/dot-appdir" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" "dot-appdir/config.toml"
    [ "$status" -eq 0 ]

    [ -d "$TARGET_DIR/.appdir" ] && [ ! -L "$TARGET_DIR/.appdir" ]
    [ -L "$TARGET_DIR/.appdir/config.toml" ]
    [ -f "$TARGET_DIR/.appdir/local.conf" ]
    [ ! -e "$PKG_DIR/dot-appdir/local.conf" ]
}

@test "stow_package sweeps a stale fold with no planned link below it" {
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "a" > "$PKG_DIR/.appdir/a.conf"
    echo "b" > "$PKG_DIR/.appdir/b.conf"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    # The filter removed the whole subtree, so the run has no target below
    # the fold point. The per-file walk never sees it — only the sweep does.
    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"unfold"* ]]

    [ -d "$TARGET_DIR/.appdir" ] && [ ! -L "$TARGET_DIR/.appdir" ]
    [ -f "$TARGET_DIR/.appdir/a.conf" ] && [ ! -L "$TARGET_DIR/.appdir/a.conf" ]
    [ -f "$TARGET_DIR/.appdir/b.conf" ]
    [ ! -e "$PKG_DIR/.appdir/a.conf" ]
    [ ! -e "$PKG_DIR/.appdir/b.conf" ]
}

@test "stow_package sweep finds a stale fold below a real target directory" {
    mkdir -p "$PKG_DIR/.config/app"
    git -C "$PKG_DIR" init -q
    echo "local" > "$PKG_DIR/.config/app/local.conf"

    # .config is a real directory at the target; the fold sits one level down
    mkdir -p "$TARGET_DIR/.config"
    ln -s "$PKG_DIR/.config/app" "$TARGET_DIR/.config/app"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 0 ]
    [ -d "$TARGET_DIR/.config/app" ] && [ ! -L "$TARGET_DIR/.config/app" ]
    [ -f "$TARGET_DIR/.config/app/local.conf" ]
    [ ! -e "$PKG_DIR/.config/app/local.conf" ]
}

@test "stow_package sweep keeps a fold point below a planned fold that auto-unfolds" {
    mkdir -p "$PKG_DIR/.pi/agent/skills/commit"
    git -C "$PKG_DIR" init -q
    echo "settings" > "$PKG_DIR/.pi/agent/settings.json"
    echo "skill" > "$PKG_DIR/.pi/agent/skills/commit/SKILL.md"
    git -C "$PKG_DIR" add -A
    git -C "$PKG_DIR" -c user.email=t@t -c user.name=t commit -qm init

    # An earlier run auto-unfolded .pi and .pi/agent into real directories
    # at the target and created the deeper fold point for skills.
    mkdir -p "$TARGET_DIR/.pi/agent"
    ln -s "$PKG_DIR/.pi/agent/settings.json" "$TARGET_DIR/.pi/agent/settings.json"
    ln -s "$PKG_DIR/.pi/agent/skills" "$TARGET_DIR/.pi/agent/skills"

    # The plan holds the whole-package fold. The link loop auto-unfolds it,
    # because the target directories are real. The sweep must not call the
    # deeper fold point stale — it lies below the planned link.
    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".pi"
    [ "$status" -eq 0 ]
    [[ "$output" != *"Refusing to evict"* ]]
    [ -L "$TARGET_DIR/.pi/agent/skills" ]
    [ -f "$PKG_DIR/.pi/agent/skills/commit/SKILL.md" ]
}

@test "stow_package sweep leaves a planned fold point alone" {
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/.appdir/config.toml"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".appdir"
    [ "$status" -eq 0 ]
    [[ "$output" != *"unfold"* ]]
    [ -L "$TARGET_DIR/.appdir" ]
}

@test "stow_package sweep --dry-run reports and changes nothing" {
    _stow_sh_dry_run=true
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "a" > "$PKG_DIR/.appdir/a.conf"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD unfold"* ]]
    [[ "$output" == *"WOULD evict"* ]]
    [ -L "$TARGET_DIR/.appdir" ]
    [ -f "$PKG_DIR/.appdir/a.conf" ]
}

@test "stow_package sweep refuses a fully tracked stale fold" {
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "doc" > "$PKG_DIR/.appdir/notes.md"
    git -C "$PKG_DIR" add -A
    git -C "$PKG_DIR" -c user.email=t@t -c user.name=t commit -qm init

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Refusing to evict"* ]]
    [ -f "$PKG_DIR/.appdir/notes.md" ]
}

@test "stow_package sweep honors --no-evict" {
    _stow_sh_evict=false
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "a" > "$PKG_DIR/.appdir/a.conf"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Stale fold point kept"* ]]
    [ -L "$TARGET_DIR/.appdir" ]
    [ -f "$PKG_DIR/.appdir/a.conf" ]
}

@test "stow_package sweep translates dot- names under --dotfiles" {
    _stow_sh_dotfiles=true
    mkdir -p "$PKG_DIR/dot-appdir"
    git -C "$PKG_DIR" init -q
    echo "a" > "$PKG_DIR/dot-appdir/a.conf"

    ln -s "$PKG_DIR/dot-appdir" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 0 ]
    [ -d "$TARGET_DIR/.appdir" ] && [ ! -L "$TARGET_DIR/.appdir" ]
    [ -f "$TARGET_DIR/.appdir/a.conf" ]
    [ ! -e "$PKG_DIR/dot-appdir/a.conf" ]
}

@test "stow_package sweep skips a foreign symlink at the target" {
    mkdir -p "$PKG_DIR/.appdir" "$TEST_DIR/elsewhere"
    git -C "$PKG_DIR" init -q
    echo "a" > "$PKG_DIR/.appdir/a.conf"

    # The user's own symlink at the fold path points outside the package
    ln -s "$TEST_DIR/elsewhere" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 0 ]
    [[ "$output" != *"unfold"* ]]
    [ "$(readlink "$TARGET_DIR/.appdir")" = "$TEST_DIR/elsewhere" ]
}

@test "stow_package stale unfold refuses to evict a tracked file" {
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/.appdir/config.toml"
    echo "doc" > "$PKG_DIR/.appdir/notes.md"
    git -C "$PKG_DIR" add -A
    git -C "$PKG_DIR" -c user.email=t@t -c user.name=t commit -qm init

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    # The plan excludes notes.md, but git tracks it — a transient filter,
    # not application state. The move must not happen.
    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".appdir/config.toml"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Refusing to evict"* ]]
    [ -f "$PKG_DIR/.appdir/notes.md" ]
}

@test "stow_package stale unfold links a tracked symlink at the target" {
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/.appdir/config.toml"
    ln -s config.toml "$PKG_DIR/.appdir/alias.toml"
    git -C "$PKG_DIR" add -A
    git -C "$PKG_DIR" -c user.email=t@t -c user.name=t commit -qm init
    echo "state" > "$PKG_DIR/.appdir/state.db"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    # The plan holds config.toml only — the scan never emits symlinks. The
    # unfold must not refuse the tracked symlink: it stays in the package
    # and gets a link at the target, so the path it served keeps resolving.
    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".appdir/config.toml"
    [ "$status" -eq 0 ]
    [[ "$output" != *"Refusing to evict"* ]]

    [ -L "$PKG_DIR/.appdir/alias.toml" ]
    [ -L "$TARGET_DIR/.appdir/alias.toml" ]
    [ "$(readlink -f "$TARGET_DIR/.appdir/alias.toml")" = "$(readlink -f "$PKG_DIR/.appdir/config.toml")" ]

    # The untracked file still moves out of the package
    [ -f "$TARGET_DIR/.appdir/state.db" ]
    [ ! -e "$PKG_DIR/.appdir/state.db" ]
}

@test "stow_package stale unfold evicts an untracked symlink" {
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/.appdir/config.toml"
    ln -s /usr/lib/systemd/user/foo.service "$PKG_DIR/.appdir/foo.service"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    # An untracked symlink is application state — it moves to the target.
    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".appdir/config.toml"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.appdir/foo.service" ]
    [ "$(readlink "$TARGET_DIR/.appdir/foo.service")" = "/usr/lib/systemd/user/foo.service" ]
    [ ! -e "$PKG_DIR/.appdir/foo.service" ] && [ ! -L "$PKG_DIR/.appdir/foo.service" ]
}

@test "stow_package --no-evict keeps a stale fold point and warns" {
    _stow_sh_evict=false
    mkdir -p "$PKG_DIR/.appdir"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/.appdir/config.toml"
    echo "local" > "$PKG_DIR/.appdir/local.conf"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".appdir/config.toml"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Stale fold point kept"* ]]

    # Nothing moves, and the fold point stays
    [ -L "$TARGET_DIR/.appdir" ]
    [ -f "$PKG_DIR/.appdir/local.conf" ]
}

@test "stow_package keeps a stale fold point when the package is outside git" {
    mkdir -p "$PKG_DIR/.appdir"
    echo "cfg" > "$PKG_DIR/.appdir/config.toml"
    echo "local" > "$PKG_DIR/.appdir/local.conf"

    ln -s "$PKG_DIR/.appdir" "$TARGET_DIR/.appdir"

    # No git work tree — stow.sh cannot classify the files, so it holds
    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".appdir/config.toml"
    [ "$status" -eq 0 ]
    [[ "$output" == *"outside a git work tree"* ]]
    [ -L "$TARGET_DIR/.appdir" ]
    [ -f "$PKG_DIR/.appdir/local.conf" ]
}

@test "stow_package links correctly through a symlinked intermediate dir" {
    # A pre-existing symlinked dir under the target (e.g. a user's
    # ~/.config -> elsewhere) disables the pure-bash relative-path fast
    # path in __create_link; the realpath fallback must still produce a
    # link that resolves to the package file.
    mkdir -p "$PKG_DIR/.config/app"
    echo "content" > "$PKG_DIR/.config/app/conf.toml"

    # target/.config is a symlink pointing OUTSIDE the package
    mkdir -p "$TEST_DIR/elsewhere"
    ln -s "$TEST_DIR/elsewhere" "$TARGET_DIR/.config"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/app/conf.toml"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config/app/conf.toml" ]
    [ "$(cat "$TARGET_DIR/.config/app/conf.toml")" = "content" ]
    [ "$(readlink -f "$TARGET_DIR/.config/app/conf.toml")" = "$(readlink -f "$PKG_DIR/.config/app/conf.toml")" ]

    # Re-stow must detect "already stowed" through the same fallback
    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/app/conf.toml"
    [ "$status" -eq 0 ]
}

@test "stow_package reports a conflict for a fold point of a prefix-named sibling package" {
    # "mypkg" is a string prefix of "mypkg-extra", but not its parent
    local sibling="$TEST_DIR/source/mypkg-extra"
    mkdir -p "$sibling/app" "$PKG_DIR/app"
    git -C "$TEST_DIR/source" init -q
    echo "theirs" > "$sibling/app/x.conf"
    echo "ours" > "$PKG_DIR/app/y.conf"
    git -C "$TEST_DIR/source" add .
    ln -s "../source/mypkg-extra/app" "$TARGET_DIR/app"
    _stow_sh_source="$TEST_DIR/source"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" "app/y.conf"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: '$TARGET_DIR/app' is a fold point of another package"* ]]
    [[ "$output" != *"unfold"* ]]
    [[ "$output" != *"evict"* ]]

    # The fold point and the content of the other package stay
    [ "$(readlink "$TARGET_DIR/app")" = "../source/mypkg-extra/app" ]
    [ -f "$sibling/app/x.conf" ] && [ ! -L "$sibling/app/x.conf" ]
    [ ! -e "$sibling/app/y.conf" ] && [ ! -L "$sibling/app/y.conf" ]
}

@test "stow_package reports a conflict below a prefix-named sibling's fold point" {
    local sibling="$TEST_DIR/source/mypkg-extra"
    mkdir -p "$sibling/app" "$PKG_DIR/app"
    echo "theirs" > "$sibling/app/x.conf"
    echo "ours" > "$PKG_DIR/app/x.conf"
    ln -s "../source/mypkg-extra/app" "$TARGET_DIR/app"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" "app/x.conf"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: '$TARGET_DIR/app/x.conf' already exists"* ]]
    [ "$(cat "$sibling/app/x.conf")" = "theirs" ]
}

@test "stow_package sweep skips a fold point of a prefix-named sibling package" {
    # No planned link lies below the fold point, so only the sweep sees it
    local sibling="$TEST_DIR/source/mypkg-extra"
    mkdir -p "$sibling/app" "$PKG_DIR/app"
    git -C "$TEST_DIR/source" init -q
    echo "untracked" > "$sibling/app/x.conf"
    echo "filtered" > "$PKG_DIR/app/state"
    echo "rc" > "$PKG_DIR/.rc"
    ln -s "../source/mypkg-extra/app" "$TARGET_DIR/app"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".rc"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/app" ]
    [ -f "$sibling/app/x.conf" ]
}

@test "stow_package unfolds a fold point whose name holds a command substitution" {
    # The name is data. Dropping its cache entry must not run it.
    local name='app$(touch pwned)'
    mkdir -p "$PKG_DIR/$name"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/$name/config.toml"
    echo "state" > "$PKG_DIR/$name/session.dat"
    ln -s "$PKG_DIR/$name" "$TARGET_DIR/$name"
    _stow_sh_readlink_cache["$TARGET_DIR/$name"]="$PKG_DIR/$name"

    # Without `run`: the cache must be visible to the assertions
    cd "$TEST_DIR"
    stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" "$name/config.toml"
    cd "$BATS_TEST_DIRNAME"

    [ ! -e "$TEST_DIR/pwned" ]
    [ -z "${_stow_sh_readlink_cache["$TARGET_DIR/$name"]+set}" ]
    [ -d "$TARGET_DIR/$name" ] && [ ! -L "$TARGET_DIR/$name" ]
    [ -L "$TARGET_DIR/$name/config.toml" ]
    [ -f "$TARGET_DIR/$name/session.dat" ]
}

@test "stow_package --force works through a symlinked target path" {
    # The force guard compares canonical paths, so a target directory that is
    # itself reached through a symlink is not "outside the target".
    ln -s "$TARGET_DIR" "$TEST_DIR/alias"
    echo "ours" > "$PKG_DIR/.rc"
    echo "old" > "$TARGET_DIR/.rc"
    _stow_sh_force=true

    run stow_sh::stow_package "$PKG_DIR" "$TEST_DIR/alias" ".rc"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.rc" ]
}

@test "unstow_package cleans up parents through a symlinked target path" {
    ln -s "$TARGET_DIR" "$TEST_DIR/alias"
    mkdir -p "$PKG_DIR/a/b"
    echo "x" > "$PKG_DIR/a/b/f"
    stow_sh::stow_package "$PKG_DIR" "$TEST_DIR/alias" "a/b/f"

    run stow_sh::unstow_package "$PKG_DIR" "$TEST_DIR/alias" "a/b/f"
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/a" ]
    [ -d "$TARGET_DIR" ]
    [ -L "$TEST_DIR/alias" ]
}

# =============================================================================
# Failing commands
# =============================================================================

# Each test shadows one command with a function that fails, because the suite
# can run as root, where file permissions do not stop a command.

@test "stow_package reports a failed ln as an error" {
    echo "x" > "$PKG_DIR/.rc"
    ln() { return 1; }

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".rc"
    [ "$status" -eq 1 ]
    [[ "$output" == *"[ERR] Operation failed: Linking: '$TARGET_DIR/.rc'"* ]]
    [[ "$output" != *"+ $TARGET_DIR/.rc"* ]]
}

@test "stow_package reports a failed mkdir as an error" {
    mkdir -p "$PKG_DIR/app"
    echo "x" > "$PKG_DIR/app/rc"
    mkdir() { return 1; }

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" "app/rc"
    [ "$status" -eq 1 ]
    [[ "$output" == *"[ERR] Cannot create directory: '$TARGET_DIR/app'"* ]]
    [[ "$output" != *"+ $TARGET_DIR/app/rc"* ]]
}

@test "stow_package --adopt reports a failed mv and keeps both files" {
    echo "ours" > "$PKG_DIR/.rc"
    echo "theirs" > "$TARGET_DIR/.rc"
    _stow_sh_adopt=true
    mv() { return 1; }

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".rc"
    [ "$status" -eq 1 ]
    [[ "$output" == *"[ERR] Operation failed: Adopting:"* ]]
    [[ "$output" != *"+ "* ]]
    [ "$(cat "$PKG_DIR/.rc")" = "ours" ]
    [ ! -L "$TARGET_DIR/.rc" ]
    [ "$(cat "$TARGET_DIR/.rc")" = "theirs" ]
}

@test "stow_package --force reports a failed rm as an error" {
    echo "ours" > "$PKG_DIR/.file"
    echo "ours" > "$PKG_DIR/.link"
    echo "theirs" > "$TARGET_DIR/.file"
    ln -s /nowhere "$TARGET_DIR/.link"
    _stow_sh_force=true
    rm() { return 1; }

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".file" ".link"
    unset -f rm
    [ "$status" -eq 1 ]
    [[ "$output" == *"[ERR] Operation failed: Removing conflicting path: '$TARGET_DIR/.file'"* ]]
    [[ "$output" == *"[ERR] Operation failed: Removing conflicting symlink: '$TARGET_DIR/.link'"* ]]
    [[ "$output" != *"+ "* ]]
}

@test "unstow_package reports a failed rm as an error" {
    echo "x" > "$PKG_DIR/.rc"
    ln -s "../source/mypkg/.rc" "$TARGET_DIR/.rc"
    rm() { return 1; }

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".rc"
    unset -f rm
    [ "$status" -eq 1 ]
    [[ "$output" == *"[ERR] Operation failed: Unlinking: '$TARGET_DIR/.rc'"* ]]
    [[ "$output" != *"- $TARGET_DIR/.rc"* ]]
}

@test "unstow_package reports a failed rmdir as an error" {
    mkdir -p "$PKG_DIR/app" "$TARGET_DIR/app"
    echo "x" > "$PKG_DIR/app/rc"
    ln -s "../../source/mypkg/app/rc" "$TARGET_DIR/app/rc"
    rmdir() { return 1; }

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" "app/rc"
    [ "$status" -eq 1 ]
    [[ "$output" == *"[ERR] Cannot remove empty directory: '$TARGET_DIR/app'"* ]]
}

@test "stow_package unfold does not evict when the fold point cannot be replaced" {
    mkdir -p "$PKG_DIR/app"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/app/config"
    echo "state" > "$PKG_DIR/app/state"
    ln -s "../source/mypkg/app" "$TARGET_DIR/app"
    rm() { return 1; }

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" "app/config"
    unset -f rm
    [ "$status" -eq 1 ]
    [[ "$output" == *"[ERR] Operation failed: Unfolding stale fold point:"* ]]
    [[ "$output" != *"+ "* ]]
    [ "$(cat "$PKG_DIR/app/state")" = "state" ]
}

@test "stow_package unfold continues with the next entry after a failed mv" {
    mkdir -p "$PKG_DIR/app"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/app/config"
    echo "a" > "$PKG_DIR/app/state-a"
    echo "b" > "$PKG_DIR/app/state-b"
    ln -s "../source/mypkg/app" "$TARGET_DIR/app"
    mv() { [[ "$*" != *state-a* ]] && command mv "$@"; }

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" "app/config"
    [ "$status" -eq 1 ]
    [[ "$output" == *"[ERR] Operation failed: Evicting: '$PKG_DIR/app/state-a'"* ]]
    [ "$(cat "$PKG_DIR/app/state-a")" = "a" ]
    [ "$(cat "$TARGET_DIR/app/state-b")" = "b" ]
}

# =============================================================================
# Guards and mismatched types
# =============================================================================

@test "__check_force accepts a path below a root target" {
    echo "x" > "$TARGET_DIR/rc"

    run stow_sh::__check_force "$TARGET_DIR/rc" "/"
    [ "$status" -eq 0 ]
    run stow_sh::__check_force "/no-such-file" "/"
    [ "$status" -eq 0 ]
}

@test "stow_package --force keeps a symlink that lies outside the target" {
    mkdir -p "$PKG_DIR/.config" "$TEST_DIR/elsewhere"
    echo "ours" > "$PKG_DIR/.config/rc"
    ln -s "$TEST_DIR/elsewhere" "$TARGET_DIR/.config"
    ln -s /nowhere "$TEST_DIR/elsewhere/rc"
    _stow_sh_force=true

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/rc"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Refusing to force-remove '$TARGET_DIR/.config/rc': resolves outside target"* ]]
    [ "$(readlink "$TEST_DIR/elsewhere/rc")" = "/nowhere" ]
}

@test "unstow_package stops the parent cleanup at a symlink" {
    mkdir -p "$PKG_DIR/.config/app" "$TEST_DIR/elsewhere"
    echo "x" > "$PKG_DIR/.config/app/rc"
    ln -s "$TEST_DIR/elsewhere" "$TARGET_DIR/.config"
    stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" ".config/app/rc"

    run stow_sh::unstow_package "$PKG_DIR" "$TARGET_DIR" ".config/app/rc"
    [ "$status" -eq 0 ]
    [[ "$output" != *"rmdir"* ]]
    [ -L "$TARGET_DIR/.config" ]
    [ -d "$TEST_DIR/elsewhere" ]
    [ ! -e "$TEST_DIR/elsewhere/app" ]
}

@test "stow_package does not evict when git cannot list the tracked files" {
    mkdir -p "$PKG_DIR/app"
    git -C "$PKG_DIR" init -q
    echo "cfg" > "$PKG_DIR/app/config"
    echo "tracked" > "$PKG_DIR/app/tracked"
    git -C "$PKG_DIR" add .
    ln -s "../source/mypkg/app" "$TARGET_DIR/app"
    echo "corrupt" > "$PKG_DIR/.git/index"

    run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" "app/config"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Cannot list the tracked files"* ]]
    [ -L "$TARGET_DIR/app" ]
    [ -f "$PKG_DIR/app/tracked" ]
}

# =============================================================================
# --defer and --override
# =============================================================================

# Make package "other" beside the package of the test. Both have bin/tool.
_two_packages() {
    _stow_sh_source="$TEST_DIR/source"
    OTHER_DIR="$_stow_sh_source/other"
    LINK="$TARGET_DIR/bin/tool"
    mkdir -p "$OTHER_DIR/bin" "$PKG_DIR/bin"
    echo "other" > "$OTHER_DIR/bin/tool"
    echo "mine" > "$PKG_DIR/bin/tool"
}

@test "__precedence: --defer decides before --override" {
    _two_packages
    _stow_sh_defer=('^(bin)')
    _stow_sh_override=('^(bin)')
    stow_sh::__precedence "$PKG_DIR/bin/tool" "$LINK" "$OTHER_DIR/bin/tool" "$PKG_DIR" "$TARGET_DIR"
    [ "$_stow_sh_precedence" = defer ]
    [ "$_stow_sh_owner_label" = other ]

    _stow_sh_defer=('^(tool)')
    stow_sh::__precedence "$PKG_DIR/bin/tool" "$LINK" "$OTHER_DIR/bin/tool" "$PKG_DIR" "$TARGET_DIR"
    [ "$_stow_sh_precedence" = override ]
}

@test "__precedence: a regex matches from the start of the link path only" {
    _two_packages
    _stow_sh_override=('^(tool)')
    run stow_sh::__precedence "$PKG_DIR/bin/tool" "$LINK" "$OTHER_DIR/bin/tool" "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 1 ]
    _stow_sh_override=('^(bi)')
    run stow_sh::__precedence "$PKG_DIR/bin/tool" "$LINK" "$OTHER_DIR/bin/tool" "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 0 ]
}

@test "__precedence: no decision without a regex, for two directories, or in one package" {
    _two_packages
    run stow_sh::__precedence "$PKG_DIR/bin/tool" "$LINK" "$OTHER_DIR/bin/tool" "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 1 ]

    _stow_sh_override=('^(.*)')
    run stow_sh::__precedence "$PKG_DIR/bin" "$TARGET_DIR/bin" "$OTHER_DIR/bin" "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 1 ]
    run stow_sh::__precedence "$PKG_DIR/bin/tool" "$LINK" "$PKG_DIR/bin/tool##os.linux" "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 1 ]
    run stow_sh::__precedence "$PKG_DIR/bin/tool" "$LINK" "" "$PKG_DIR" "$TARGET_DIR"
    [ "$status" -eq 1 ]
}

@test "__find_link_owner: a nested directory is a package only if the run names it" {
    _two_packages
    mkdir -p "$_stow_sh_source/tools/vim"
    echo "x" > "$_stow_sh_source/tools/vim/rc"
    run stow_sh::__find_link_owner "$_stow_sh_source/tools/vim/rc" "$TARGET_DIR/rc" "$TARGET_DIR"
    [ "$status" -eq 1 ]

    _stow_sh_run_packages=("$_stow_sh_source/tools/vim")
    stow_sh::__find_link_owner "$_stow_sh_source/tools/vim/rc" "$TARGET_DIR/rc" "$TARGET_DIR"
    [ "$_stow_sh_link_owner" = "$_stow_sh_source/tools/vim" ]
    [ "$_stow_sh_owner_label" = tools/vim ]
}

@test "__check_claims: the return code gives the decision between two packages" {
    _two_packages
    local -a args=("$PKG_DIR/bin/tool" "$LINK" "$TARGET_DIR" "$PKG_DIR" "$LINK")
    stow_sh::__claim "$OTHER_DIR/bin/tool" "$LINK" "$LINK" "$TARGET_DIR"

    run stow_sh::__check_claims "${args[@]}"
    [ "$status" -eq 1 ]
    [[ "$output" == *"map to '$LINK' (--defer or --override decides between packages)"* ]]

    _stow_sh_override=('^(bin)')
    run stow_sh::__check_claims "${args[@]}"
    [ "$status" -eq 3 ]
    _stow_sh_defer=('^(bin)')
    run stow_sh::__check_claims "${args[@]}"
    [ "$status" -eq 2 ]
    [ "$output" = "~ skip $LINK (deferred to package other)" ]
}

@test "__check_claims: a symlink to the claimed file has nothing to replace" {
    _two_packages
    _stow_sh_override=('^(.*)')
    ln -sf ../../other/bin/tool "$PKG_DIR/bin/tool"
    stow_sh::__claim "$OTHER_DIR/bin/tool" "$LINK" "$LINK" "$TARGET_DIR"
    run stow_sh::__check_claims "$PKG_DIR/bin/tool" "$LINK" "$TARGET_DIR" "$PKG_DIR" "$LINK"
    [ "$status" -eq 2 ]
}

@test "__check_claims: an eviction destination does not give way" {
    _two_packages
    _stow_sh_override=('^(.*)')
    stow_sh::__claim "$OTHER_DIR/bin/tool" "$LINK" "$LINK" "$TARGET_DIR"
    _stow_sh_claim_moves["$LINK"]=1

    run stow_sh::__check_claims "$PKG_DIR/bin/tool" "$LINK" "$TARGET_DIR" "$PKG_DIR" "$LINK"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: both"* ]]
    [[ "$output" != *"--override decides"* ]]
}

@test "__split_fold: --defer and --override do not apply to the links that it restores" {
    _two_packages
    _stow_sh_no_folding=true
    _stow_sh_override=('^(.*)')
    ln -s ../source/other/bin "$TARGET_DIR/bin"
    # Another path of the split has a claim of the package of the test.
    stow_sh::__claim "$PKG_DIR/bin/tool" "$LINK" "$LINK" "$TARGET_DIR"

    run stow_sh::__split_fold "$TARGET_DIR/bin" "$TARGET_DIR/bin/x" "$TARGET_DIR"
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: both"* ]]
}

# =============================================================================
# Portable tools
# =============================================================================

@test "__make_link creates a link and never follows what is at the path" {
    mkdir "$TARGET_DIR/dir"
    ln -s dir "$TARGET_DIR/to-dir"
    touch "$TARGET_DIR/file"

    stow_sh::__make_link "-x y" "$TARGET_DIR/new"
    [ "$(readlink "$TARGET_DIR/new")" = "-x y" ]

    local path
    for path in dir to-dir file new; do
        run stow_sh::__make_link content "$TARGET_DIR/$path"
        [ "$status" -ne 0 ]
    done
    [ -z "$(ls -A "$TARGET_DIR/dir")" ]
    [ "$(readlink "$TARGET_DIR/to-dir")" = dir ]
    [ "$(readlink "$TARGET_DIR/new")" = "-x y" ]
    [ ! -L "$TARGET_DIR/file" ]
}

@test "__move replaces a file and never moves into a directory" {
    mkdir "$TARGET_DIR/dir" "$TARGET_DIR/from"
    ln -s dir "$TARGET_DIR/to-dir"
    ln -s nowhere "$TARGET_DIR/dangling"
    echo "a" > "$TARGET_DIR/a"
    echo "b" > "$TARGET_DIR/b"

    local source dest
    for source in a from; do
        for dest in dir to-dir; do
            run stow_sh::__move "$TARGET_DIR/$source" "$TARGET_DIR/$dest"
            [ "$status" -eq 1 ]
            [[ "$output" == *"Refusing to move '$TARGET_DIR/$source' into the directory '$TARGET_DIR/$dest'"* ]]
            [ -e "$TARGET_DIR/$source" ]
        done
    done
    [ -z "$(ls -A "$TARGET_DIR/dir")" ]
    [ -L "$TARGET_DIR/to-dir" ]

    stow_sh::__move "$TARGET_DIR/a" "$TARGET_DIR/b"
    [ "$(cat "$TARGET_DIR/b")" = "a" ]
    stow_sh::__move "$TARGET_DIR/b" "$TARGET_DIR/dangling"
    [ "$(cat "$TARGET_DIR/dangling")" = "a" ]
    [ ! -L "$TARGET_DIR/dangling" ]
    stow_sh::__move "$TARGET_DIR/from" "$TARGET_DIR/moved"
    [ -d "$TARGET_DIR/moved" ]
}

@test "--adopt refuses a package symlink to a directory in the pre-flight" {
    mkdir -p "$PKG_DIR/app/real" "$TARGET_DIR/app"
    echo "x" > "$PKG_DIR/app/real/x"
    ln -s real "$PKG_DIR/app/link"
    echo "user" > "$TARGET_DIR/app/link"
    _stow_sh_adopt=true
    local _stow_sh_dry_run
    for _stow_sh_dry_run in true false; do
        run stow_sh::stow_package "$PKG_DIR" "$TARGET_DIR" "app"
        [ "$status" -eq 1 ]
        [[ "$output" == *"cannot adopt '$TARGET_DIR/app/link'"* ]]
        [ "$(cat "$TARGET_DIR/app/link")" = "user" ]
        [ "$(ls -A "$PKG_DIR/app/real")" = "x" ]
    done
}

@test "an eviction refuses a directory that appears at the destination" {
    local source="$PKG_DIR/app" dest="$TARGET_DIR/app"
    mkdir -p "$source/state" "$dest/real"
    echo "s" > "$source/state/s"
    echo "f" > "$source/file"
    ln -s real "$dest/file"
    mkdir "$dest/state"

    run stow_sh::__unfold_stale_walk "$source" "$dest" "" "$TARGET_DIR" "$dest"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Refusing to evict '$source/state': '$dest/state' already exists"* ]]
    [[ "$output" == *"Refusing to evict '$source/file': '$dest/file' already exists"* ]]
    [ -f "$source/state/s" ]
    [ -f "$source/file" ]
    [ -z "$(ls -A "$dest/state" "$dest/real" | grep -v ':$')" ]
}

# Put a readlink without -z before the real one on PATH. Each call adds a line to
# $TEST_DIR/calls.
#
# Usage: _fake_readlink many|bsd|one
#   many — takes several files and ends each record with a newline
#   bsd — the same, but adds no newline to a content that ends with one
#   one — takes one file only, as in BusyBox
_fake_readlink() {
    local real
    real="$(PATH="$REAL_PATH" command -v readlink)"
    cat > "$TEST_DIR/bin/readlink" << EOF
#!/bin/sh
echo call >> "$TEST_DIR/calls"
newline=yes
case "\$1" in
    -z) exit 1 ;;
    -n) newline=no && shift ;;
esac
[ "\$1" != -- ] || shift
[ $1 != one ] || [ \$# -eq 1 ] || exit 1
for path; do
    "$real" -n -- "\$path" || exit 1
    [ \$newline = yes ] || continue
    [ $1 = bsd ] && [ -z "\$("$real" -n -- "\$path" | tail -c 1)" ] || echo
done
EOF
    chmod +x "$TEST_DIR/bin/readlink"
}

@test "the link cache is right with each kind of readlink" {
    local kind name REAL_PATH="$PATH"
    local -a names=(a "b c" -d $'e\n')
    mkdir "$TEST_DIR/bin"
    for name in "${names[@]}"; do ln -s "to/$name" "$TARGET_DIR/$name"; done

    # Some builds of BusyBox run their own readlink from xargs, whatever PATH holds.
    _fake_readlink one
    printf 'x\0' | PATH="$TEST_DIR/bin:$PATH" xargs -0 readlink -z > /dev/null 2>&1 || true
    [ -s "$TEST_DIR/calls" ] || skip "needs an xargs that finds readlink on PATH"
    rm "$TEST_DIR/calls"

    for kind in native many bsd one portable; do
        rm -f "$TEST_DIR/bin/readlink"
        unset STOW_SH_PORTABLE
        case "$kind" in
            many | bsd | one) _fake_readlink "$kind" ;;
            portable) export STOW_SH_PORTABLE=1 ;;
        esac

        # With several files for each process, only the content with a newline
        # needs a process of its own.
        _stow_sh_readlink_cache=()
        PATH="$TEST_DIR/bin:$REAL_PATH"
        stow_sh::__prime_readlink_cache "$TARGET_DIR" "${names[@]:0:3}"
        [[ "$kind" != many && "$kind" != bsd ]] || [ "${#_stow_sh_readlink_cache[@]}" -eq 3 ]
        stow_sh::__prime_readlink_cache "$TARGET_DIR" "${names[@]}"
        for name in "${names[@]}"; do
            stow_sh::__readlink_cached "$TARGET_DIR/$name"
            [ "$_stow_sh_readlink" = "to/$name" ]
        done
        PATH="$REAL_PATH"
    done
    # many: two attempts and the comparison for three links, two attempts for the
    # last one, and one alone. bsd: also the comparison for the last one.
    # one: two attempts each time, and four links alone.
    [ "$(grep -c call "$TEST_DIR/calls")" -eq 21 ]
}
