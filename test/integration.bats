#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen
#
# Integration tests for stow.sh — end-to-end tests via bin/stow.sh entrypoint.
# Each test creates a fresh tmpdir with source/target dirs and runs the full
# pipeline: parse → scan → filter → fold → stow/unstow.

load helpers

STOW_SH="$BATS_TEST_DIRNAME/../bin/stow.sh"

setup() {
    TEST_DIR="$(make_temp_dir)"
    SOURCE_DIR="$TEST_DIR/dotfiles"
    TARGET_DIR="$TEST_DIR/home"
    mkdir -p "$SOURCE_DIR" "$TARGET_DIR"
}

teardown() {
    # Leave the test tree before it goes away, so no later command
    # starts from a directory that does not exist.
    cd "$BATS_TEST_DIRNAME"
    rm -rf "$TEST_DIR"
}

# ============================================================
# Basic stow operations
# ============================================================

@test "integration: stow from a symlinked cwd creates resolving links" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg" "$TEST_DIR/a/b/c"
    echo "content" > "$pkg/.bashrc"
    # The symlink sits at another depth than the directory it points to.
    ln -s "$TEST_DIR" "$TEST_DIR/a/b/c/alias"

    cd "$TEST_DIR/a/b/c/alias/dotfiles"
    run "$STOW_SH" -G --no-xdg -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TEST_DIR/.bashrc" ]
    [ "$(cat "$TEST_DIR/.bashrc")" = "content" ]
}

@test "integration: stow flat files" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"
    echo "content" > "$pkg/.profile"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ -L "$TARGET_DIR/.profile" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$pkg/.bashrc")" ]
}

@test "integration: stow nested files creates parent dirs" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim/lua"
    echo "init" > "$pkg/.config/nvim/init.lua"
    echo "plugins" > "$pkg/.config/nvim/lua/plugins.lua"

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config/nvim/init.lua" ]
    [ -L "$TARGET_DIR/.config/nvim/lua/plugins.lua" ]
    # Parent dirs should be real directories, not symlinks
    [ -d "$TARGET_DIR/.config" ] && [ ! -L "$TARGET_DIR/.config" ]
    [ -d "$TARGET_DIR/.config/nvim" ] && [ ! -L "$TARGET_DIR/.config/nvim" ]
}

@test "integration: stow with directory folding" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim/lua"
    echo "init" > "$pkg/.config/nvim/init.lua"
    echo "plugins" > "$pkg/.config/nvim/lua/plugins.lua"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # With folding, .config should be a single symlink (no barriers, no annotations)
    [ -L "$TARGET_DIR/.config" ]
    [ "$(readlink -f "$TARGET_DIR/.config")" = "$(readlink -f "$pkg/.config")" ]
}

@test "integration: stow with --no-folding creates individual links" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim"
    echo "init" > "$pkg/.config/nvim/init.lua"

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # .config should be a real directory, not a symlink
    [ -d "$TARGET_DIR/.config" ] && [ ! -L "$TARGET_DIR/.config" ]
    [ -L "$TARGET_DIR/.config/nvim/init.lua" ]
}

# ============================================================
# XDG fold barriers
# ============================================================

@test "integration: XDG barrier prevents folding at .config" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim/lua"
    echo "init" > "$pkg/.config/nvim/init.lua"
    echo "plugins" > "$pkg/.config/nvim/lua/plugins.lua"

    # Set XDG_CONFIG_HOME to TARGET_DIR/.config so .config becomes a barrier
    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # .config must be a real directory (barrier), not a symlink
    [ -d "$TARGET_DIR/.config" ] && [ ! -L "$TARGET_DIR/.config" ]
    # But .config/nvim can be folded (child of barrier)
    [ -L "$TARGET_DIR/.config/nvim" ]
    [ "$(readlink -f "$TARGET_DIR/.config/nvim")" = "$(readlink -f "$pkg/.config/nvim")" ]
}

@test "integration: --no-xdg ignores XDG barriers" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim"
    echo "init" > "$pkg/.config/nvim/init.lua"

    # Even with XDG_CONFIG_HOME set, --no-xdg disables barriers
    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # .config should be folded into a symlink since barriers are disabled
    [ -L "$TARGET_DIR/.config" ]
}

@test "integration: XDG barrier with .local/share subtree" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.local/share/nvim/site"
    echo "data" > "$pkg/.local/share/nvim/site/plugin.vim"
    mkdir -p "$pkg/.local/bin"
    echo "#!/bin/sh" > "$pkg/.local/bin/mytool"

    XDG_DATA_HOME="$TARGET_DIR/.local/share" \
    XDG_BIN_HOME="$TARGET_DIR/.local/bin" \
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # .local must be a real dir (ancestor of barriers)
    [ -d "$TARGET_DIR/.local" ] && [ ! -L "$TARGET_DIR/.local" ]
    # .local/share must be a real dir (barrier itself)
    [ -d "$TARGET_DIR/.local/share" ] && [ ! -L "$TARGET_DIR/.local/share" ]
    # .local/share/nvim can be folded (child of barrier)
    [ -L "$TARGET_DIR/.local/share/nvim" ]
    # .local/bin is a barrier, so it must be a real dir; its contents are individual
    [ -d "$TARGET_DIR/.local/bin" ] && [ ! -L "$TARGET_DIR/.local/bin" ]
    [ -L "$TARGET_DIR/.local/bin/mytool" ]
}

# ============================================================
# Conditional dotfiles (## annotations)
# ============================================================

@test "integration: annotation strips ## from link name" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc##shell.bash"

    # Use a shell that is bash so the condition passes
    SHELL="/bin/bash" \
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # Link should use sanitized name (no ##)
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$pkg/.bashrc##shell.bash")" ]
    # The raw annotated name should NOT exist
    [ ! -e "$TARGET_DIR/.bashrc##shell.bash" ]
}

@test "integration: annotation skips file when condition fails" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.zshrc##shell.zsh"
    echo "always" > "$pkg/.profile"

    # Use bash as shell, so shell.zsh condition fails
    SHELL="/bin/bash" \
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # .profile should be stowed (no condition)
    [ -L "$TARGET_DIR/.profile" ]
    # .zshrc should NOT be stowed (condition failed)
    [ ! -e "$TARGET_DIR/.zshrc" ]
    [ ! -e "$TARGET_DIR/.zshrc##shell.zsh" ]
}

@test "integration: negated annotation deploys when condition is false" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.config##!docker"

    # We're (almost certainly) not in Docker
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config" ]
}

@test "integration: annotation blocks directory folding" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/mise/conf.d"
    echo "core" > "$pkg/.config/mise/conf.d/00-core.toml"
    echo "desktop" > "$pkg/.config/mise/conf.d/20-desktop.toml##!docker"
    echo "main" > "$pkg/.config/mise/config.toml"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # .config/mise cannot be folded because it has an annotated descendant
    [ -d "$TARGET_DIR/.config" ] && [ ! -L "$TARGET_DIR/.config" ]
    [ -d "$TARGET_DIR/.config/mise" ] && [ ! -L "$TARGET_DIR/.config/mise" ]
    # Individual files should be symlinked
    [ -L "$TARGET_DIR/.config/mise/config.toml" ]
    [ -L "$TARGET_DIR/.config/mise/conf.d/00-core.toml" ]
    # The annotated file should be deployed with sanitized name (assuming !docker passes)
    [ -L "$TARGET_DIR/.config/mise/conf.d/20-desktop.toml" ]
}

@test "integration: exe condition with existing command" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    # 'ls' exists on all systems
    echo "content" > "$pkg/.tool##exe.ls"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.tool" ]
}

@test "integration: exe condition with missing command" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.tool##exe.totally_nonexistent_command_xyz123"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.tool" ]
}

# ============================================================
# Unstow operations (-D)
# ============================================================

@test "integration: unstow removes symlinks" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"
    echo "content" > "$pkg/.profile"

    # First stow
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/.bashrc" ]
    [ -L "$TARGET_DIR/.profile" ]

    # Then unstow
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.bashrc" ]
    [ ! -e "$TARGET_DIR/.profile" ]
}

@test "integration: unstow removes directory symlinks (fold points)" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim"
    echo "init" > "$pkg/.config/nvim/init.lua"

    # Stow with folding
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/.config" ]

    # Unstow
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.config" ]
}

@test "integration: unstow cleans up empty parent directories" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/app"
    echo "config" > "$pkg/.config/app/settings.toml"

    # Stow without folding so we get individual links and real dirs
    "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/.config/app/settings.toml" ]

    # Unstow
    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.config/app/settings.toml" ]
    # Empty parent dirs should be cleaned up
    [ ! -d "$TARGET_DIR/.config/app" ]
    [ ! -d "$TARGET_DIR/.config" ]
}

# ============================================================
# Restow operations (-R)
# ============================================================

@test "integration: restow refreshes symlinks" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "v1" > "$pkg/.bashrc"

    # Initial stow
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/.bashrc" ]

    # Modify the package and restow
    echo "v2" > "$pkg/.profile"
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    [ "$status" -eq 0 ]
    # Both files should be stowed
    [ -L "$TARGET_DIR/.bashrc" ]
    [ -L "$TARGET_DIR/.profile" ]
}

# ============================================================
# Dry-run mode (-n)
# ============================================================

@test "integration: dry-run does not create symlinks" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"

    run "$STOW_SH" -G --no-xdg -n -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.bashrc" ]
    # Output should contain WOULD messages
    [[ "$output" == *"WOULD"* ]]
}

@test "integration: dry-run unstow does not remove symlinks" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"

    # First actually stow
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/.bashrc" ]

    # Dry-run unstow
    run "$STOW_SH" -G --no-xdg -n -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    # Symlink should still exist
    [ -L "$TARGET_DIR/.bashrc" ]
    [[ "$output" == *"WOULD"* ]]
}

# ============================================================
# Force mode (-f)
# ============================================================

@test "integration: force overwrites conflicting file" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "from-pkg" > "$pkg/.bashrc"

    # Create a conflicting file in target
    echo "existing" > "$TARGET_DIR/.bashrc"

    run "$STOW_SH" -G --no-xdg -f -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$pkg/.bashrc")" ]
}

@test "integration: force overwrites conflicting symlink" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "from-pkg" > "$pkg/.bashrc"

    # Create a conflicting symlink in target
    ln -s /dev/null "$TARGET_DIR/.bashrc"

    run "$STOW_SH" -G --no-xdg -f -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$pkg/.bashrc")" ]
}

@test "integration: without force, conflict causes error" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "from-pkg" > "$pkg/.bashrc"

    # Create a conflicting file
    echo "existing" > "$TARGET_DIR/.bashrc"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    # The conflicting file should still be the original
    [ ! -L "$TARGET_DIR/.bashrc" ]
    [ "$(cat "$TARGET_DIR/.bashrc")" = "existing" ]
}

@test "integration: force refuses to delete a real directory" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "from-pkg" > "$pkg/foo"

    # Target has a real, populated directory where a file wants to go.
    mkdir -p "$TARGET_DIR/foo"
    echo "precious" > "$TARGET_DIR/foo/keep.txt"

    run "$STOW_SH" -G --no-xdg -f -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    # The real directory and its contents must be untouched.
    [ -d "$TARGET_DIR/foo" ] && [ ! -L "$TARGET_DIR/foo" ]
    [ "$(cat "$TARGET_DIR/foo/keep.txt")" = "precious" ]
}

# ============================================================
# Atomicity — conflict pre-flight (all-or-nothing)
# ============================================================

@test "integration: conflict aborts with zero changes (no partial apply)" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "A" > "$pkg/aaa"   # would-be-clean link
    echo "Z" > "$pkg/zzz"   # conflicts with a real file below

    echo "existing" > "$TARGET_DIR/zzz"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    # The non-conflicting link must NOT have been created — the whole run
    # aborts before touching the filesystem.
    [ ! -e "$TARGET_DIR/aaa" ]
    # The conflicting file is left exactly as it was.
    [ ! -L "$TARGET_DIR/zzz" ]
    [ "$(cat "$TARGET_DIR/zzz")" = "existing" ]
}

@test "integration: a conflict in one package blocks all packages" {
    mkdir -p "$SOURCE_DIR/clean" "$SOURCE_DIR/dirty"
    echo "ok" > "$SOURCE_DIR/clean/good"
    echo "x" > "$SOURCE_DIR/dirty/bad"

    # Only the second package conflicts.
    echo "existing" > "$TARGET_DIR/bad"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S clean dirty
    [ "$status" -eq 1 ]
    # The clean package must not be applied either — abort is global.
    [ ! -e "$TARGET_DIR/good" ]
    [ "$(cat "$TARGET_DIR/bad")" = "existing" ]
}

@test "integration: force directory-refusal is atomic (no partial apply)" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "A" > "$pkg/aaa"
    echo "from-pkg" > "$pkg/foo"

    mkdir -p "$TARGET_DIR/foo"
    echo "precious" > "$TARGET_DIR/foo/keep.txt"

    run "$STOW_SH" -G --no-xdg -f -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    # Pre-flight catches the directory refusal, so the clean link is not made.
    [ ! -e "$TARGET_DIR/aaa" ]
    [ -d "$TARGET_DIR/foo" ] && [ ! -L "$TARGET_DIR/foo" ]
    [ "$(cat "$TARGET_DIR/foo/keep.txt")" = "precious" ]
}

# ============================================================
# Adopt mode (--adopt)
# ============================================================

@test "integration: adopt moves existing file into package" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "placeholder" > "$pkg/.bashrc"

    # Create a file in target that should be adopted
    echo "custom-content" > "$TARGET_DIR/.bashrc"

    run "$STOW_SH" -G --no-xdg --adopt -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # Target should now be a symlink
    [ -L "$TARGET_DIR/.bashrc" ]
    # The package file should have the target's content (adopted)
    [ "$(cat "$pkg/.bashrc")" = "custom-content" ]
}

@test "integration: adopt with same package listed twice stays consistent" {
    # Exercises the resolve-cache invalidation in __apply_operations:
    # adoption mutates the package, so a second operation on the same
    # package must re-resolve it fresh. Outcome-wise stale and fresh
    # currently coincide (conflicting unstows abort in pre-flight before
    # any adoption), so this pins that the invalidation path executes
    # and the run stays idempotent and consistent.
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "placeholder" > "$pkg/.bashrc"
    echo "custom-content" > "$TARGET_DIR/.bashrc"

    run "$STOW_SH" -G --no-xdg --adopt -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(cat "$pkg/.bashrc")" = "custom-content" ]
    [ "$(cat "$TARGET_DIR/.bashrc")" = "custom-content" ]
}

# ============================================================
# Multiple packages
# ============================================================

@test "integration: stow multiple packages" {
    mkdir -p "$SOURCE_DIR/bash"
    echo "bashrc" > "$SOURCE_DIR/bash/.bashrc"
    mkdir -p "$SOURCE_DIR/vim"
    echo "vimrc" > "$SOURCE_DIR/vim/.vimrc"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S bash vim
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ -L "$TARGET_DIR/.vimrc" ]
}

@test "integration: unstow one of multiple stowed packages" {
    mkdir -p "$SOURCE_DIR/bash"
    echo "bashrc" > "$SOURCE_DIR/bash/.bashrc"
    mkdir -p "$SOURCE_DIR/vim"
    echo "vimrc" > "$SOURCE_DIR/vim/.vimrc"

    # Stow both
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S bash vim

    # Unstow only vim
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D vim
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ ! -e "$TARGET_DIR/.vimrc" ]
}

# ============================================================
# Ignore patterns
# ============================================================

@test "integration: regex ignore excludes matching files" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "keep" > "$pkg/.bashrc"
    echo "skip" > "$pkg/README.md"
    echo "skip" > "$pkg/LICENSE"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" \
        -i 'README\.md' -i 'LICENSE' -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ ! -e "$TARGET_DIR/README.md" ]
    [ ! -e "$TARGET_DIR/LICENSE" ]
}

@test "integration: glob ignore excludes matching files" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "keep" > "$pkg/.bashrc"
    echo "skip" > "$pkg/notes.txt"
    echo "skip" > "$pkg/todo.txt"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" \
        -I '*.txt' -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ ! -e "$TARGET_DIR/notes.txt" ]
    [ ! -e "$TARGET_DIR/todo.txt" ]
}

# ============================================================
# Git-aware filtering
# ============================================================
#
# Git operations in filter.sh are relative to the working directory, so these
# tests cd into the package (the self-stow layout real dotfiles repos use).

@test "integration: git mode does not stow the package-root .gitignore" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/tmpl"
    git -C "$pkg" init -q
    printf 'junk.txt\n' > "$pkg/.gitignore"
    echo "rc" > "$pkg/.bashrc"
    echo "junk" > "$pkg/junk.txt"
    # A nested .gitignore is payload — here a project template that ships one
    printf 'build/\n' > "$pkg/.config/tmpl/.gitignore"
    echo "print()" > "$pkg/.config/tmpl/main.py"

    cd "$pkg"
    run "$STOW_SH" -g --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    # Root .gitignore is the repo's own bookkeeping — never deployed
    [ ! -e "$TARGET_DIR/.gitignore" ]
    # Files it ignores are excluded as usual
    [ ! -e "$TARGET_DIR/junk.txt" ]
    # ...but a nested .gitignore is content, and still deploys
    [ -L "$TARGET_DIR/.config/tmpl/.gitignore" ]
    [ -L "$TARGET_DIR/.config/tmpl/main.py" ]
    # .git/ never leaks either
    [ ! -e "$TARGET_DIR/.git" ]
}

@test "integration: nested .gitignore that excludes a sibling blocks folding" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/app"
    git -C "$pkg" init -q
    : > "$pkg/.gitignore"
    # The nested rules file ships as payload AND excludes a sibling, so the
    # directory must not fold — a fold point would expose secret.env at the
    # target through the directory symlink.
    printf 'secret.env\n' > "$pkg/.config/app/.gitignore"
    echo "cfg" > "$pkg/.config/app/config.toml"
    echo "s3cr3t" > "$pkg/.config/app/secret.env"

    cd "$pkg"
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # Real directories, not fold points
    [ -d "$TARGET_DIR/.config/app" ] && [ ! -L "$TARGET_DIR/.config/app" ]
    [ ! -L "$TARGET_DIR/.config" ]
    [ -L "$TARGET_DIR/.config/app/config.toml" ]
    [ -L "$TARGET_DIR/.config/app/.gitignore" ]
    # The ignored file must not be reachable at the target
    [ ! -e "$TARGET_DIR/.config/app/secret.env" ]
}

@test "integration: nested .gitignore excluding nothing still folds" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/app"
    git -C "$pkg" init -q
    : > "$pkg/.gitignore"
    # Rules that match nothing present: every candidate survives, so the
    # subtree is still foldable and the nested .gitignore rides along inside.
    printf 'build/\n' > "$pkg/.config/app/.gitignore"
    echo "cfg" > "$pkg/.config/app/config.toml"

    cd "$pkg"
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # Folds at the shallowest clean directory
    [ -L "$TARGET_DIR/.config" ]
    [ -f "$TARGET_DIR/.config/app/.gitignore" ]
    [ -f "$TARGET_DIR/.config/app/config.toml" ]
}

@test "integration: a package with no surviving candidate succeeds" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/app"
    git -C "$pkg" init -q
    # The filter removes every file in the package
    printf '.config/\n' > "$pkg/.gitignore"
    echo "cfg" > "$pkg/.config/app/config.toml"

    cd "$pkg"
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" != *"Aborting"* ]]
    [ ! -e "$TARGET_DIR/.config" ]
}

@test "integration: an empty package does not block another package" {
    local empty="$SOURCE_DIR/empty" full="$SOURCE_DIR/full"
    mkdir -p "$empty/.config/app" "$full"
    git -C "$empty" init -q
    printf '.config/\n' > "$empty/.gitignore"
    echo "cfg" > "$empty/.config/app/config.toml"
    echo "rc" > "$full/.bashrc"

    cd "$empty"
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S empty full
    [ "$status" -eq 0 ]
    # The all-or-nothing pre-flight must not fail the whole run
    [ -L "$TARGET_DIR/.bashrc" ]
}

# ============================================================
# Stale fold points
# ============================================================
#
# A fold point that a clean directory earned must not stay after a filtered
# file appears in that directory. Such a fold point serves the file from
# inside the repository, where `git clean` removes it.

@test "integration: re-stow unfolds a fold made unsafe by a new ignored file" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/app"
    git -C "$pkg" init -q
    printf '.config/app/local.conf\n' > "$pkg/.gitignore"
    echo "cfg" > "$pkg/.config/app/config.toml"

    cd "$pkg"
    # The first run finds no ignored file, so the tree folds
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config" ]

    # The application writes its ignored file through the fold point. The
    # file lands in the package. The unfold exists to correct this.
    echo "local" > "$TARGET_DIR/.config/app/local.conf"
    [ -f "$pkg/.config/app/local.conf" ]

    # The second run finds a fold point that is no longer safe
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]

    # Real directories lead to the file, and the tracked file gets a link
    [ -d "$TARGET_DIR/.config" ] && [ ! -L "$TARGET_DIR/.config" ]
    [ -d "$TARGET_DIR/.config/app" ] && [ ! -L "$TARGET_DIR/.config/app" ]
    [ -L "$TARGET_DIR/.config/app/config.toml" ]

    # The ignored file is a plain local file at the target, out of the repo
    [ -f "$TARGET_DIR/.config/app/local.conf" ]
    [ ! -L "$TARGET_DIR/.config/app/local.conf" ]
    [ "$(cat "$TARGET_DIR/.config/app/local.conf")" = "local" ]
    [ ! -e "$pkg/.config/app/local.conf" ]

    # git clean does not reach the file now
    run git -C "$pkg" clean -xdn
    [ "$status" -eq 0 ]
    [[ "$output" != *"local.conf"* ]]
}

@test "integration: dry-run reports a stale fold instead of printing nothing" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/app"
    git -C "$pkg" init -q
    printf '.config/app/local.conf\n' > "$pkg/.gitignore"
    echo "cfg" > "$pkg/.config/app/config.toml"

    cd "$pkg"
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    echo "local" > "$TARGET_DIR/.config/app/local.conf"

    run "$STOW_SH" -g --no-xdg -n -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD unfold"* ]]
    [[ "$output" == *"WOULD evict"* ]]

    # The dry run changes nothing
    [ -L "$TARGET_DIR/.config" ]
    [ -f "$pkg/.config/app/local.conf" ]
}

@test "integration: stale unfold is idempotent on a third run" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/app"
    git -C "$pkg" init -q
    printf '.config/app/local.conf\n' > "$pkg/.gitignore"
    echo "cfg" > "$pkg/.config/app/config.toml"

    cd "$pkg"
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    echo "local" > "$TARGET_DIR/.config/app/local.conf"
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]

    # The third run has no work left. It must not disturb the local file.
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" != *"unfold"* ]]
    [[ "$output" != *"evict"* ]]
    [ "$(cat "$TARGET_DIR/.config/app/local.conf")" = "local" ]
    [ -L "$TARGET_DIR/.config/app/config.toml" ]
}

@test "integration: a fold whose whole directory becomes ignored is unfolded" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/dot-app"
    git -C "$pkg" init -q
    : > "$pkg/.gitignore"
    printf 'a\n' > "$pkg/dot-app/a.conf"
    git -C "$pkg" add .gitignore
    git -C "$pkg" -c user.email=t@t -c user.name=t commit -qm init

    cd "$pkg"
    # Nothing is ignored yet, so the directory folds
    run "$STOW_SH" -g --no-xdg --dotfiles -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.app" ]

    # Ignore the whole directory, as #5 describes
    printf 'dot-app/\n' > "$pkg/.gitignore"

    # The run resolves no target below the fold point, and the sweep still
    # finds it: unfold, and move the untracked file to the target
    run "$STOW_SH" -g --no-xdg --dotfiles -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"unfold"* ]]

    [ -d "$TARGET_DIR/.app" ] && [ ! -L "$TARGET_DIR/.app" ]
    [ -f "$TARGET_DIR/.app/a.conf" ] && [ ! -L "$TARGET_DIR/.app/a.conf" ]
    [ "$(cat "$TARGET_DIR/.app/a.conf")" = "a" ]
    [ ! -e "$pkg/dot-app/a.conf" ]

    # git clean no longer reaches the file
    run git -C "$pkg" clean -xdn
    [ "$status" -eq 0 ]
    [[ "$output" != *"a.conf"* ]]

    # A third run has nothing left to do
    run "$STOW_SH" -g --no-xdg --dotfiles -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" != *"unfold"* ]]
    [ "$(cat "$TARGET_DIR/.app/a.conf")" = "a" ]
}

@test "integration: dry-run reports a fully ignored stale fold" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/dot-app"
    git -C "$pkg" init -q
    : > "$pkg/.gitignore"
    printf 'a\n' > "$pkg/dot-app/a.conf"
    git -C "$pkg" add .gitignore
    git -C "$pkg" -c user.email=t@t -c user.name=t commit -qm init

    cd "$pkg"
    run "$STOW_SH" -g --no-xdg --dotfiles -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    printf 'dot-app/\n' > "$pkg/.gitignore"

    run "$STOW_SH" -g --no-xdg --dotfiles -n -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD unfold"* ]]
    [[ "$output" == *"WOULD evict"* ]]
    [ -L "$TARGET_DIR/.app" ]
    [ -f "$pkg/dot-app/a.conf" ]
}

@test "integration: a stowignored tracked directory aborts atomically" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim"
    git -C "$pkg" init -q
    : > "$pkg/.gitignore"
    echo "init" > "$pkg/.config/nvim/init.lua"
    echo "rc" > "$pkg/.bashrc"
    git -C "$pkg" add -A
    git -C "$pkg" -c user.email=t@t -c user.name=t commit -qm init

    cd "$pkg"
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config" ]

    # Stop managing the directory. Its files are tracked, so eviction
    # refuses, and the pre-flight aborts with zero changes.
    printf '.config\n' > "$pkg/.stowignore"

    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"Refusing to evict"* ]]
    [ -L "$TARGET_DIR/.config" ]
    [ -f "$pkg/.config/nvim/init.lua" ]
}

@test "integration: a transient filter flag cannot evict tracked files" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/app"
    git -C "$pkg" init -q
    : > "$pkg/.gitignore"
    echo "cfg" > "$pkg/.config/app/config.toml"
    echo "doc" > "$pkg/.config/app/notes.md"
    git -C "$pkg" add -A
    git -C "$pkg" -c user.email=t@t -c user.name=t commit -qm init

    cd "$pkg"
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config" ]

    # A one-off glob filter drops a tracked file from the plan. The fold
    # looks stale, but the move would pull repository content out of the
    # repository. The pre-flight aborts with zero changes.
    run "$STOW_SH" -g --no-xdg -I '*.md' -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"Refusing to evict"* ]]

    # Atomic: the fold point and the tracked file are untouched
    [ -L "$TARGET_DIR/.config" ]
    [ -f "$pkg/.config/app/notes.md" ]
}

@test "integration: --no-evict keeps a stale fold and warns" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/app"
    git -C "$pkg" init -q
    printf '.config/app/local.conf\n' > "$pkg/.gitignore"
    echo "cfg" > "$pkg/.config/app/config.toml"

    cd "$pkg"
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    echo "local" > "$TARGET_DIR/.config/app/local.conf"

    run "$STOW_SH" -g --no-xdg --no-evict -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"Stale fold point kept"* ]]

    # The fold point stays, and the file stays in the package
    [ -L "$TARGET_DIR/.config" ]
    [ -f "$pkg/.config/app/local.conf" ]
}

@test "integration: a fold that is still safe is left alone" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/app"
    git -C "$pkg" init -q
    : > "$pkg/.gitignore"
    echo "cfg" > "$pkg/.config/app/config.toml"

    cd "$pkg"
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config" ]

    # A second run must keep a fold point that is still the correct result
    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" != *"unfold"* ]]
    [ -L "$TARGET_DIR/.config" ]
}

# ============================================================
# Error cases
# ============================================================

@test "integration: missing package directory causes error" {
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S nonexistent
    [ "$status" -ne 0 ]
}

@test "integration: empty source dir uses self-stow mode (no-op)" {
    # Create an empty source dir with no subdirectories and no files
    local empty_src="$TEST_DIR/empty_src"
    mkdir -p "$empty_src"

    # Should succeed (self-stow mode activates) but produce no symlinks
    run "$STOW_SH" -G --no-xdg -d "$empty_src" -t "$TARGET_DIR"
    [ "$status" -eq 0 ]
}

# ============================================================
# Idempotency
# ============================================================

@test "integration: stowing twice is idempotent" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"

    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
}

@test "integration: unstowing twice is idempotent" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"

    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.bashrc" ]
}

# ============================================================
# Self-stow mode (source dir is the package)
# ============================================================

@test "integration: self-stow mode stows source dir directly into target" {
    # Simulate ~/.dotfiles structure: source dir IS the package
    local dotfiles="$TEST_DIR/dotfiles"
    mkdir -p "$dotfiles/.config/nvim"
    echo "bashrc" > "$dotfiles/.bashrc"
    echo "init" > "$dotfiles/.config/nvim/init.lua"

    # No -S flag, no subdirectory packages — triggers self-stow
    run "$STOW_SH" -G --no-xdg -d "$dotfiles" -t "$TARGET_DIR"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    # With folding on and no barriers, .config should be folded
    [ -L "$TARGET_DIR/.config" ]
}

@test "integration: self-stow with ignore patterns" {
    local dotfiles="$TEST_DIR/dotfiles"
    mkdir -p "$dotfiles"
    echo "bashrc" > "$dotfiles/.bashrc"
    echo "readme" > "$dotfiles/README.md"
    echo "bootstrap" > "$dotfiles/bootstrap"

    run "$STOW_SH" -G --no-xdg -d "$dotfiles" -t "$TARGET_DIR" \
        -i 'README\.md' -i 'bootstrap'
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ ! -e "$TARGET_DIR/README.md" ]
    [ ! -e "$TARGET_DIR/bootstrap" ]
}

@test "integration: self-stow with annotations and XDG barriers" {
    local dotfiles="$TEST_DIR/dotfiles"
    mkdir -p "$dotfiles/.config/nvim"
    mkdir -p "$dotfiles/.config/mise/conf.d"
    echo "init" > "$dotfiles/.config/nvim/init.lua"
    echo "core" > "$dotfiles/.config/mise/conf.d/00-core.toml"
    echo "desktop" > "$dotfiles/.config/mise/conf.d/20-desktop.toml##!docker"
    echo "bashrc" > "$dotfiles/.bashrc"

    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" -G -d "$dotfiles" -t "$TARGET_DIR"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ -d "$TARGET_DIR/.config" ] && [ ! -L "$TARGET_DIR/.config" ]
    [ -L "$TARGET_DIR/.config/nvim" ]
    [ -d "$TARGET_DIR/.config/mise" ] && [ ! -L "$TARGET_DIR/.config/mise" ]
    [ -L "$TARGET_DIR/.config/mise/conf.d/00-core.toml" ]
    [ -L "$TARGET_DIR/.config/mise/conf.d/20-desktop.toml" ]
}

# ============================================================
# Directory-level condition propagation
# ============================================================

@test "integration: ##no on directory skips all files inside" {
    local dotfiles="$TEST_DIR/dotfiles"
    mkdir -p "$dotfiles/.local/lib/stow.sh##no/src"
    mkdir -p "$dotfiles/.config/nvim"
    echo "main" > "$dotfiles/.local/lib/stow.sh##no/src/main.sh"
    echo "readme" > "$dotfiles/.local/lib/stow.sh##no/README.md"
    echo "init" > "$dotfiles/.config/nvim/init.lua"
    echo "bashrc" > "$dotfiles/.bashrc"

    run "$STOW_SH" -G --no-xdg -d "$dotfiles" -t "$TARGET_DIR"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ -L "$TARGET_DIR/.config" ]
    # Everything under stow.sh##no should be skipped
    [ ! -e "$TARGET_DIR/.local/lib/stow.sh/src/main.sh" ]
    [ ! -e "$TARGET_DIR/.local/lib/stow.sh/README.md" ]
    [ ! -e "$TARGET_DIR/.local/lib/stow.sh" ]
}

@test "integration: condition on directory passes deploys files inside" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/tools##exe.ls"
    echo "config" > "$pkg/tools##exe.ls/config.toml"
    echo "bashrc" > "$pkg/.bashrc"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    # ls exists, so tools##exe.ls condition passes — directory folds into
    # a single symlink (annotated dir with clean children is a fold point)
    [ -L "$TARGET_DIR/tools" ]
    [ -e "$TARGET_DIR/tools/config.toml" ]
}

@test "integration: annotated directory ##no folds and skips as one unit" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.local/lib/stow.sh##no/src"
    echo "main" > "$pkg/.local/lib/stow.sh##no/src/main.sh"
    echo "fold" > "$pkg/.local/lib/stow.sh##no/src/fold.sh"
    echo "readme" > "$pkg/.local/lib/stow.sh##no/README.md"
    echo "bashrc" > "$pkg/.bashrc"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    # stow.sh##no folds but condition fails — nothing deployed under .local/lib/stow.sh
    [ ! -e "$TARGET_DIR/.local/lib/stow.sh" ]
    [ ! -e "$TARGET_DIR/.local/lib/stow.sh/src/main.sh" ]
}

@test "integration: annotated directory condition passes creates directory symlink" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/zsh##exe.ls"
    echo "zshrc" > "$pkg/.config/zsh##exe.ls/.zshrc"
    echo "p10k" > "$pkg/.config/zsh##exe.ls/.p10k.zsh"
    echo "bashrc" > "$pkg/.bashrc"

    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    # zsh##exe.ls folds into a single directory symlink (ls exists)
    [ -L "$TARGET_DIR/.config/zsh" ]
    [ -e "$TARGET_DIR/.config/zsh/.zshrc" ]
    [ -e "$TARGET_DIR/.config/zsh/.p10k.zsh" ]
    # .config must be a real dir (barrier)
    [ -d "$TARGET_DIR/.config" ] && [ ! -L "$TARGET_DIR/.config" ]
}

@test "integration: directory ## and file ## both stripped from symlink names" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/systemd##!docker/user"
    echo "[Unit]" > "$pkg/.config/systemd##!docker/user/gammastep@.service##exe.true"
    echo "[Unit]" > "$pkg/.config/systemd##!docker/user/kanshi.service##exe.ls"
    echo "[Unit]" > "$pkg/.config/systemd##!docker/user/swayidle.service##wm.ls"

    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]

    # .config/systemd/user must be a real dir (unfold forced by child annotations)
    [ -d "$TARGET_DIR/.config/systemd/user" ] && [ ! -L "$TARGET_DIR/.config/systemd/user" ]

    # Symlinks should have ## stripped from BOTH directory and file names
    [ -L "$TARGET_DIR/.config/systemd/user/gammastep@.service" ]
    [ -L "$TARGET_DIR/.config/systemd/user/kanshi.service" ]
    [ -L "$TARGET_DIR/.config/systemd/user/swayidle.service" ]

    # The raw annotated names must NOT exist on disk
    [ ! -e "$TARGET_DIR/.config/systemd##!docker" ]
    [ ! -e "$TARGET_DIR/.config/systemd/user/gammastep@.service##exe.true" ]
    [ ! -e "$TARGET_DIR/.config/systemd/user/kanshi.service##exe.ls" ]
}

@test "integration: directory ## and file ## skips when file condition fails" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/systemd##!docker/user"
    # exe.nonexistent_xyz will fail
    echo "[Unit]" > "$pkg/.config/systemd##!docker/user/nope.service##exe.nonexistent_xyz"
    # exe.ls will pass
    echo "[Unit]" > "$pkg/.config/systemd##!docker/user/yes.service##exe.ls"

    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]

    # yes.service deployed (both !docker and exe.ls pass)
    [ -L "$TARGET_DIR/.config/systemd/user/yes.service" ]
    # nope.service skipped (exe.nonexistent_xyz fails)
    [ ! -e "$TARGET_DIR/.config/systemd/user/nope.service" ]
    [ ! -e "$TARGET_DIR/.config/systemd/user/nope.service##exe.nonexistent_xyz" ]
}

@test "integration: unstow annotated directory fold point" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/tools##exe.ls"
    echo "config" > "$pkg/tools##exe.ls/config.toml"

    # Stow first
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/tools" ]

    # Unstow
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/tools" ]
}

# ============================================================
# Real-world scenario: mixed package with annotations + XDG
# ============================================================

@test "integration: real-world dotfiles package with annotations and XDG" {
    local pkg="$SOURCE_DIR/dotfiles"
    mkdir -p "$pkg/.config/nvim/lua"
    mkdir -p "$pkg/.config/mise/conf.d"
    mkdir -p "$pkg/.local/bin"

    echo "init" > "$pkg/.config/nvim/init.lua"
    echo "plugins" > "$pkg/.config/nvim/lua/plugins.lua"
    echo "core" > "$pkg/.config/mise/conf.d/00-core.toml"
    echo "desktop" > "$pkg/.config/mise/conf.d/20-desktop.toml##!docker"
    echo "config" > "$pkg/.config/mise/config.toml"
    echo "#!/bin/sh" > "$pkg/.local/bin/mytool"
    echo "bashrc" > "$pkg/.bashrc"

    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
    XDG_BIN_HOME="$TARGET_DIR/.local/bin" \
    SHELL="/bin/bash" \
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S dotfiles
    [ "$status" -eq 0 ]

    # Flat file
    [ -L "$TARGET_DIR/.bashrc" ]

    # .config is a barrier (must be real dir)
    [ -d "$TARGET_DIR/.config" ] && [ ! -L "$TARGET_DIR/.config" ]

    # .config/nvim is a clean subtree (no annotations) — should be folded
    [ -L "$TARGET_DIR/.config/nvim" ]

    # .config/mise has annotated descendant — cannot be folded
    [ -d "$TARGET_DIR/.config/mise" ] && [ ! -L "$TARGET_DIR/.config/mise" ]
    [ -L "$TARGET_DIR/.config/mise/config.toml" ]
    [ -L "$TARGET_DIR/.config/mise/conf.d/00-core.toml" ]
    # Annotated file deployed with sanitized name (assuming !docker passes)
    [ -L "$TARGET_DIR/.config/mise/conf.d/20-desktop.toml" ]

    # .local/bin is a barrier (must be real dir)
    [ -d "$TARGET_DIR/.local/bin" ] && [ ! -L "$TARGET_DIR/.local/bin" ]
    [ -L "$TARGET_DIR/.local/bin/mytool" ]
}

# ============================================================
# Auto-unfold (fold point vs existing real directory)
# ============================================================

@test "integration: auto-unfold when target directory already exists" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim/lua"
    echo "init" > "$pkg/.config/nvim/init.lua"
    echo "plugins" > "$pkg/.config/nvim/lua/plugins.lua"

    # Pre-create .config/nvim as a real directory with app-generated files
    mkdir -p "$TARGET_DIR/.config/nvim"
    echo "app data" > "$TARGET_DIR/.config/nvim/shada"

    # Stow — folding would normally create .config/nvim symlink,
    # but auto-unfold should kick in since it's a real directory
    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]

    # .config/nvim should remain a real directory
    [ -d "$TARGET_DIR/.config/nvim" ] && [ ! -L "$TARGET_DIR/.config/nvim" ]

    # init.lua should be an individual file symlink
    [ -L "$TARGET_DIR/.config/nvim/init.lua" ]

    # lua/ should be a directory symlink (folded child — doesn't exist at target)
    [ -L "$TARGET_DIR/.config/nvim/lua" ]
    [ -e "$TARGET_DIR/.config/nvim/lua/plugins.lua" ]

    # App data should be untouched
    [ -f "$TARGET_DIR/.config/nvim/shada" ]
    [ "$(cat "$TARGET_DIR/.config/nvim/shada")" = "app data" ]
}

@test "integration: auto-unfold stow then unstow cleans up individual links" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/app/sub"
    echo "conf1" > "$pkg/.config/app/config.toml"
    echo "conf2" > "$pkg/.config/app/sub/extra.toml"

    # Pre-create target with app-generated files
    mkdir -p "$TARGET_DIR/.config/app"
    echo "app state" > "$TARGET_DIR/.config/app/state.db"

    # Stow (auto-unfold) — sub/ becomes a directory symlink (doesn't exist at target)
    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config/app/config.toml" ]
    [ -L "$TARGET_DIR/.config/app/sub" ]
    [ -e "$TARGET_DIR/.config/app/sub/extra.toml" ]

    # Unstow (auto-unfold inverse)
    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]

    # Symlinks should be removed
    [ ! -L "$TARGET_DIR/.config/app/config.toml" ]
    [ ! -L "$TARGET_DIR/.config/app/sub" ]

    # App state should be untouched
    [ -f "$TARGET_DIR/.config/app/state.db" ]
    [ "$(cat "$TARGET_DIR/.config/app/state.db")" = "app state" ]
}

@test "integration: auto-unfold dry-run shows individual WOULD link messages" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim"
    echo "init" > "$pkg/.config/nvim/init.lua"

    # Pre-create target directory
    mkdir -p "$TARGET_DIR/.config/nvim"
    echo "app data" > "$TARGET_DIR/.config/nvim/shada"

    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" -G -n -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD link"* ]]
    # No actual symlinks
    [ ! -L "$TARGET_DIR/.config/nvim/init.lua" ]
}

@test "integration: auto-unfold is idempotent (stow twice)" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim"
    echo "init" > "$pkg/.config/nvim/init.lua"

    mkdir -p "$TARGET_DIR/.config/nvim"
    echo "app data" > "$TARGET_DIR/.config/nvim/shada"

    # Stow once
    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg

    # Stow again — should succeed (already stowed via auto-unfold)
    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config/nvim/init.lua" ]
    [ -f "$TARGET_DIR/.config/nvim/shada" ]
}

@test "integration: real-world gnupg scenario (only gpg-agent.conf in dotfiles)" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.gnupg"
    echo "pinentry-program /usr/bin/pinentry-gnome3" > "$pkg/.gnupg/gpg-agent.conf"

    # Simulate existing ~/.gnupg with secrets
    mkdir -p "$TARGET_DIR/.gnupg/private-keys-v1.d"
    echo "secret" > "$TARGET_DIR/.gnupg/trustdb.gpg"
    echo "key" > "$TARGET_DIR/.gnupg/private-keys-v1.d/mykey.key"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]

    # .gnupg should remain a real directory (auto-unfolded)
    [ -d "$TARGET_DIR/.gnupg" ] && [ ! -L "$TARGET_DIR/.gnupg" ]

    # gpg-agent.conf should be symlinked
    [ -L "$TARGET_DIR/.gnupg/gpg-agent.conf" ]

    # Secrets should be untouched
    [ -f "$TARGET_DIR/.gnupg/trustdb.gpg" ]
    [ "$(cat "$TARGET_DIR/.gnupg/trustdb.gpg")" = "secret" ]
    [ -f "$TARGET_DIR/.gnupg/private-keys-v1.d/mykey.key" ]
}

# ============================================================
# .stowignore support
# ============================================================

@test "integration: .stowignore excludes matching files from stow" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"
    echo "secret" > "$pkg/.secrets.baseline"
    echo "hooks" > "$pkg/.pre-commit-config.yaml"
    cat > "$pkg/.stowignore" <<'EOF'
*.baseline
.pre-commit-config.yaml
EOF

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ ! -e "$TARGET_DIR/.secrets.baseline" ]
    [ ! -e "$TARGET_DIR/.pre-commit-config.yaml" ]
    [ ! -e "$TARGET_DIR/.stowignore" ]
}

@test "integration: .stowignore file itself is never stowed" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"
    echo "" > "$pkg/.stowignore"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ ! -e "$TARGET_DIR/.stowignore" ]
}

@test "integration: .stowignore works with directory folding" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim"
    echo "init" > "$pkg/.config/nvim/init.lua"
    echo "readme" > "$pkg/README.md"
    cat > "$pkg/.stowignore" <<'EOF'
README.md
EOF

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/README.md" ]
    # nvim should still be stowed (potentially folded)
    [ -e "$TARGET_DIR/.config/nvim/init.lua" ]
}

@test "integration: unstow with .stowignore only removes non-ignored files" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"
    echo "secret" > "$pkg/.secrets.baseline"
    cat > "$pkg/.stowignore" <<'EOF'
*.baseline
EOF

    # Stow (only .bashrc should be symlinked)
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/.bashrc" ]
    [ ! -e "$TARGET_DIR/.secrets.baseline" ]

    # Unstow
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ ! -L "$TARGET_DIR/.bashrc" ]
}

# ============================================================
# User-facing report output
# ============================================================

@test "integration: stow produces visible report output on stdout" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"stow pkg"* ]]
    [[ "$output" == *"+"* ]]
    [[ "$output" == *".bashrc"* ]]
}

@test "integration: unstow produces visible report output on stdout" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"

    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"unstow pkg"* ]]
    [[ "$output" == *"-"* ]]
    [[ "$output" == *".bashrc"* ]]
}

@test "integration: unstow of already-unstowed package succeeds silently" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"

    # Never stowed, so unstow should succeed without per-file output
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    # Should not contain link/unlink actions (only the package header)
    [[ "$output" != *".bashrc ->"* ]]
}

@test "integration: dry-run shows WOULD messages on stdout" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.bashrc"

    run "$STOW_SH" -G --no-xdg -n -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD"* ]]
    [ ! -L "$TARGET_DIR/.bashrc" ]
}

# ============================================================
# -S/-D without packages defaults to self-stow
# ============================================================

@test "integration: -S without packages defaults to self-stow" {
    # Source dir has files directly (no subdirectories = self-stow)
    echo "content" > "$SOURCE_DIR/.bashrc"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$SOURCE_DIR/.bashrc")" ]
}

@test "integration: -D without packages defaults to self-unstow" {
    echo "content" > "$SOURCE_DIR/.bashrc"

    # Stow first
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S
    [ -L "$TARGET_DIR/.bashrc" ]

    # Unstow with bare -D
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.bashrc" ]
}

@test "integration: -R without packages defaults to self-restow" {
    echo "content" > "$SOURCE_DIR/.bashrc"

    # Stow first
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S
    [ -L "$TARGET_DIR/.bashrc" ]

    # Restow with bare -R
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$SOURCE_DIR/.bashrc")" ]
}

# ============================================================
# Ancestor fold point detection during unstow
# ============================================================

@test "integration: unstow detects ancestor fold point with nested structure" {
    # Stow creates a fold point at .config (directory symlink),
    # then unstow with --no-fold resolves individual files and must
    # detect the ancestor fold point and remove it
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/.config/nvim/lua"
    echo "init" > "$pkg/.config/nvim/init.lua"
    echo "plugins" > "$pkg/.config/nvim/lua/plugins.lua"

    # Stow with folding — creates .config -> pkg/.config
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/.config" ]

    # Unstow — should detect the ancestor symlink and remove it
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.config" ]
}

# ============================================================
# -D/-R without packages auto-discovers subdirs
# ============================================================

@test "integration: -D without packages auto-discovers and unstows all subdirs" {
    # Stow two packages via auto-discovery
    mkdir -p "$SOURCE_DIR/vim" "$SOURCE_DIR/bash"
    echo "vimrc" > "$SOURCE_DIR/vim/.vimrc"
    echo "bashrc" > "$SOURCE_DIR/bash/.bashrc"

    "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR"
    [ -L "$TARGET_DIR/.vimrc" ]
    [ -L "$TARGET_DIR/.bashrc" ]

    # Unstow with bare -D (no packages) — should auto-discover and remove all
    "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -D
    [ ! -e "$TARGET_DIR/.vimrc" ]
    [ ! -e "$TARGET_DIR/.bashrc" ]
}

@test "integration: -Dv without packages auto-discovers and unstows all subdirs" {
    # Same as above but with combined -Dv flag (the original bug report)
    mkdir -p "$SOURCE_DIR/vim" "$SOURCE_DIR/bash"
    echo "vimrc" > "$SOURCE_DIR/vim/.vimrc"
    echo "bashrc" > "$SOURCE_DIR/bash/.bashrc"

    "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR"
    [ -L "$TARGET_DIR/.vimrc" ]
    [ -L "$TARGET_DIR/.bashrc" ]

    # Unstow with -Dv and no package name discovers the packages
    "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -Dv
    [ ! -e "$TARGET_DIR/.vimrc" ]
    [ ! -e "$TARGET_DIR/.bashrc" ]
}

@test "integration: -R without packages auto-discovers and restows all subdirs" {
    mkdir -p "$SOURCE_DIR/vim"
    echo "vimrc" > "$SOURCE_DIR/vim/.vimrc"

    "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR"
    [ -L "$TARGET_DIR/.vimrc" ]

    # Add a new file and restow with bare -R
    echo "gvimrc" > "$SOURCE_DIR/vim/.gvimrc"
    "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -R
    [ -L "$TARGET_DIR/.vimrc" ]
    [ -L "$TARGET_DIR/.gvimrc" ]
}

# ============================================================
# Mutually exclusive flags
# ============================================================

@test "integration: --force and --adopt rejects with error" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "x" > "$pkg/file"
    run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" --force --adopt -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"mutually exclusive"* ]]
}

@test "integration: -g and -G rejects with error" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "x" > "$pkg/file"
    run "$STOW_SH" -g -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"mutually exclusive"* ]]
}

# ============================================================
# Dotfiles mode (--dotfiles)
# ============================================================

@test "integration: --dotfiles links dot-bashrc as .bashrc" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "rc" > "$pkg/dot-bashrc"

    run "$STOW_SH" --dotfiles -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$pkg/dot-bashrc")" ]
    # The un-translated name must NOT exist at the target.
    [ ! -e "$TARGET_DIR/dot-bashrc" ]
}

@test "integration: without --dotfiles, dot- names are left literal" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "rc" > "$pkg/dot-bashrc"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/dot-bashrc" ]
    [ ! -e "$TARGET_DIR/.bashrc" ]
}

@test "integration: --dotfiles folds a whole dot- directory" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/dot-vim/colors"
    echo "v" > "$pkg/dot-vim/vimrc"
    echo "c" > "$pkg/dot-vim/colors/theme.vim"

    run "$STOW_SH" --dotfiles -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # Whole directory folds to a single symlink named .vim
    [ -L "$TARGET_DIR/.vim" ]
    [ "$(readlink -f "$TARGET_DIR/.vim")" = "$(readlink -f "$pkg/dot-vim")" ]
}

@test "integration: --dotfiles respects XDG barriers (dot-config → real .config)" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/dot-config/nvim/lua"
    echo "init" > "$pkg/dot-config/nvim/init.lua"
    echo "p" > "$pkg/dot-config/nvim/lua/plugins.lua"

    XDG_CONFIG_HOME="$TARGET_DIR/.config" \
        run "$STOW_SH" --dotfiles -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # .config stays a real directory (barrier), nvim folds beneath it.
    [ -d "$TARGET_DIR/.config" ] && [ ! -L "$TARGET_DIR/.config" ]
    [ -L "$TARGET_DIR/.config/nvim" ]
    [ "$(readlink -f "$TARGET_DIR/.config/nvim")" = "$(readlink -f "$pkg/dot-config/nvim")" ]
}

@test "integration: --dotfiles unstow removes translated links" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/dot-vim"
    echo "rc" > "$pkg/dot-bashrc"
    echo "v" > "$pkg/dot-vim/vimrc"

    "$STOW_SH" --dotfiles -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/.bashrc" ]

    run "$STOW_SH" --dotfiles -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/.bashrc" ]
    [ ! -e "$TARGET_DIR/.vim" ]
}

@test "integration: --dotfiles restow refreshes translated links" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "rc" > "$pkg/dot-bashrc"

    "$STOW_SH" --dotfiles -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    run "$STOW_SH" --dotfiles -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ "$(readlink -f "$TARGET_DIR/.bashrc")" = "$(readlink -f "$pkg/dot-bashrc")" ]
}

@test "integration: --dotfiles with ## annotation strips and translates" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    # exe.bash is true (bash is on PATH), so this should deploy.
    echo "x" > "$pkg/dot-foo##exe.bash"

    run "$STOW_SH" --dotfiles -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.foo" ]
    [ "$(readlink -f "$TARGET_DIR/.foo")" = "$(readlink -f "$pkg/dot-foo##exe.bash")" ]
}

@test "integration: --dotfiles self-stows a repo of only dot- dirs (no flatten)" {
    # A dotfiles repo whose top level is all dot- dirs must self-stow (translate
    # contents), NOT treat each dot- dir as a package and flatten it into $HOME.
    mkdir -p "$SOURCE_DIR/dot-config/nvim"
    echo "i" > "$SOURCE_DIR/dot-config/nvim/init.lua"
    echo "rc" > "$SOURCE_DIR/dot-bashrc"

    # No -S / package args → auto-discovery → self-stow fallback.
    run "$STOW_SH" --dotfiles -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR"
    [ "$status" -eq 0 ]
    # Correct: translated under their hidden parents.
    [ -e "$TARGET_DIR/.bashrc" ]
    [ -e "$TARGET_DIR/.config/nvim/init.lua" ] || [ -L "$TARGET_DIR/.config" ] || [ -L "$TARGET_DIR/.config/nvim" ]
    # Wrong (flattened) outcome must NOT happen:
    [ ! -e "$TARGET_DIR/nvim" ]
    [ ! -e "$TARGET_DIR/init.lua" ]
}

@test "integration: --dotfiles never folds a dir containing a dot- file" {
    # A fold of a dir with a dot- entry exposes the raw 'dot-yamlfmt' name.
    # The link name must be '.yamlfmt'.
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/dot-config/yamlfmt"
    echo "y" > "$pkg/dot-config/yamlfmt/dot-yamlfmt"

    run "$STOW_SH" --dotfiles -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # Correct translated path exists as a symlink...
    [ -L "$TARGET_DIR/.config/yamlfmt/.yamlfmt" ]
    [ "$(readlink -f "$TARGET_DIR/.config/yamlfmt/.yamlfmt")" = "$(readlink -f "$pkg/dot-config/yamlfmt/dot-yamlfmt")" ]
    # ...and the raw dot- name must NOT leak into the target anywhere.
    [ ! -e "$TARGET_DIR/.config/yamlfmt/dot-yamlfmt" ]
    [ -z "$(find "$TARGET_DIR" -name 'dot-*' 2>/dev/null)" ]
}

@test "integration: --dotfiles auto-unfold into an existing real .config" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/dot-config"
    echo "a" > "$pkg/dot-config/aaa"
    echo "b" > "$pkg/dot-config/bbb"
    # Pre-existing real .config dir at the target forces auto-unfold.
    mkdir -p "$TARGET_DIR/.config"
    echo "keep" > "$TARGET_DIR/.config/existing"

    run "$STOW_SH" --dotfiles -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    # .config stays real; children are individually linked with translated names.
    [ -d "$TARGET_DIR/.config" ] && [ ! -L "$TARGET_DIR/.config" ]
    [ -L "$TARGET_DIR/.config/aaa" ]
    [ -L "$TARGET_DIR/.config/bbb" ]
    [ -f "$TARGET_DIR/.config/existing" ] && [ ! -L "$TARGET_DIR/.config/existing" ]
}

# ============================================================
# Command line
# ============================================================

@test "integration: several positional packages are stowed" {
    mkdir -p "$SOURCE_DIR/vim" "$SOURCE_DIR/bash"
    echo "v" > "$SOURCE_DIR/vim/.vimrc"
    echo "b" > "$SOURCE_DIR/bash/.bashrc"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" vim bash
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.vimrc" ]
    [ -L "$TARGET_DIR/.bashrc" ]
}

@test "integration: files named like echo options are stowed" {
    mkdir -p "$SOURCE_DIR/pkg"
    touch "$SOURCE_DIR/pkg/"{-n,-e,-E}

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/-n" ]
    [ -L "$TARGET_DIR/-e" ]
    [ -L "$TARGET_DIR/-E" ]
}

@test "integration: an XDG directory named -n is a fold barrier" {
    mkdir -p "$SOURCE_DIR/pkg/-n/app"
    touch "$SOURCE_DIR/pkg/-n/app/conf"

    XDG_CONFIG_HOME="$TARGET_DIR/-n" run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" pkg
    [ "$status" -eq 0 ]
    [ -d "$TARGET_DIR/-n" ]
    [ ! -L "$TARGET_DIR/-n" ]
}

@test "integration: a target equal to the source leaves the package intact" {
    echo "content" > "$SOURCE_DIR/file"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$SOURCE_DIR" --force .
    [ "$status" -eq 1 ]
    [ ! -L "$SOURCE_DIR/file" ]
    [ "$(cat "$SOURCE_DIR/file")" = "content" ]
}

@test "integration: a target inside a package gets no links" {
    mkdir -p "$SOURCE_DIR/a/sub"
    echo "content" > "$SOURCE_DIR/a/file"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$SOURCE_DIR/a" -S a
    [ "$status" -eq 1 ]
    [[ "$output" == *"Target directory"* ]]
    [ ! -L "$SOURCE_DIR/a/sub" ]
}

@test "integration: a missing package is named and nothing changes" {
    mkdir -p "$SOURCE_DIR/vim"
    echo "v" > "$SOURCE_DIR/vim/.vimrc"

    local name
    for name in nosuch no/such; do
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S vim "$name"
        [ "$status" -eq 1 ]
        [[ "$output" == *"Package '$name' not found"* ]]
        [ ! -e "$TARGET_DIR/.vimrc" ]
    done
}

@test "integration: an invalid ignore regex stows nothing" {
    mkdir -p "$SOURCE_DIR/pkg"
    touch "$SOURCE_DIR/pkg/.rc"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -i '(' pkg
    [ "$status" -eq 1 ]
    [ ! -e "$TARGET_DIR/.rc" ]
}

@test "integration: -d and -t accept attached values" {
    mkdir -p "$SOURCE_DIR/pkg"
    touch "$SOURCE_DIR/pkg/.rc"

    run "$STOW_SH" -G --no-xdg "-d$SOURCE_DIR" "-t$TARGET_DIR" pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.rc" ]
}

@test "integration: an action flag apart from its package acts on that package only" {
    mkdir -p "$SOURCE_DIR/vim" "$SOURCE_DIR/bash"
    echo "v" > "$SOURCE_DIR/vim/.vimrc"
    echo "b" > "$SOURCE_DIR/bash/.bashrc"
    local -a base=("$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR")

    local args
    for args in "vim -D" "-Dv vim" "-D -- vim"; do
        "${base[@]}" -S vim bash
        # shellcheck disable=SC2086
        run "${base[@]}" $args
        [ -L "$TARGET_DIR/.bashrc" ]
        if [[ "$args" == "vim -D" ]]; then
            [ "$status" -eq 1 ]
            [ -L "$TARGET_DIR/.vimrc" ]
        else
            [ "$status" -eq 0 ]
            [ ! -e "$TARGET_DIR/.vimrc" ]
        fi
    done
}

@test "integration: os and os-like annotations select one variant each" {
    mkdir -p "$SOURCE_DIR/pkg"
    echo "u" > "$SOURCE_DIR/pkg/.rc##os.ubuntu"
    echo "d" > "$SOURCE_DIR/pkg/.rc##os.debian"
    echo "f" > "$SOURCE_DIR/pkg/.family##os-like.debian"
    printf 'ID=ubuntu\nID_LIKE=debian\n' > "$TEST_DIR/os-release"
    export _stow_sh_os_release_file="$TEST_DIR/os-release"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/.rc")" = "u" ]
    [ "$(cat "$TARGET_DIR/.family")" = "f" ]
}

@test "integration: a missing option value is a clean error" {
    run "$STOW_SH" -G -d
    [ "$status" -eq 1 ]
    [[ "$output" == *"requires a value"* ]]
    [[ "$output" != *"unbound variable"* ]]
}

# A package name that contains a command substitution must stay inert when
# the resolution cache drops it (--adopt changes the package directory).
@test "integration: a package name is never evaluated as shell code" {
    local name='p$(touch pwned)'
    mkdir -p "$SOURCE_DIR/$name"
    echo "package" > "$SOURCE_DIR/$name/.bashrc"
    echo "target" > "$TARGET_DIR/.bashrc"
    cd "$TEST_DIR"

    run "$STOW_SH" -G --no-xdg --adopt -d "$SOURCE_DIR" -t "$TARGET_DIR" -S "$name"
    cd "$BATS_TEST_DIRNAME"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.bashrc" ]
    [ ! -e "$TEST_DIR/pwned" ]
}

@test "integration: os.<kernel> annotation deploys the file" {
    local pkg="$SOURCE_DIR/pkg" kernel
    kernel="$(uname -s)"
    kernel="${kernel,,}"
    mkdir -p "$pkg"
    echo "content" > "$pkg/.profile##os.$kernel"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.profile" ]
}

@test "integration: a prefix-named sibling package keeps its files in a split" {
    # "vim" is a string prefix of "vim-extra". The fold point belongs to
    # vim-extra, so vim must not evict its files or write into its directory.
    mkdir -p "$SOURCE_DIR/vim-extra/.config/app" "$SOURCE_DIR/vim/.config/app/sub"
    echo "x" > "$SOURCE_DIR/vim-extra/.config/app/x.conf"
    echo "y" > "$SOURCE_DIR/vim/.config/app/sub/y.conf"
    echo "z" > "$SOURCE_DIR/vim/.config/app/z##no"
    git -C "$SOURCE_DIR" init -q
    git -C "$SOURCE_DIR" add .

    export XDG_CONFIG_HOME="$TARGET_DIR/.config"
    run "$STOW_SH" -d "$SOURCE_DIR" -t "$TARGET_DIR" -S vim-extra
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config/app" ]

    run "$STOW_SH" -d "$SOURCE_DIR" -t "$TARGET_DIR" -S vim
    [ "$status" -eq 0 ]
    [[ "$output" == *"+ unfold $TARGET_DIR/.config/app (shared fold point)"* ]]
    [[ "$output" != *"evict"* ]]

    [ "$(readlink -f "$TARGET_DIR/.config/app/x.conf")" = "$(readlink -f "$SOURCE_DIR/vim-extra/.config/app/x.conf")" ]
    [ "$(cat "$TARGET_DIR/.config/app/sub/y.conf")" = "y" ]
    [ -f "$SOURCE_DIR/vim-extra/.config/app/x.conf" ]
    [ ! -L "$SOURCE_DIR/vim-extra/.config/app/x.conf" ]
    [ ! -e "$SOURCE_DIR/vim-extra/.config/app/sub" ]
}

# ============================================================
# Pre-flight guarantees
# ============================================================

@test "integration: a regular file as parent of a link path aborts with zero changes" {
    mkdir -p "$SOURCE_DIR/pkg/app"
    echo "a" > "$SOURCE_DIR/pkg/.aaa"
    echo "rc" > "$SOURCE_DIR/pkg/app/rc"
    echo "mine" > "$TARGET_DIR/app"

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: '$TARGET_DIR/app' is not a directory"* ]]
    [[ "$output" == *"no changes made"* ]]
    [ ! -L "$TARGET_DIR/.aaa" ]
    [ "$(cat "$TARGET_DIR/app")" = "mine" ]
}

@test "integration: a dangling symlink as parent of a link path aborts with zero changes" {
    mkdir -p "$SOURCE_DIR/pkg/app/sub"
    echo "a" > "$SOURCE_DIR/pkg/.aaa"
    echo "rc" > "$SOURCE_DIR/pkg/app/sub/rc"
    ln -s "$TEST_DIR/unmounted" "$TARGET_DIR/app"

    run "$STOW_SH" -G --no-xdg --no-folding --force -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: '$TARGET_DIR/app' is not a directory"* ]]
    [ ! -L "$TARGET_DIR/.aaa" ]
    [ "$(readlink "$TARGET_DIR/app")" = "$TEST_DIR/unmounted" ]
    [ ! -e "$TEST_DIR/unmounted" ]
}

@test "integration: a file below a fold point of another package conflicts in each mode" {
    mkdir -p "$SOURCE_DIR/other/app" "$SOURCE_DIR/pkg/app"
    echo "theirs" > "$SOURCE_DIR/other/app/x"
    echo "ours" > "$SOURCE_DIR/pkg/.aaa"
    echo "ours" > "$SOURCE_DIR/pkg/app/x"
    echo "ours" > "$SOURCE_DIR/pkg/app/y"
    echo "ours" > "$SOURCE_DIR/pkg/app/z##no"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S other
    [ -L "$TARGET_DIR/app" ]

    local mode
    for mode in "" --force --adopt; do
        run "$STOW_SH" -G --no-xdg $mode -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
        [ "$status" -eq 1 ]
        [[ "$output" == *"Conflict: both '$SOURCE_DIR/other/app/x' and '$SOURCE_DIR/pkg/app/x' map to '$TARGET_DIR/app/x'"* ]]
        [ "$(readlink "$TARGET_DIR/app")" = "../dotfiles/other/app" ]
        [ ! -L "$TARGET_DIR/.aaa" ]
        [ "$(ls "$SOURCE_DIR/other/app")" = "x" ]
        [ "$(cat "$SOURCE_DIR/other/app/x")" = "theirs" ]
        [ "$(cat "$SOURCE_DIR/pkg/app/x")" = "ours" ]
    done
}

@test "integration: a user symlink that leads into another package is a conflict" {
    mkdir -p "$SOURCE_DIR/other/app" "$SOURCE_DIR/pkg/alias"
    echo "theirs" > "$SOURCE_DIR/other/app/x"
    echo "ours" > "$SOURCE_DIR/pkg/alias/y"
    ln -s "$TARGET_DIR/app" "$TARGET_DIR/alias"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S other

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    [ "$(ls "$SOURCE_DIR/other/app")" = "x" ]
}

@test "integration: a user symlink to a directory outside the source stays usable" {
    mkdir -p "$SOURCE_DIR/pkg/.config" "$TEST_DIR/elsewhere"
    echo "x" > "$SOURCE_DIR/pkg/.config/x"
    ln -s "$TEST_DIR/elsewhere" "$TARGET_DIR/.config"

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/.config" ]
    [ "$(cat "$TEST_DIR/elsewhere/x")" = "x" ]
}

@test "integration: --adopt refuses a directory where the package has a file" {
    mkdir -p "$SOURCE_DIR/pkg" "$TARGET_DIR/app"
    echo "a" > "$SOURCE_DIR/pkg/.aaa"
    echo "ours" > "$SOURCE_DIR/pkg/app"
    echo "mine" > "$TARGET_DIR/app/data"

    run "$STOW_SH" -G --no-xdg --adopt -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: cannot adopt '$TARGET_DIR/app'"* ]]
    [ ! -L "$TARGET_DIR/.aaa" ]
    [ "$(ls "$TARGET_DIR/app")" = "data" ]
    [ "$(cat "$SOURCE_DIR/pkg/app")" = "ours" ]
}

@test "integration: --adopt refuses a file where the package has a directory" {
    mkdir -p "$SOURCE_DIR/pkg/app"
    echo "a" > "$SOURCE_DIR/pkg/.aaa"
    echo "ours" > "$SOURCE_DIR/pkg/app/rc"
    echo "mine" > "$TARGET_DIR/app"

    run "$STOW_SH" -G --no-xdg --adopt -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: cannot adopt '$TARGET_DIR/app'"* ]]
    [ ! -L "$TARGET_DIR/.aaa" ]
    [ "$(cat "$TARGET_DIR/app")" = "mine" ]
    [ "$(ls "$SOURCE_DIR/pkg/app")" = "rc" ]
}

@test "integration: restow evicts application state from a stale fold point" {
    mkdir -p "$SOURCE_DIR/pkg/app"
    git -C "$SOURCE_DIR" init -q
    echo "cfg" > "$SOURCE_DIR/pkg/app/config"
    "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/app" ]
    echo "state" > "$TARGET_DIR/app/state"
    echo "state" > "$SOURCE_DIR/.gitignore"

    run "$STOW_SH" -n --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD evict"* ]]
    [[ "$output" != *"WOULD unlink"* ]]

    run "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/app/state")" = "state" ]
    [ ! -e "$SOURCE_DIR/pkg/app/state" ]
    [ -L "$TARGET_DIR/app/config" ]
}

@test "integration: restow --no-evict keeps a stale fold point" {
    mkdir -p "$SOURCE_DIR/pkg/app"
    git -C "$SOURCE_DIR" init -q
    echo "cfg" > "$SOURCE_DIR/pkg/app/config"
    "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    echo "state" > "$TARGET_DIR/app/state"
    echo "state" > "$SOURCE_DIR/.gitignore"

    run "$STOW_SH" --no-evict --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"Stale fold point kept"* ]]
    [ -L "$TARGET_DIR/app" ]
    [ "$(cat "$TARGET_DIR/app/state")" = "state" ]
}

@test "integration: restow --no-folding takes a fold point apart outside git" {
    mkdir -p "$SOURCE_DIR/pkg/app/sub"
    echo "a" > "$SOURCE_DIR/pkg/app/a"
    echo "b" > "$SOURCE_DIR/pkg/app/sub/b"
    "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/app" ]

    run "$STOW_SH" --no-folding --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    [ "$status" -eq 0 ]
    [ ! -L "$TARGET_DIR/app" ]
    [ -L "$TARGET_DIR/app/a" ]
    [ -L "$TARGET_DIR/app/sub/b" ]
}

# Run the conflict checks shared by the duplicate link path tests.
# Usage: assert_aborts_unchanged expected_message args ...
assert_aborts_unchanged() {
    local message="$1"
    shift
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "$@"
    [ "$status" -eq 1 ]
    [[ "$output" == *"$message"* ]]
    [[ "$output" == *"no changes made"* ]]
    [ -z "$(ls -A "$TARGET_DIR")" ]
}

@test "integration: two true variants of one path abort with zero changes" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "0" > "$pkg/.aaa"
    echo "1" > "$pkg/.rc##extension.a"
    echo "2" > "$pkg/.rc##extension.b"

    assert_aborts_unchanged "Conflict: both '$pkg/.rc##extension.a' and '$pkg/.rc##extension.b' map to '$TARGET_DIR/.rc'" -S pkg
    assert_aborts_unchanged "Conflict: both" --force -S pkg
}

@test "integration: a variant with a false condition does not claim the path" {
    mkdir -p "$SOURCE_DIR/pkg"
    echo "1" > "$SOURCE_DIR/pkg/.rc##extension.a"
    echo "2" > "$SOURCE_DIR/pkg/.rc##no"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/.rc")" = "1" ]
}

@test "integration: two packages with one link path abort with zero changes" {
    mkdir -p "$SOURCE_DIR/a" "$SOURCE_DIR/b"
    echo "a" > "$SOURCE_DIR/a/.rc"
    echo "b" > "$SOURCE_DIR/b/.rc"

    local message="Conflict: both '$SOURCE_DIR/a/.rc' and '$SOURCE_DIR/b/.rc' map to '$TARGET_DIR/.rc'"
    assert_aborts_unchanged "$message" -S a b
    assert_aborts_unchanged "$message" --force -S a b
    assert_aborts_unchanged "$message" -R a -S b
}

@test "integration: two packages of one run share a directory in each order" {
    mkdir -p "$SOURCE_DIR"/{a,b}/app/both "$SOURCE_DIR/a/app/only-a" "$SOURCE_DIR/b/app/only-b"
    local name order
    for name in a b; do
        echo "$name" | tee "$SOURCE_DIR/$name/app/$name" "$SOURCE_DIR/$name/app/both/$name" \
            > "$SOURCE_DIR/$name/app/only-$name/f"
    done
    # A file without a link needs no directory
    mkdir -p "$SOURCE_DIR/b/app/only-a"
    echo "no" > "$SOURCE_DIR/b/app/only-a/no##no"

    for order in "-S a b" "-S b a" "-R a -S b" "-R b a"; do
        # shellcheck disable=SC2086
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" $order
        [ "$status" -eq 0 ]
        for name in a b; do
            [ "$(readlink "$TARGET_DIR/app/$name")" = "../../dotfiles/$name/app/$name" ]
            [ "$(readlink "$TARGET_DIR/app/both/$name")" = "../../../dotfiles/$name/app/both/$name" ]
            [ "$(readlink "$TARGET_DIR/app/only-$name")" = "../../dotfiles/$name/app/only-$name" ]
        done
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a b
        [ "$status" -eq 0 ]
        [ -z "$(ls -A "$TARGET_DIR")" ]
    done
}

@test "integration: a file below a planned fold point aborts with zero changes" {
    mkdir -p "$SOURCE_DIR/a/app/sub" "$SOURCE_DIR/b/app"
    echo "a" > "$SOURCE_DIR/a/app/sub/a"
    echo "b" > "$SOURCE_DIR/b/app/sub"
    echo "c" > "$SOURCE_DIR/b/app/c##no"

    assert_aborts_unchanged "map to '$TARGET_DIR/app/sub'" -S a b
}

@test "integration: a file over a planned directory aborts with zero changes" {
    mkdir -p "$SOURCE_DIR/a/app" "$SOURCE_DIR/b"
    echo "a" > "$SOURCE_DIR/a/app/a"
    echo "c" > "$SOURCE_DIR/a/app/c##no"
    echo "b" > "$SOURCE_DIR/b/app"

    assert_aborts_unchanged "Conflict: '$SOURCE_DIR/b/app' maps to '$TARGET_DIR/app'" -S a b
}

@test "integration: a fold point over a planned directory links its children" {
    mkdir -p "$SOURCE_DIR/a/app" "$SOURCE_DIR/b/app"
    echo "a" > "$SOURCE_DIR/a/app/a"
    echo "c" > "$SOURCE_DIR/a/app/c##no"
    echo "b" > "$SOURCE_DIR/b/app/b"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a b
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/app/a")" = "a" ]
    [ "$(cat "$TARGET_DIR/app/b")" = "b" ]

    # In an existing directory too, where both packages auto-unfold
    echo "b" > "$SOURCE_DIR/b/app/a"
    run "$STOW_SH" -G --no-xdg --force -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a b
    [ "$status" -eq 1 ]
    [[ "$output" == *"map to '$TARGET_DIR/app/a'"* ]]
    [ "$(cat "$TARGET_DIR/app/a")" = "a" ]
}

@test "integration: one place reached through a user symlink has one claim" {
    mkdir -p "$SOURCE_DIR/a/.config" "$SOURCE_DIR/b/cfg" "$TARGET_DIR/cfg"
    echo "a" > "$SOURCE_DIR/a/.config/rc"
    echo "b" > "$SOURCE_DIR/b/cfg/rc"
    ln -s cfg "$TARGET_DIR/.config"

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a b
    [ "$status" -eq 1 ]
    [[ "$output" == *"no changes made"* ]]
    [ -z "$(ls -A "$TARGET_DIR/cfg")" ]
}

@test "integration: restow and stow of one package do not conflict" {
    mkdir -p "$SOURCE_DIR/pkg/app"
    echo "rc" > "$SOURCE_DIR/pkg/.rc"
    echo "a" > "$SOURCE_DIR/pkg/app/a"

    local i
    for i in 1 2; do
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg -S pkg
        [ "$status" -eq 0 ]
        [ -L "$TARGET_DIR/.rc" ]
        [ -L "$TARGET_DIR/app" ]
    done
}

@test "integration: --no-folding opens a fold point for another package" {
    mkdir -p "$SOURCE_DIR/a/app" "$SOURCE_DIR/b/app"
    echo "a" > "$SOURCE_DIR/a/app/a"
    echo "b" > "$SOURCE_DIR/b/app/b"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ -L "$TARGET_DIR/app" ]

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a b
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/app/a")" = "a" ]
    [ "$(cat "$TARGET_DIR/app/b")" = "b" ]
    [ "$(ls "$SOURCE_DIR/a/app")" = "a" ]
}

@test "integration: an unstowed package makes room for another in one run" {
    # b replaces a link, a fold point, a path below a fold point, and a
    # directory that the parent cleanup deletes.
    mkdir -p "$SOURCE_DIR"/a/{app,bin/sub,lib,opt} "$SOURCE_DIR"/b/{app,bin,lib}
    echo "a" | tee "$SOURCE_DIR"/a/{.rc,app/x,bin/sub/x,lib/x,opt/x} > /dev/null
    echo "b" | tee "$SOURCE_DIR"/b/{.rc,app/y,bin/sub,lib/y,opt} > /dev/null
    touch "$SOURCE_DIR/a/opt/z##no" "$SOURCE_DIR/b/lib/z##no" "$SOURCE_DIR/b/bin/z##no"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ -L "$TARGET_DIR/bin" ]
    [ -d "$TARGET_DIR/opt" ] && [ ! -L "$TARGET_DIR/opt" ]

    run "$STOW_SH" -n -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a -S b
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/.rc")" = "a" ]

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a -S b
    [ "$status" -eq 0 ]
    local file
    for file in .rc app/y bin/sub lib/y opt; do
        [ "$(cat "$TARGET_DIR/$file")" = "b" ]
    done
    [ ! -e "$TARGET_DIR/app/x" ]
    [ -z "$(find "$SOURCE_DIR" -type l)" ]
}

@test "integration: a user file keeps its directory in the way of another package" {
    mkdir -p "$SOURCE_DIR/a/app" "$SOURCE_DIR/b" "$TARGET_DIR/app"
    echo "a" > "$SOURCE_DIR/a/app/x"
    echo "b" > "$SOURCE_DIR/b/app"
    echo "mine" > "$TARGET_DIR/app/data"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a -S b
    [ "$status" -eq 1 ]
    [[ "$output" == *"no changes made"* ]]
    [ -L "$TARGET_DIR/app/x" ]
}

@test "integration: unstow of two packages ignores the path of the first" {
    mkdir -p "$SOURCE_DIR/a" "$SOURCE_DIR/b"
    echo "a" > "$SOURCE_DIR/a/.rc"
    echo "b" > "$SOURCE_DIR/b/.rc"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a b
    [ "$status" -eq 0 ]
    [ ! -L "$TARGET_DIR/.rc" ]
}

@test "integration: a dry-run restow shows the link it creates again" {
    mkdir -p "$SOURCE_DIR/pkg/app"
    echo "a" > "$SOURCE_DIR/pkg/app/a"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg

    run "$STOW_SH" -n -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg -S pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD unlink $TARGET_DIR/app"* ]]
    [ "$(grep -c "WOULD link $TARGET_DIR/app " <<< "$output")" -eq 1 ]
}

@test "integration: unstow and restow accept a link to another variant" {
    local pkg="$SOURCE_DIR/pkg" op
    mkdir -p "$pkg/app##!extension" "$pkg/app##extension" "$pkg/app##no"
    echo "no" | tee "$pkg/.rc##no" "$pkg/.rc##!extension" "$pkg/app##no/f" "$pkg/app##!extension/f" > /dev/null
    echo "yes" | tee "$pkg/.rc##extension" "$pkg/app##extension/f" > /dev/null
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/app" ]

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/.rc")" = "yes" ]
    [ "$(cat "$TARGET_DIR/app/f")" = "yes" ]

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ -z "$(ls -A "$TARGET_DIR")" ]
}

@test "integration: restow moves a link to the variant that is now true" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg"
    echo "old" > "$pkg/.rc##no"
    echo "new" > "$pkg/.rc##extension"
    ln -s "../dotfiles/pkg/.rc##no" "$TARGET_DIR/.rc"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/.rc")" = "new" ]
}

@test "integration: unstow skips a link to another path of the package" {
    mkdir -p "$SOURCE_DIR/pkg"
    echo "a" > "$SOURCE_DIR/pkg/.a"
    echo "b" > "$SOURCE_DIR/pkg/.b"
    ln -s "../dotfiles/pkg/.b" "$TARGET_DIR/.a"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"~ skip $TARGET_DIR/.a (not a link of pkg)"* ]]
    [ "$(readlink "$TARGET_DIR/.a")" = "../dotfiles/pkg/.b" ]
}

@test "integration: unstow leaves the links that the same run made for another package" {
    # a has a link, a directory, and a fold point where b has a file
    mkdir -p "$SOURCE_DIR"/a/{dir,fold} "$SOURCE_DIR"/b/fold
    echo "a" | tee "$SOURCE_DIR"/a/{.rc,dir/x,fold/x} > /dev/null
    echo "b" | tee "$SOURCE_DIR"/b/{.rc,dir,fold/x} > /dev/null
    touch "$SOURCE_DIR/a/dir/z##no"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R a -D b
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/.rc")" = "a" ]
    [ "$(cat "$TARGET_DIR/dir/x")" = "a" ]
    [ "$(cat "$TARGET_DIR/fold/x")" = "a" ]
}

@test "integration: unstow finds a link of the same run through a user symlink" {
    mkdir -p "$SOURCE_DIR/a/cfg" "$SOURCE_DIR/b/.config" "$TARGET_DIR/cfg"
    echo "a" > "$SOURCE_DIR/a/cfg/rc"
    echo "b" > "$SOURCE_DIR/b/.config/rc"
    ln -s cfg "$TARGET_DIR/.config"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R a -D b
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/cfg/rc")" = "a" ]
}

@test "integration: a dry-run unstow does not run a command in a directory name" {
    local name='d$(touch pwned)'
    mkdir -p "$SOURCE_DIR/pkg/$name"
    echo "a" > "$SOURCE_DIR/pkg/$name/a"
    echo "b" > "$SOURCE_DIR/pkg/$name/b"
    cd "$TEST_DIR"
    "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ ! -e "$TEST_DIR/pwned" ]
    [ -z "$(ls -A "$TARGET_DIR")" ]
}

@test "integration: a file below a fold point of a symlinked package conflicts in each mode" {
    mkdir -p "$TEST_DIR/ext/app" "$SOURCE_DIR/b/app"
    echo "a" > "$TEST_DIR/ext/app/shared"
    echo "b" > "$SOURCE_DIR/b/app/shared"
    ln -s ../ext "$SOURCE_DIR/a"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ -L "$TARGET_DIR/app" ]

    local mode
    for mode in "" --force --adopt; do
        run "$STOW_SH" -G --no-xdg --no-folding $mode -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
        [ "$status" -eq 1 ]
        [[ "$output" == *"Conflict: both '$TEST_DIR/ext/app/shared' and '$SOURCE_DIR/b/app/shared' map to '$TARGET_DIR/app/shared'"* ]]
        [ "$(readlink "$TARGET_DIR/app")" = "../ext/app" ]
        [ ! -L "$TEST_DIR/ext/app/shared" ]
        [ "$(cat "$TEST_DIR/ext/app/shared")" = "a" ]
        [ "$(cat "$SOURCE_DIR/b/app/shared")" = "b" ]
    done
}

@test "integration: a user symlink works beside a symlinked package" {
    # The second symlink leads to a directory that holds the target
    mkdir -p "$TEST_DIR/ext/app" "$TEST_DIR/ext-user" "$SOURCE_DIR/b/.config"
    echo "a" > "$TEST_DIR/ext/app/rc"
    echo "b" > "$SOURCE_DIR/b/.config/rc"
    ln -s ../ext "$SOURCE_DIR/a"
    ln -s .. "$SOURCE_DIR/up"
    ln -s ../ext-user "$TARGET_DIR/.config"

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    [ "$status" -eq 0 ]
    [ "$(cat "$TEST_DIR/ext-user/rc")" = "b" ]
    [ -L "$TEST_DIR/ext-user/rc" ]
}

@test "integration: unstow and restow leave a user path at a variant that is not active" {
    mkdir -p "$SOURCE_DIR"/pkg/dir##no "$TARGET_DIR/dir"
    echo "v" | tee "$SOURCE_DIR"/pkg/{.rc##os.nonexistent,.link##no,dir##no/file} > /dev/null
    echo "z" > "$SOURCE_DIR/pkg/z"
    echo "user" | tee "$TARGET_DIR"/{.rc,dir/file} "$TEST_DIR/other" > /dev/null
    ln -s ../other "$TARGET_DIR/.link"

    local op
    for op in -S -R -D; do
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" pkg
        [ "$status" -eq 0 ]
        [ ! -L "$TARGET_DIR/.rc" ]
        [ "$(cat "$TARGET_DIR/.rc")" = "user" ]
        [ "$(cat "$TARGET_DIR/dir/file")" = "user" ]
        [ "$(readlink "$TARGET_DIR/.link")" = "../other" ]
    done
    [ ! -e "$TARGET_DIR/z" ]
}

@test "integration: unstow removes a link whose condition does not pass any more" {
    mkdir -p "$SOURCE_DIR"/pkg/dir##no
    echo "v" | tee "$SOURCE_DIR"/pkg/{.rc##no,dir##no/file} > /dev/null
    ln -s "../dotfiles/pkg/.rc##no" "$TARGET_DIR/.rc"
    ln -s "../dotfiles/pkg/dir##no" "$TARGET_DIR/dir"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ -z "$(ls -A "$TARGET_DIR")" ]
}

@test "integration: unstow skips a user file at a variant that is active" {
    mkdir -p "$SOURCE_DIR/pkg"
    echo "a" > "$SOURCE_DIR/pkg/.rc##extension"
    echo "b" > "$SOURCE_DIR/pkg/.rc##no"
    echo "user" > "$TARGET_DIR/.rc"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ "$(grep -cFx "~ skip $TARGET_DIR/.rc (not a link of pkg)" <<< "$output")" -eq 1 ]
    [ "$(cat "$TARGET_DIR/.rc")" = "user" ]
}

@test "integration: the number of readlink processes does not grow with the links" {
    require_batch_readlink
    mkdir -p "$SOURCE_DIR/pkg" "$TEST_DIR/shim"
    touch "$SOURCE_DIR"/pkg/f{1..40} "$SOURCE_DIR/pkg/-f"
    printf '#!/bin/sh\necho x >> "%s"\nexec "%s" "$@"\n' \
        "$TEST_DIR/calls" "$(command -v readlink)" > "$TEST_DIR/shim/readlink"
    chmod +x "$TEST_DIR/shim/readlink"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg

    local op
    for op in -S -R -D; do
        : > "$TEST_DIR/calls"
        PATH="$TEST_DIR/shim:$PATH" run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" pkg
        [ "$status" -eq 0 ]
        [ "$(wc -l < "$TEST_DIR/calls")" -lt 15 ]
    done
    [ -z "$(ls -A "$TARGET_DIR")" ]
}

# ============================================================
# Annotated entries in a folded directory
# ============================================================

# Set up a folded package: app/conf, committed if $1 is "git".
_fold_app() {
    mkdir -p "$SOURCE_DIR/pkg/app"
    echo "conf" > "$SOURCE_DIR/pkg/app/conf"
    if [[ "$1" == git ]]; then
        git -C "$SOURCE_DIR" init -q
        git -C "$SOURCE_DIR" add -A
    fi
    "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/app" ]
}

@test "integration: an annotated file added to a fold point is linked, not evicted" {
    local op repo state
    for op in -S -R; do
        for state in untracked tracked nogit; do
            repo=git
            [[ "$state" == nogit ]] && repo=nogit
            _fold_app "$repo"
            echo "local" > "$SOURCE_DIR/pkg/app/local##extension"
            [[ "$state" == tracked ]] && git -C "$SOURCE_DIR" add -A

            run "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" pkg
            [ "$status" -eq 0 ]
            [[ "$output" != *evict* ]]
            [ ! -L "$TARGET_DIR/app" ]
            [ "$(ls -A "$TARGET_DIR/app")" = $'conf\nlocal' ]
            [ "$(readlink "$TARGET_DIR/app/local")" = "../../dotfiles/pkg/app/local##extension" ]
            [ -f "$SOURCE_DIR/pkg/app/local##extension" ]
            rm -rf "$SOURCE_DIR" "$TARGET_DIR"
            mkdir -p "$SOURCE_DIR" "$TARGET_DIR"
        done
    done
}

@test "integration: an annotated entry with a failed condition stays in the package" {
    local op repo flag
    for op in -S -R; do
        for repo in git nogit; do
            for flag in --no-xdg --no-folding; do
                _fold_app "$repo"
                mkdir -p "$SOURCE_DIR/pkg/app/d##no"
                echo "x" > "$SOURCE_DIR/pkg/app/d##no/x"
                echo "y" > "$SOURCE_DIR/pkg/app/y##no"

                run "$STOW_SH" --no-xdg "$flag" -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" pkg
                [ "$status" -eq 0 ]
                [ ! -L "$TARGET_DIR/app" ]
                [ "$(ls -A "$TARGET_DIR/app")" = "conf" ]
                [ -f "$SOURCE_DIR/pkg/app/d##no/x" ]
                [ -f "$SOURCE_DIR/pkg/app/y##no" ]
                rm -rf "$SOURCE_DIR" "$TARGET_DIR"
                mkdir -p "$SOURCE_DIR" "$TARGET_DIR"
            done
        done
    done
}

@test "integration: application state beside annotated entries is evicted" {
    _fold_app git
    mkdir -p "$SOURCE_DIR/pkg/app/d##extension"
    echo "x" > "$SOURCE_DIR/pkg/app/d##extension/x"
    echo "state" > "$SOURCE_DIR/pkg/app/d##extension/state"
    echo "state" > "$SOURCE_DIR/.gitignore"

    run "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ "$(ls -A "$TARGET_DIR/app")" = $'conf\nd' ]
    [ -L "$TARGET_DIR/app/d/x" ]
    [ ! -L "$TARGET_DIR/app/d/state" ]
    [ "$(cat "$TARGET_DIR/app/d/state")" = "state" ]
    [ ! -e "$SOURCE_DIR/pkg/app/d##extension/state" ]
}

@test "integration: state at the link path of an annotated file aborts with no change" {
    _fold_app git
    echo "state" > "$SOURCE_DIR/pkg/app/local"
    echo "ours" > "$SOURCE_DIR/pkg/app/local##extension"
    echo "local" > "$SOURCE_DIR/.gitignore"

    run "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"no changes made"* ]]
    [ -L "$TARGET_DIR/app" ]
    [ "$(cat "$SOURCE_DIR/pkg/app/local")" = "state" ]
}

# ============================================================
# Link paths in the source directory
# ============================================================

# Print each path below the test directory with its type, link content, and
# file content.
_snapshot() {
    list_tree "$TEST_DIR"
    (cd "$TEST_DIR" && find . -path '*/.git' -prune -o -type f -exec cksum {} + | sort)
}

@test "integration: no option creates a link in the source directory" {
    mkdir -p "$SOURCE_DIR/a"
    echo "content" > "$SOURCE_DIR/a/f"
    local before opt
    before="$(_snapshot)"

    for opt in --force --adopt --no-folding; do
        run "$STOW_SH" -G --no-xdg "$opt" -d "$SOURCE_DIR" -t "$SOURCE_DIR" .
        [ "$status" -ne 0 ]
        run "$STOW_SH" -G --no-xdg "$opt" -d "$SOURCE_DIR" -t "$SOURCE_DIR/a" -S a
        [ "$status" -ne 0 ]
        run "$STOW_SH" -G --no-xdg "$opt" -d "$SOURCE_DIR" -t "$SOURCE_DIR" -S a
        [ "$status" -ne 0 ]
        [ "$(_snapshot)" = "$before" ]
    done
}

@test "integration: a package path that leads into the source directory is a conflict" {
    local src="$TARGET_DIR/dots" before opt
    mkdir -p "$src/a/dots/b" "$src/b"
    echo "a" > "$src/a/dots/b/f"
    echo "a" > "$src/a/top"

    # The path is free first, and holds a file of package b then.
    local round
    for round in free taken; do
        [[ "$round" == taken ]] && echo "b" > "$src/b/f"
        before="$(_snapshot)"
        for opt in --force --adopt --no-folding; do
            run "$STOW_SH" -G --no-xdg "$opt" -d "$src" -t "$TARGET_DIR" -S a
            [ "$status" -eq 1 ]
            [[ "$output" == *"lies in the stow source directory or in a package"* ]]
            [[ "$output" == *"no changes made"* ]]
            [ "$(_snapshot)" = "$before" ]
        done
    done
}

@test "integration: a foreign symlink does not lead a link into the source directory" {
    local src="$TARGET_DIR/dots" before
    mkdir -p "$src/a/up/dots/b" "$src/b"
    echo "a" > "$src/a/up/dots/b/f"
    echo "b" > "$src/b/f"
    ln -s . "$TARGET_DIR/up"
    before="$(_snapshot)"

    run "$STOW_SH" -G --no-xdg --force --no-folding -d "$src" -t "$TARGET_DIR" -S a
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: '$TARGET_DIR/dots"*"lies in the stow source directory"* ]]
    [ "$(_snapshot)" = "$before" ]
}

@test "integration: no link goes into a package outside the source directory" {
    mkdir -p "$TARGET_DIR/ext/b" "$SOURCE_DIR/a/ext/b"
    echo "b" > "$TARGET_DIR/ext/b/f"
    echo "a" > "$SOURCE_DIR/a/ext/b/f"
    ln -s ../home/ext/b "$SOURCE_DIR/b"

    run "$STOW_SH" -G --no-xdg --force -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ "$status" -eq 1 ]
    [[ "$output" == *"lies in the stow source directory or in a package"* ]]
    [ "$(cat "$TARGET_DIR/ext/b/f")" = "b" ]
}

@test "integration: a source directory inside the target works, also beside its path" {
    local src="$TARGET_DIR/x/dots"
    mkdir -p "$src/a/x/dots-extra"
    echo "1" > "$src/a/x/rc"
    echo "2" > "$src/a/x/dots-extra/f"

    run "$STOW_SH" -G --no-xdg -d "$src" -t "$TARGET_DIR" -S a
    [ "$status" -eq 0 ]
    [ "$(readlink "$TARGET_DIR/x/rc")" = "dots/a/x/rc" ]
    [ "$(cat "$TARGET_DIR/x/dots-extra/f")" = "2" ]
}

# ============================================================
# Dangling links into the package
# ============================================================

@test "integration: a directory takes the place of an annotated file that is stowed" {
    local op flag
    for op in -S -R; do
        for flag in --no-folding --no-xdg; do
            mkdir -p "$SOURCE_DIR/pkg"
            echo "x" > "$SOURCE_DIR/pkg/tool##extension"
            "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
            [ -L "$TARGET_DIR/tool" ]
            rm "$SOURCE_DIR/pkg/tool##extension"
            mkdir -p "$SOURCE_DIR/pkg/tool"
            echo "f" > "$SOURCE_DIR/pkg/tool/f"
            # An annotated sibling keeps the directory from a fold.
            echo "g" > "$SOURCE_DIR/pkg/tool/g##extension"

            run "$STOW_SH" -G --no-xdg "$flag" -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" pkg
            [ "$status" -eq 0 ]
            [ ! -L "$TARGET_DIR/tool" ]
            [ "$(readlink "$TARGET_DIR/tool/f")" = "../../dotfiles/pkg/tool/f" ]
            [ "$(cat "$TARGET_DIR/tool/g")" = "g" ]
            [ -z "$(find_dangling "$TARGET_DIR")" ]
            rm -rf "$SOURCE_DIR/pkg" "$TARGET_DIR"
            mkdir -p "$TARGET_DIR"
        done
    done
}

@test "integration: a foreign dangling symlink above a link path is a conflict" {
    mkdir -p "$SOURCE_DIR/pkg/tool"
    echo "f" > "$SOURCE_DIR/pkg/tool/f"
    ln -s /nowhere "$TARGET_DIR/tool"

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: '$TARGET_DIR/tool' is not a directory"* ]]
    [ "$(readlink "$TARGET_DIR/tool")" = "/nowhere" ]
}

# ============================================================
# One package under two actions
# ============================================================

@test "integration: an unstow after a restow of a package frees its paths" {
    local c="$SOURCE_DIR/c" a="$SOURCE_DIR/a" state flag shape
    for shape in file fold under foreign; do
        for state in fresh stowed; do
            for flag in --no-xdg --no-folding; do
                rm -rf "$SOURCE_DIR" "$TARGET_DIR" "$TEST_DIR/ext"
                mkdir -p "$a" "$c/d" "$TARGET_DIR"
                case "$shape" in
                    file) echo "c" > "$c/rc"; echo "a" > "$a/rc" ;;
                    fold) echo "c" > "$c/d/x"; mkdir "$a/d"; echo "a" > "$a/d/x" ;;
                    # The directory of package c is a file of package a.
                    under) echo "c" > "$c/d/x"; echo "c" > "$c/d/y##extension"; echo "a" > "$a/d" ;;
                    foreign)
                        mkdir -p "$TARGET_DIR/real" "$a/d"
                        ln -s real "$TARGET_DIR/d"
                        echo "keep" > "$TARGET_DIR/real/keep"
                        echo "c" > "$c/d/x"; echo "c" > "$c/d/y##extension"
                        echo "a" > "$a/d/x"; echo "a" > "$a/d/y##extension"
                        ;;
                esac
                [[ "$state" == fresh ]] \
                    || "$STOW_SH" -G --no-xdg "$flag" -d "$SOURCE_DIR" -t "$TARGET_DIR" -S c

                run "$STOW_SH" -G --no-xdg "$flag" -d "$SOURCE_DIR" -t "$TARGET_DIR" -R c -D c -S a
                echo "$shape $state $flag: $output"
                [ "$status" -eq 0 ]
                [ -z "$(find -L "$TARGET_DIR" -type f -exec grep -l '^c$' {} +)" ]
                [ -z "$(find_dangling "$TARGET_DIR")" ]
                [ -n "$(find -L "$TARGET_DIR" -type f -exec grep -l '^a$' {} +)" ]
            done
        done
    done
}

@test "integration: a released path still belongs to the other package that claims it" {
    mkdir -p "$SOURCE_DIR"/{a,b,c}/d
    echo "a" > "$SOURCE_DIR/a/d/x"
    echo "b" > "$SOURCE_DIR/b/d/x"
    echo "c" > "$SOURCE_DIR/c/d/y"

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -R c b -D c -S a
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: both '$SOURCE_DIR/b/d/x' and '$SOURCE_DIR/a/d/x' map to"* ]]
    [ -z "$(ls -A "$TARGET_DIR")" ]
}

# ============================================================
# Directories without write permission
# ============================================================

@test "integration: a parent without write permission aborts with no change" {
    [[ $EUID -eq 0 ]] && skip "root can write to each directory"
    local locked="$TARGET_DIR/locked" op mode opt before
    mkdir -p "$SOURCE_DIR/pkg/locked/new" "$locked/new"
    echo "1" > "$SOURCE_DIR/pkg/first"
    echo "2" > "$SOURCE_DIR/pkg/locked/f"
    echo "3" > "$SOURCE_DIR/pkg/locked/new/g"

    # Create: the parent exists, or is a directory below one that exists.
    for mode in 555 666; do
        for op in -S -R; do
            chmod "$mode" "$locked"
            run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" pkg
            chmod 755 "$locked"
            [ "$status" -eq 1 ]
            [[ "$output" == *"no permission to change the entries of '$locked'"* ]]
            [[ "$output" == *"no changes made"* ]]
            [ ! -L "$TARGET_DIR/first" ]
        done
    done

    # Replace a file of the user.
    echo "user" > "$locked/f"
    chmod 555 "$locked"
    for opt in --force --adopt; do
        run "$STOW_SH" -G --no-xdg "$opt" -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
        [ "$status" -eq 1 ]
        [[ "$output" == *"no changes made"* ]]
        [ ! -L "$TARGET_DIR/first" ]
    done
    chmod 755 "$locked"
    rm "$locked/f"

    # Delete, and leave a link that is correct already.
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    before="$(_snapshot)"
    chmod 555 "$locked"
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    for op in -D -R; do
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" pkg
        [ "$status" -eq 1 ]
        [[ "$output" == *"no changes made"* ]]
    done
    chmod 755 "$locked"
    [ "$(_snapshot)" = "$before" ]
}

@test "integration: a stale fold point without write permission aborts with no change" {
    [[ $EUID -eq 0 ]] && skip "root can write to each directory"
    local locked before
    mkdir -p "$SOURCE_DIR/pkg/up/app" "$TARGET_DIR/up"
    git -C "$SOURCE_DIR" init -q
    echo "conf" > "$SOURCE_DIR/pkg/up/app/conf"
    echo "rc" > "$SOURCE_DIR/pkg/a-rc"
    echo "state" > "$SOURCE_DIR/.gitignore"
    "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/up/app" ]
    rm "$TARGET_DIR/a-rc"
    echo "state" > "$SOURCE_DIR/pkg/up/app/state"
    before="$(_snapshot)"

    # The parent of the fold point, then the package directory that it serves.
    for locked in "$TARGET_DIR/up" "$SOURCE_DIR/pkg/up/app"; do
        chmod 555 "$locked"
        run "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
        chmod 755 "$locked"
        [ "$status" -eq 1 ]
        [[ "$output" == *"no changes made"* ]]
        [ "$(_snapshot)" = "$before" ]
    done

    run "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/up/app/state")" = "state" ]
}

@test "integration: a link of the user to a planned directory does not evict its files" {
    local flag
    mkdir -p "$SOURCE_DIR/pkg/e" "$SOURCE_DIR/pkg/x"
    git -C "$SOURCE_DIR" init -q
    echo "e" > "$SOURCE_DIR/pkg/e/f"
    echo "x" > "$SOURCE_DIR/pkg/x/f"
    echo "state" | tee "$SOURCE_DIR/.gitignore" > "$SOURCE_DIR/pkg/x/state"

    for flag in --evict --no-evict; do
        rm -rf "$TARGET_DIR"
        mkdir -p "$TARGET_DIR"
        ln -s ../dotfiles/pkg/e "$TARGET_DIR/x"
        run "$STOW_SH" --no-xdg "$flag" -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
        [ "$status" -eq 0 ]
        [ -f "$SOURCE_DIR/pkg/e/f" ]
        [ "$(cat "$TARGET_DIR/e/f")" = "e" ]
        [ "$(readlink "$TARGET_DIR/x/f")" = "../../dotfiles/pkg/x/f" ]
    done
}

@test "integration: a symlinked package is reported under its own name" {
    local op word
    mkdir -p "$TEST_DIR/out"
    echo "rc" > "$TEST_DIR/out/.rc"
    ln -s ../out "$SOURCE_DIR/p"

    for op in -S -R -D; do
        case "$op" in -S) word=stow ;; -R) word=restow ;; -D) word=unstow ;; esac
        # A trailing slash is no part of the name.
        run "$STOW_SH" -G --no-xdg -n -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" p/
        [ "$status" -eq 0 ]
        [[ "$output" == *" $word p (1 targets)"* ]]
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" p
        [ "$status" -eq 0 ]
        [[ "$output" == *" $word p (1 targets)"* ]]
        [[ "$output" != *"$word out"* ]]
    done
    [ ! -e "$TARGET_DIR/.rc" ]
}

@test "integration: self-stow is reported under the name of the source directory" {
    echo "rc" > "$SOURCE_DIR/.rc"
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"+ stow dotfiles (1 targets)"* ]]
}

@test "integration: an unfold where each condition fails leaves no empty directory" {
    local op
    for op in -S -R; do
        rm -rf "$SOURCE_DIR" "$TARGET_DIR"
        mkdir -p "$SOURCE_DIR/pkg/up/d/sub" "$TARGET_DIR/up"
        # Stow runs with git, restow without it.
        [[ "$op" == -R ]] || git -C "$SOURCE_DIR" init -q
        echo "f" > "$SOURCE_DIR/pkg/up/d/f"
        echo "g" > "$SOURCE_DIR/pkg/up/d/sub/g"
        echo "keep" > "$TARGET_DIR/up/keep"
        "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
        [ -L "$TARGET_DIR/up/d" ]
        mv "$SOURCE_DIR/pkg/up/d/f" "$SOURCE_DIR/pkg/up/d/f##no"
        mv "$SOURCE_DIR/pkg/up/d/sub/g" "$SOURCE_DIR/pkg/up/d/sub/g##no"

        run "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" pkg
        [ "$status" -eq 0 ]
        [ ! -e "$TARGET_DIR/up/d" ]
        [ ! -L "$TARGET_DIR/up/d" ]
        [ "$(cat "$TARGET_DIR/up/keep")" = "keep" ]
        [ -f "$SOURCE_DIR/pkg/up/d/f##no" ]
        [ -f "$SOURCE_DIR/pkg/up/d/sub/g##no" ]
    done
}

@test "integration: an unfold with one true condition keeps its directory" {
    mkdir -p "$SOURCE_DIR/pkg/d"
    echo "f" > "$SOURCE_DIR/pkg/d/f"
    echo "g" > "$SOURCE_DIR/pkg/d/g"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    mv "$SOURCE_DIR/pkg/d/f" "$SOURCE_DIR/pkg/d/f##no"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/d/g")" = "g" ]
    [ ! -e "$TARGET_DIR/d/f" ]
}

@test "integration: an empty directory of the user stays when no condition passes" {
    mkdir -p "$SOURCE_DIR/pkg/d" "$TARGET_DIR/d"
    echo "f" > "$SOURCE_DIR/pkg/d/f##no"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -d "$TARGET_DIR/d" ]
}

@test "integration: another package takes the path of an unfold without an entry" {
    # Package a makes room in the restow phase, and b links a file there.
    mkdir -p "$SOURCE_DIR/a/d" "$SOURCE_DIR/b"
    echo "f" > "$SOURCE_DIR/a/d/f"
    echo "b" > "$SOURCE_DIR/b/d"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    mv "$SOURCE_DIR/a/d/f" "$SOURCE_DIR/a/d/f##no"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R a -S b
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/d")" = "b" ]
}

@test "integration: unstow removes a fold point whose directory is fully filtered" {
    local before
    mkdir -p "$SOURCE_DIR/pkg/up/d" "$SOURCE_DIR/other/up"
    echo "f" > "$SOURCE_DIR/pkg/up/d/f"
    echo "o" > "$SOURCE_DIR/other/up/o"
    "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S other
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ -L "$TARGET_DIR/up/d" ]
    # The application state is reachable through the fold point only.
    echo "state" > "$TARGET_DIR/up/d/state"
    echo "up/d" > "$SOURCE_DIR/pkg/.stowignore"
    before="$(_snapshot)"

    run "$STOW_SH" -G --no-xdg -n -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD unlink $TARGET_DIR/up/d"* ]]
    [[ "$output" == *"stay in the package at '$SOURCE_DIR/pkg/up/d'"* ]]
    [ "$(_snapshot)" = "$before" ]

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [[ "$output" == *"- $TARGET_DIR/up/d"* ]]
    [ "$(grep -c "stay in the package" <<< "$output")" -eq 1 ]
    [ ! -L "$TARGET_DIR/up/d" ]
    [ "$(cat "$TARGET_DIR/up/o")" = "o" ]
    [ "$(cat "$SOURCE_DIR/pkg/up/d/state")" = "state" ]
    [ "$(cat "$SOURCE_DIR/pkg/up/d/f")" = "f" ]
}

@test "integration: unstow makes room with a fully filtered fold point" {
    mkdir -p "$SOURCE_DIR/a/d" "$SOURCE_DIR/b"
    echo "f" > "$SOURCE_DIR/a/d/f"
    echo "b" > "$SOURCE_DIR/b/d"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    echo "d" > "$SOURCE_DIR/a/.stowignore"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a -S b
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/d")" = "b" ]
}

@test "integration: unstow leaves a link of the user beside a fully filtered directory" {
    mkdir -p "$SOURCE_DIR/pkg/d" "$SOURCE_DIR/pkg/e"
    echo "d" > "$SOURCE_DIR/pkg/d/f"
    echo "e" > "$SOURCE_DIR/pkg/e/f"
    printf 'd\ne\n' > "$SOURCE_DIR/pkg/.stowignore"
    # The link name d belongs to another directory of the package.
    ln -s ../dotfiles/pkg/e "$TARGET_DIR/d"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ "$(readlink "$TARGET_DIR/d")" = "../dotfiles/pkg/e" ]
}

@test "integration: unstow removes the stale fold point that a restow of the run keeps" {
    mkdir -p "$SOURCE_DIR/pkg/d"
    echo "f" > "$SOURCE_DIR/pkg/d/f"
    echo "g" > "$SOURCE_DIR/pkg/d/g"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    echo "g" > "$SOURCE_DIR/pkg/.stowignore"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg -D pkg
    [ "$status" -eq 0 ]
    [ ! -L "$TARGET_DIR/d" ]
    [ -f "$SOURCE_DIR/pkg/d/g" ]
}

@test "integration: a run reads the argument state without a getter" {
    local root="$TEST_DIR/root" name
    mkdir -p "$root" "$SOURCE_DIR/a" "$SOURCE_DIR/b" "$SOURCE_DIR/c"
    cp -r "$BATS_TEST_DIRNAME/../bin" "$BATS_TEST_DIRNAME/../src" "$BATS_TEST_DIRNAME/../conditions.d" "$root/"
    # Each getter of the copy leaves a mark, then runs.
    while IFS= read -r name; do
        sed -i.bak "s|^$name() { |&echo $name >> '$TEST_DIR/calls'; |" "$root/src/args.sh"
    done < <(grep -o '^stow_sh::get_[a-z_]*' "$root/src/args.sh")
    [ "$(grep -c "$TEST_DIR/calls" "$root/src/args.sh")" -gt 5 ]
    for name in a b c; do echo "$name" > "$SOURCE_DIR/$name/$name"; done

    "$root/bin/stow.sh" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a b
    run "$root/bin/stow.sh" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S c -D a -R b
    [ "$status" -eq 0 ]
    [ ! -e "$TARGET_DIR/a" ]
    [ "$(cat "$TARGET_DIR/b" "$TARGET_DIR/c")" = $'b\nc' ]
    [ ! -e "$TEST_DIR/calls" ]
}

# ============================================================
# Split of another package's fold point
# ============================================================

# Set up package a, folded at app, and package b with files in app too.
_fold_shared() {
    mkdir -p "$SOURCE_DIR/a/app/sub" "$SOURCE_DIR/a/app/both" "$SOURCE_DIR/b/app/both"
    echo "a" | tee "$SOURCE_DIR/a/app/a" "$SOURCE_DIR/a/app/both/a" > "$SOURCE_DIR/a/app/sub/a"
    echo "b" | tee "$SOURCE_DIR/b/app/b" > "$SOURCE_DIR/b/app/both/b"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ "$(readlink "$TARGET_DIR/app")" = "../dotfiles/a/app" ]
}

@test "integration: a fold point of another package splits in each mode" {
    local mode op src_before before
    _fold_shared
    src_before="$(list_tree "$SOURCE_DIR")"

    for op in -S -R; do
        for mode in "" --force --adopt; do
            rm -rf "$TARGET_DIR"
            mkdir "$TARGET_DIR"
            "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
            before="$(_snapshot)"

            run "$STOW_SH" -G --no-xdg -n $mode -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" b
            [ "$status" -eq 0 ]
            [ "$(grep -c "WOULD unfold $TARGET_DIR/app (shared fold point)" <<< "$output")" -eq 1 ]
            [[ "$output" == *"WOULD link $TARGET_DIR/app/a -> ../../dotfiles/a/app/a"* ]]
            [[ "$output" == *"WOULD link $TARGET_DIR/app/b -> ../../dotfiles/b/app/b"* ]]
            [ "$(_snapshot)" = "$before" ]

            run "$STOW_SH" -G --no-xdg $mode -d "$SOURCE_DIR" -t "$TARGET_DIR" "$op" b
            [ "$status" -eq 0 ]
            [ ! -L "$TARGET_DIR/app" ]
            [ "$(readlink "$TARGET_DIR/app/a")" = "../../dotfiles/a/app/a" ]
            [ "$(readlink "$TARGET_DIR/app/sub")" = "../../dotfiles/a/app/sub" ]
            [ "$(cat "$TARGET_DIR/app/b" "$TARGET_DIR/app/both/a" "$TARGET_DIR/app/both/b")" = $'b\na\nb' ]
            [ "$(list_tree "$SOURCE_DIR")" = "$src_before" ]
        done
    done
}

@test "integration: an unstow after a split leaves the links of the other package" {
    _fold_shared
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    cp -RP "$TARGET_DIR" "$TEST_DIR/split"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/app/b" "$TARGET_DIR/app/both/b")" = $'b\nb' ]
    [ "$(find "$TARGET_DIR" -type l | wc -l)" -eq 2 ]
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D b
    [ "$status" -eq 0 ]
    [ -z "$(ls -A "$TARGET_DIR")" ]

    rmdir "$TARGET_DIR"
    mv "$TEST_DIR/split" "$TARGET_DIR"
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D b
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/app/a" "$TARGET_DIR/app/both/a" "$TARGET_DIR/app/sub/a")" = $'a\na\na' ]
    [ -z "$(find_dangling "$TARGET_DIR")" ]
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    [ "$status" -eq 0 ]
    [ -z "$(ls -A "$TARGET_DIR")" ]
}

@test "integration: a split honours the names and conditions of the other package" {
    mkdir -p "$SOURCE_DIR/a/dot-app" "$SOURCE_DIR/b/dot-app"
    echo "a" > "$SOURCE_DIR/a/dot-app/rc"
    echo "b" > "$SOURCE_DIR/b/dot-app/b"
    "$STOW_SH" -G --no-xdg --dotfiles -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ -L "$TARGET_DIR/.app" ]
    mv "$SOURCE_DIR/a/dot-app/rc" "$SOURCE_DIR/a/dot-app/dot-rc##extension.a"
    echo "no" > "$SOURCE_DIR/a/dot-app/x##no"

    run "$STOW_SH" -G --no-xdg --dotfiles -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a b
    [ "$status" -eq 0 ]
    [ "$(readlink "$TARGET_DIR/.app/.rc")" = "../../dotfiles/a/dot-app/dot-rc##extension.a" ]
    [ "$(cat "$TARGET_DIR/.app/b")" = "b" ]
    [ "$(find "$TARGET_DIR/.app" -mindepth 1 | wc -l)" -eq 2 ]
}

@test "integration: a fold point with an entry that is not a target does not split" {
    local entry mode before
    _fold_shared
    git -C "$SOURCE_DIR" init -q
    echo "state" > "$SOURCE_DIR/.gitignore"

    for entry in ignored gitignored symlink deep; do
        rm -f "$SOURCE_DIR/a/.stowignore" "$SOURCE_DIR/a/app/"{x,state,lnk} "$SOURCE_DIR/a/app/sub/state"
        case "$entry" in
            ignored)
                echo "x" > "$SOURCE_DIR/a/app/x"
                echo "x" > "$SOURCE_DIR/a/.stowignore"
                ;;
            gitignored) echo "state" > "$SOURCE_DIR/a/app/state" ;;
            symlink) ln -s a "$SOURCE_DIR/a/app/lnk" ;;
            deep) echo "state" > "$SOURCE_DIR/a/app/sub/state" ;;
        esac
        before="$(_snapshot)"
        for mode in "" --force --adopt; do
            run "$STOW_SH" --no-xdg $mode -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
            [ "$status" -eq 1 ]
            [[ "$output" == *"Conflict: '$TARGET_DIR/app' is a fold point of another package (-> '$SOURCE_DIR/a/app'), and it cannot come apart"* ]]
            [[ "$output" == *"no changes made"* ]]
            [ "$(_snapshot)" = "$before" ]
        done
    done

    # With both packages in the run, the eviction rules apply in each order.
    for mode in "a b" "b a"; do
        rm -rf "$TARGET_DIR"
        mkdir "$TARGET_DIR"
        ln -s ../dotfiles/a/app "$TARGET_DIR/app"
        echo "state" > "$SOURCE_DIR/a/app/sub/state"
        # shellcheck disable=SC2086
        run "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S $mode
        [ "$status" -eq 0 ]
        [ "$(grep -c "evict" <<< "$output")" -eq 1 ]
        [ ! -e "$SOURCE_DIR/a/app/sub/state" ]
        [ "$(cat "$TARGET_DIR/app/sub/state" "$TARGET_DIR/app/sub/a" "$TARGET_DIR/app/b")" = $'state\na\nb' ]
    done
}

@test "integration: a fold point of a symlinked package splits" {
    mkdir -p "$TEST_DIR/ext/app" "$SOURCE_DIR/b/app"
    echo "a" > "$TEST_DIR/ext/app/a"
    echo "b" > "$SOURCE_DIR/b/app/b"
    ln -s ../ext "$SOURCE_DIR/a"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ -L "$TARGET_DIR/app" ]

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    [ "$status" -eq 0 ]
    [ "$(readlink "$TARGET_DIR/app/a")" = "../../ext/app/a" ]
    [ "$(cat "$TARGET_DIR/app/b")" = "b" ]
}

@test "integration: three packages share one directory over three runs" {
    local name
    for name in a b c; do
        mkdir -p "$SOURCE_DIR/$name/x/y"
        echo "$name" > "$SOURCE_DIR/$name/x/y/$name"
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S "$name"
        [ "$status" -eq 0 ]
    done
    [ "$(cat "$TARGET_DIR"/x/y/*)" = $'a\nb\nc' ]
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D b c a
    [ "$status" -eq 0 ]
    [ -z "$(ls -A "$TARGET_DIR")" ]
}

@test "integration: a directory without files does not clash in a split" {
    _fold_shared
    mkdir "$SOURCE_DIR/b/app/sub"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/app/sub/a" "$TARGET_DIR/app/b")" = $'a\nb' ]
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D b a
    [ "$status" -eq 0 ]
    [ -z "$(ls -A "$TARGET_DIR")" ]
}

@test "integration: a split does not drop a package whose condition fails in this run" {
    local mode before
    mkdir -p "$SOURCE_DIR/a/d##shell.zsh" "$SOURCE_DIR/b/d"
    echo "x" > "$SOURCE_DIR/a/d##shell.zsh/x"
    echo "y" > "$SOURCE_DIR/b/d/y"
    SHELL=/bin/zsh "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ -L "$TARGET_DIR/d" ]
    before="$(_snapshot)"

    for mode in "" --force --adopt; do
        SHELL=/bin/bash run "$STOW_SH" -G --no-xdg $mode -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
        [ "$status" -eq 1 ]
        [[ "$output" == *"stow that package in the same run"* ]]
        [ "$(_snapshot)" = "$before" ]
    done

    # The condition passes: the split serves the same files.
    SHELL=/bin/zsh run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/d/x" "$TARGET_DIR/d/y")" = $'x\ny' ]
}

@test "integration: a split does not rename the files of a package outside the run" {
    local before
    mkdir -p "$SOURCE_DIR/a/d/sub" "$SOURCE_DIR/b/d"
    echo "x" > "$SOURCE_DIR/a/d/dot-x"
    echo "s" > "$SOURCE_DIR/a/d/sub/s"
    echo "y" > "$SOURCE_DIR/b/d/y"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    before="$(_snapshot)"

    run "$STOW_SH" -G --no-xdg --dotfiles -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    [ "$status" -eq 1 ]
    [[ "$output" == *"stow that package in the same run"* ]]
    [ "$(_snapshot)" = "$before" ]

    # An annotation strips a name too, also if its condition passes.
    mv "$SOURCE_DIR/a/d/dot-x" "$SOURCE_DIR/a/d/x##extension"
    before="$(_snapshot)"
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    [ "$status" -eq 1 ]
    [ "$(_snapshot)" = "$before" ]

    # A run that names both packages applies its own rules to both.
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b a
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/d/x" "$TARGET_DIR/d/sub/s" "$TARGET_DIR/d/y")" = $'x\ns\ny' ]
}

@test "integration: a symlinked XDG directory of the user stays in each mode" {
    local mode
    mkdir -p "$SOURCE_DIR/a/.config/d" "$TEST_DIR/ext"
    echo "x" > "$SOURCE_DIR/a/.config/d/x"
    echo "keep" > "$TEST_DIR/ext/keep"

    for mode in "" --force --adopt; do
        rm -rf "$TARGET_DIR" "$TEST_DIR/ext/d"
        mkdir "$TARGET_DIR"
        ln -s ../ext "$TARGET_DIR/.config"
        XDG_CONFIG_HOME="$TARGET_DIR/.config" \
            run "$STOW_SH" -G $mode -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
        [ "$status" -eq 0 ]
        [ "$(readlink "$TARGET_DIR/.config")" = "../ext" ]
        [ "$(readlink "$TEST_DIR/ext/d")" = "../dotfiles/a/.config/d" ]
        [ "$(cat "$TARGET_DIR/.config/d/x" "$TARGET_DIR/.config/keep")" = $'x\nkeep' ]
    done
}

@test "integration: an unstow leaves the links of a package outside the run" {
    local names before
    # A link, a fold point, and a directory of which each package has a part.
    mkdir -p "$SOURCE_DIR"/{a,b}/{d,e}
    for names in a b; do
        echo "$names" | tee "$SOURCE_DIR/$names/"{x,d/x,"e/$names",e/z} > /dev/null
    done
    mkdir "$TARGET_DIR/e"
    echo "user" > "$TARGET_DIR/e/user"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    [ -L "$TARGET_DIR/d" ]
    before="$(_snapshot)"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    [ "$status" -eq 0 ]
    [ "$(_snapshot)" = "$before" ]

    for names in "a b" "b a"; do
        # shellcheck disable=SC2086
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D $names
        [ "$status" -eq 0 ]
        [ "$(cd "$TARGET_DIR" && find . -mindepth 1 | sort)" = $'./e\n./e/user' ]
        "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    done

    # A link that is not at its own path is a link of the user.
    ln -sfn ../dotfiles/b "$TARGET_DIR/d"
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    [ "$status" -eq 0 ]
    [ "$(readlink "$TARGET_DIR/d")" = "../dotfiles/b" ]
    ln -sfn ../dotfiles/b/d "$TARGET_DIR/d"
    ln -sfn ../dotfiles/b/d/x "$TARGET_DIR/x"
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    [ "$status" -eq 0 ]
    [[ "$output" == *"~ skip $TARGET_DIR/x (not a link of a)"* ]]
    [ "$(readlink "$TARGET_DIR/x")" = "../dotfiles/b/d/x" ]
}

@test "integration: a directory without files yields to a fold point of another package" {
    local names
    mkdir -p "$SOURCE_DIR/a/d/links" "$SOURCE_DIR/b/d/links"
    echo "f" > "$SOURCE_DIR/a/d/links/f"
    echo "q" > "$SOURCE_DIR/a/d/q"
    echo "z" > "$SOURCE_DIR/b/d/z"
    ln -s ../z "$SOURCE_DIR/b/d/links/l"

    # The two packages in one run, and in two.
    for names in "a b" "a"; do
        rm -rf "$TARGET_DIR"
        mkdir -p "$TARGET_DIR/d"
        echo "user" > "$TARGET_DIR/d/user"
        # shellcheck disable=SC2086
        "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S $names
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
        [ "$status" -eq 0 ]
        [ "$(cat "$TARGET_DIR/d/links/f" "$TARGET_DIR/d/q" "$TARGET_DIR/d/z")" = $'f\nq\nz' ]
    done
    [ "$(readlink "$TARGET_DIR/d/links")" = "../../dotfiles/a/d/links" ]
}

@test "integration: unstow removes the links of files that the filter removes" {
    local before
    # up/d folds, up/e does not. The user keeps files beside both.
    mkdir -p "$SOURCE_DIR/a/up/d" "$SOURCE_DIR/b/up" "$TARGET_DIR/up/d"
    echo "a" | tee "$SOURCE_DIR/a/"{x,y,z,up/d/x,"up/d/y##extension"} > /dev/null
    echo "b" > "$SOURCE_DIR/b/up/b"
    echo "user" > "$TARGET_DIR/up/d/user"
    ln -s x "$SOURCE_DIR/a/up/d/lnk"
    ln -s gone "$SOURCE_DIR/a/up/d/dangling"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a b
    printf 'x\ny*\n' > "$SOURCE_DIR/a/.stowignore"
    # Links of the user: to the same file in another form, and to another file.
    ln -sfn "$SOURCE_DIR/a/x" "$TARGET_DIR/x"
    before="$(_snapshot)"

    run "$STOW_SH" -G --no-xdg -n -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    [ "$status" -eq 0 ]
    [[ "$output" == *"WOULD unlink $TARGET_DIR/y"* ]]
    [[ "$output" == *"WOULD unlink $TARGET_DIR/up/d/y"* ]]
    [ "$(_snapshot)" = "$before" ]

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    [ "$status" -eq 0 ]
    [ "$(cd "$TARGET_DIR" && find . -mindepth 1 | sort)" = $'./up\n./up/b\n./up/d\n./up/d/user\n./x' ]
    [ "$(cat "$TARGET_DIR/up/b")" = "b" ]
}

@test "integration: unstow removes the symlinks that an auto-unfold linked" {
    mkdir -p "$SOURCE_DIR/a/d" "$TARGET_DIR/d"
    echo "x" > "$SOURCE_DIR/a/d/x"
    echo "user" > "$TARGET_DIR/d/user"
    # The entry leads out of the package, and one has an annotation.
    ln -s ../../../home/d/user "$SOURCE_DIR/a/d/lnk"
    ln -s x "$SOURCE_DIR/a/d/lnk##no"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ "$(readlink "$TARGET_DIR/d/lnk")" = "../../dotfiles/a/d/lnk" ]
    [ -L "$TARGET_DIR/d/lnk##no" ]

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    [ "$status" -eq 0 ]
    [ "$(ls -A "$TARGET_DIR/d")" = "user" ]

    # The same in a run that restows the package first.
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R a -D a
    [ "$status" -eq 0 ]
    [ "$(ls -A "$TARGET_DIR/d")" = "user" ]
}

@test "integration: unstow with a one-off filter removes the matching links too" {
    mkdir -p "$SOURCE_DIR/a" "$SOURCE_DIR/b"
    echo "a" | tee "$SOURCE_DIR/a/x" > "$SOURCE_DIR/a/y"
    echo "b" > "$SOURCE_DIR/b/x"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a

    # The filtered path is free for b in the same run, as the pre-flight shows.
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a -S b
    [ "$status" -eq 0 ]
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D b -S a
    run "$STOW_SH" -G --no-xdg -I x -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    [ "$status" -eq 0 ]
    [ -z "$(ls -A "$TARGET_DIR")" ]
}

@test "integration: unstow sweeps below a symlinked directory of the user" {
    local dest before
    mkdir -p "$SOURCE_DIR/a/.config/d" "$SOURCE_DIR/a/.config/both"
    echo "x" | tee "$SOURCE_DIR/a/.config/d/x" "$SOURCE_DIR/a/.config/both/x" > "$SOURCE_DIR/a/.config/f"
    ln -s x "$SOURCE_DIR/a/.config/both/lnk"

    # The directory lies outside the target, and below it.
    for dest in ../ext real; do
        rm -rf "$TARGET_DIR" "$TEST_DIR/ext" "$SOURCE_DIR/a/.stowignore"
        mkdir -p "$TARGET_DIR"
        ln -s "$dest" "$TARGET_DIR/.config"
        mkdir -p "$TARGET_DIR/$dest/both"
        echo "user" > "$TARGET_DIR/$dest/both/user"
        before="$(_snapshot)"
        XDG_CONFIG_HOME="$TARGET_DIR/.config" "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
        [ -L "$TARGET_DIR/$dest/d" ]
        [ -L "$TARGET_DIR/$dest/both/lnk" ]

        echo ".config" > "$SOURCE_DIR/a/.stowignore"
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
        [ "$status" -eq 0 ]
        rm "$SOURCE_DIR/a/.stowignore"
        [ "$(_snapshot)" = "$before" ]
    done
}

@test "integration: the sweep of an unstow stays out of the source directory" {
    local dest before
    # The user links a directory of package a to package b, and to a directory
    # that holds the source directory.
    mkdir -p "$SOURCE_DIR/a/d/dotfiles/b" "$SOURCE_DIR/b"
    echo "a" | tee "$SOURCE_DIR/a/d/g" > "$SOURCE_DIR/a/d/dotfiles/b/f"
    echo "b" > "$SOURCE_DIR/b/keep"
    # The content is what stow writes for an entry of a, through each link.
    ln -s ../a/d/g "$SOURCE_DIR/b/g"
    ln -s ../a/d/dotfiles/b/f "$SOURCE_DIR/b/f"
    echo "*" > "$SOURCE_DIR/a/.stowignore"

    for dest in ../dotfiles/b ..; do
        ln -sfn "$dest" "$TARGET_DIR/d"
        before="$(_snapshot)"
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
        [ "$status" -eq 0 ]
        [ "$(_snapshot)" = "$before" ]
    done
}

@test "integration: a fold point below a symlink of the user splits in each order" {
    local name names before
    mkdir -p "$SOURCE_DIR/a/.config/d" "$SOURCE_DIR/b/.config/d"
    for name in a b; do echo "$name" > "$SOURCE_DIR/$name/.config/d/$name"; done
    export XDG_CONFIG_HOME="$TARGET_DIR/.config"

    # The directory lies at another depth than the symlink.
    for names in "-S b" "-S a b" "-S b a" "-S b -R a" "-R b a"; do
        rm -rf "$TARGET_DIR" "$TEST_DIR/ext"
        mkdir -p "$TARGET_DIR" "$TEST_DIR/ext/deep"
        ln -s ../ext/deep "$TARGET_DIR/.config"
        "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
        [ -L "$TEST_DIR/ext/deep/d" ]
        before="$(_snapshot)"

        # shellcheck disable=SC2086
        run "$STOW_SH" -n -G -d "$SOURCE_DIR" -t "$TARGET_DIR" $names
        [ "$status" -eq 0 ]
        [ "$(_snapshot)" = "$before" ]
        # shellcheck disable=SC2086
        run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" $names
        [ "$status" -eq 0 ]
        [ "$(readlink "$TARGET_DIR/.config")" = "../ext/deep" ]
        [ "$(readlink "$TEST_DIR/ext/deep/d/a")" = "../../../dotfiles/a/.config/d/a" ]
        [ "$(readlink "$TEST_DIR/ext/deep/d/b")" = "../../../dotfiles/b/.config/d/b" ]
        [ "$(cat "$TARGET_DIR/.config/d/a" "$TARGET_DIR/.config/d/b")" = $'a\nb' ]
    done
}

@test "integration: a target that is the fold point itself does not split" {
    local before
    # The auto-unfold of b/d reaches a symlink to a directory. The condition of
    # a/d/sub fails in the second run, so that run reserves no directory for a.
    mkdir -p "$SOURCE_DIR/a/d/sub##shell.zsh" "$SOURCE_DIR/b/d" "$SOURCE_DIR/b/o" "$TARGET_DIR/d"
    git -C "$SOURCE_DIR" init -q
    echo "f" > "$SOURCE_DIR/a/d/sub##shell.zsh/f"
    echo "z" | tee "$SOURCE_DIR/b/d/z" > "$SOURCE_DIR/b/o/g"
    ln -s ../o "$SOURCE_DIR/b/d/sub"
    echo "user" > "$TARGET_DIR/d/user"
    SHELL=/bin/zsh "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ -L "$TARGET_DIR/d/sub" ]
    before="$(_snapshot)"

    SHELL=/bin/bash run "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b a
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: '$TARGET_DIR/d/sub' is a fold point of another package"* ]]
    [ "$(_snapshot)" = "$before" ]
}

@test "integration: a directory of links does not count as an unfold without an entry" {
    local before
    # The unfold of a leaves nothing at d, b puts its links there, and c needs a
    # file there.
    mkdir -p "$SOURCE_DIR/a/d" "$SOURCE_DIR/b/d" "$SOURCE_DIR/c"
    echo "a" > "$SOURCE_DIR/a/d/x"
    echo "b" > "$SOURCE_DIR/b/d/y##extension"
    echo "c" > "$SOURCE_DIR/c/d"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    mv "$SOURCE_DIR/a/d/x" "$SOURCE_DIR/a/d/x##no"
    before="$(_snapshot)"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a b c
    [ "$status" -eq 1 ]
    [[ "$output" == *"no changes made"* ]]
    [ "$(_snapshot)" = "$before" ]
}

@test "integration: a split without an entry leaves the path to the other package" {
    local names
    mkdir -p "$SOURCE_DIR/a/d" "$SOURCE_DIR/b/d"
    echo "a" > "$SOURCE_DIR/a/d/x"
    echo "b" > "$SOURCE_DIR/b/d/y"

    for names in "b a" "a b"; do
        rm -rf "$TARGET_DIR"
        mkdir "$TARGET_DIR"
        "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
        mv "$SOURCE_DIR/a/d/x" "$SOURCE_DIR/a/d/x##no"
        # shellcheck disable=SC2086
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S $names
        mv "$SOURCE_DIR/a/d/x##no" "$SOURCE_DIR/a/d/x"
        [ "$status" -eq 0 ]
        [ "$(readlink "$TARGET_DIR/d")" = "../dotfiles/b/d" ]
    done
}

@test "integration: a kept fold point of a package in the run names the remedy" {
    local names before
    _fold_shared
    ln -s a "$SOURCE_DIR/a/app/lnk"
    before="$(_snapshot)"

    # Outside a git work tree, no rule tells what may move.
    for names in "a b" "b a"; do
        # shellcheck disable=SC2086
        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S $names
        [ "$status" -eq 1 ]
        [[ "$output" == *"unstow that package in an earlier run"* ]]
        [ "$(_snapshot)" = "$before" ]
    done

    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a b
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/app/a" "$TARGET_DIR/app/b")" = $'a\nb' ]
}

@test "integration: an eviction below a symlink of the user leaves working links" {
    local op before
    mkdir -p "$SOURCE_DIR/a/.config/up/d/e" "$SOURCE_DIR/b/.config/up/d" "$SOURCE_DIR/c/.config/up"
    git -C "$SOURCE_DIR" init -q
    echo "state" > "$SOURCE_DIR/.gitignore"
    echo "a" | tee "$SOURCE_DIR/a/.config/up/d/e/f" > "$SOURCE_DIR/a/.config/up/d/f"
    echo "b" > "$SOURCE_DIR/b/.config/up/d/b"
    echo "c" > "$SOURCE_DIR/c/.config/up/d"
    export XDG_CONFIG_HOME="$TARGET_DIR/.config"

    for op in "-S a" "-R a" "-S a b" "-S b -R a"; do
        rm -rf "$TARGET_DIR" "$TEST_DIR/ext"
        mkdir -p "$TARGET_DIR" "$TEST_DIR/ext/up"
        echo "keep" > "$TEST_DIR/ext/up/keep"
        ln -s ../ext "$TARGET_DIR/.config"
        "$STOW_SH" -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
        [ -L "$TEST_DIR/ext/up/d" ]
        echo "state" > "$TARGET_DIR/.config/up/d/e/state"
        # shellcheck disable=SC2086
        run "$STOW_SH" -d "$SOURCE_DIR" -t "$TARGET_DIR" $op
        [ "$status" -eq 0 ]
        [ -z "$(find_dangling "$TEST_DIR/ext")" ]
        [ "$(cat "$TARGET_DIR/.config/up/d/"{f,e/f,e/state})" = $'a\na\nstate' ]
        [ ! -e "$SOURCE_DIR/a/.config/up/d/e/state" ]
    done

    # The directory has links, so the pre-flight finds the clash with a file.
    rm -r "$TEST_DIR/ext/up/d"
    ln -s ../../dotfiles/a/.config/up/d "$TEST_DIR/ext/up/d"
    echo "state" > "$SOURCE_DIR/a/.config/up/d/state"
    before="$(_snapshot)"
    run "$STOW_SH" -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a c
    [ "$status" -eq 1 ]
    [[ "$output" == *"no changes made"* ]]
    [ "$(_snapshot)" = "$before" ]
}

@test "integration: unstow skips a real directory that another package keeps" {
    mkdir -p "$SOURCE_DIR/a" "$SOURCE_DIR/b/d" "$TARGET_DIR/d"
    echo "a" > "$SOURCE_DIR/a/d"
    echo "b" > "$SOURCE_DIR/b/d/f"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    [ "$status" -eq 0 ]
    [[ "$output" == *"~ skip $TARGET_DIR/d (not a link of a)"* ]]
    [ "$(cat "$TARGET_DIR/d/f")" = "b" ]
}

@test "integration: unstow removes its links and keeps the paths of the user" {
    mkdir -p "$SOURCE_DIR/pkg/app"
    echo "p" | tee "$SOURCE_DIR"/pkg/{.file,.link,app/own,app/user} > /dev/null
    mkdir -p "$TARGET_DIR/app"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    rm "$TARGET_DIR"/{.file,.link,app/user}
    echo "user" | tee "$TARGET_DIR"/{.file,app/user} "$TEST_DIR/other" > /dev/null
    ln -s ../other "$TARGET_DIR/.link"
    before="$(_snapshot)"

    run "$STOW_SH" -n -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    local path
    for path in .file .link app/user; do
        [ "$(grep -cFx "~ skip $TARGET_DIR/$path (not a link of pkg)" <<< "$output")" -eq 1 ]
    done
    [ "$(_snapshot)" = "$before" ]

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    for path in .file .link app/user; do
        [ "$(grep -cFx "~ skip $TARGET_DIR/$path (not a link of pkg)" <<< "$output")" -eq 1 ]
    done
    [ ! -L "$TARGET_DIR/app/own" ]
    [ ! -e "$TARGET_DIR/app/own" ]
    [ "$(cat "$TARGET_DIR/.file")" = "user" ]
    [ "$(cat "$TARGET_DIR/app/user")" = "user" ]
    [ "$(readlink "$TARGET_DIR/.link")" = "../other" ]
}

@test "integration: restow over a path of the user conflicts with zero changes" {
    mkdir -p "$SOURCE_DIR/pkg/app"
    echo "p" | tee "$SOURCE_DIR"/pkg/{app/own,app/user} > /dev/null
    mkdir -p "$TARGET_DIR/app"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    rm "$TARGET_DIR/app/user"
    echo "user" > "$TARGET_DIR/app/user"
    before="$(_snapshot)"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: '$TARGET_DIR/app/user' already exists"* ]]
    [[ "$output" == *"no changes made"* ]]
    [ "$(_snapshot)" = "$before" ]

    # The unstow phase skips the path, and does not count it as free.
    run "$STOW_SH" -n -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"~ skip $TARGET_DIR/app/user (not a link of pkg)"* ]]
    [[ "$output" == *"Conflict: '$TARGET_DIR/app/user' already exists"* ]]
    [ "$(_snapshot)" = "$before" ]
}

# A link of the user to the package root is no fold point of the package: it
# maps to no link path of its own, so an unstow leaves it.
@test "integration: unstow keeps a link of the user to the package root" {
    mkdir -p "$SOURCE_DIR/a/d"
    echo "f" > "$SOURCE_DIR/a/d/f"
    # Through the link, the link path of d/f shows the file f of the package.
    echo "top" > "$SOURCE_DIR/a/f"
    ln -s "$SOURCE_DIR/a" "$TARGET_DIR/d"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D a
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/d" ]
    [ "$(readlink "$TARGET_DIR/d")" = "$SOURCE_DIR/a" ]
    [ -f "$SOURCE_DIR/a/d/f" ]
}

# ============================================================
# File names with a newline
# ============================================================

@test "integration: names with a newline stow, restow and unstow" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/"$'dir\n1/sub\n' "$pkg/plain" "$TARGET_DIR/"$'dir\n1'
    echo "a" > "$pkg/"$'two\nlines'
    echo "b" > "$pkg/"$'trailing\n'
    echo "c" > "$pkg/"$'dir\n1/sub\n/f\n'
    echo "d" > "$pkg/plain/"$'\nleading'
    echo "user" > "$TARGET_DIR/"$'dir\n1/user'
    local before action
    before="$(_snapshot)"

    local -a flags
    for flags in "" --no-folding; do
        for action in -S -R -R; do
            run "$STOW_SH" -G --no-xdg ${flags:+"$flags"} -d "$SOURCE_DIR" -t "$TARGET_DIR" "$action" pkg
            [ "$status" -eq 0 ]
            [ "$(cat "$TARGET_DIR/"$'two\nlines')" = "a" ]
            [ "$(cat "$TARGET_DIR/"$'trailing\n')" = "b" ]
            [ "$(cat "$TARGET_DIR/"$'dir\n1/sub\n/f\n')" = "c" ]
            [ "$(cat "$TARGET_DIR/plain/"$'\nleading')" = "d" ]
            if [[ -z "$flags" ]]; then
                # Both a free path and a path next to a file of the user fold.
                [ -L "$TARGET_DIR/plain" ]
                [ -L "$TARGET_DIR/"$'dir\n1/sub\n' ]
            else
                [ -L "$TARGET_DIR/"$'dir\n1/sub\n/f\n' ]
            fi
        done
        # The report prints the name as it is.
        [[ "$output" == *"+ $TARGET_DIR/"$'two\nlines -> ../dotfiles/pkg/two\nlines'* ]]

        run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
        [ "$status" -eq 0 ]
        [ "$(_snapshot)" = "$before" ]
    done
}

@test "integration: a name with a newline conflicts with zero changes" {
    mkdir -p "$SOURCE_DIR/a" "$SOURCE_DIR/b"
    touch "$SOURCE_DIR/a/"$'x\ny' "$SOURCE_DIR/b/.rc" "$SOURCE_DIR/b/"$'x\ny'
    before="$(_snapshot)"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a b
    [ "$status" -eq 1 ]
    [[ "$output" == *"both '$SOURCE_DIR/a/"$'x\ny'"'"* ]]
    [ "$(_snapshot)" = "$before" ]
}

@test "integration: names with a newline work with annotations and --dotfiles" {
    local pkg="$SOURCE_DIR/pkg"
    mkdir -p "$pkg/"$'dot-d\n1##!no/dot-in\n' "$pkg/"$'skip\n##no'
    echo "a" > "$pkg/"$'dot-rc\n##!no'
    echo "b" > "$pkg/"$'dot-d\n1##!no/dot-in\n/f'
    echo "c" > "$pkg/"$'skip\n##no/f'
    echo "e" > "$pkg/"$'top\n##no'
    local before action
    before="$(_snapshot)"

    for action in -S -R; do
        run "$STOW_SH" -G --no-xdg --dotfiles -d "$SOURCE_DIR" -t "$TARGET_DIR" "$action" pkg
        [ "$status" -eq 0 ]
        [ "$(cat "$TARGET_DIR/"$'.rc\n')" = "a" ]
        [ "$(cat "$TARGET_DIR/"$'.d\n1/.in\n/f')" = "b" ]
        [ -L "$TARGET_DIR/"$'.d\n1/.in\n' ]
        [ ! -e "$TARGET_DIR/"$'skip\n' ]
        [ ! -e "$TARGET_DIR/"$'top\n' ]
    done

    run "$STOW_SH" -G --no-xdg --dotfiles -d "$SOURCE_DIR" -t "$TARGET_DIR" -D pkg
    [ "$status" -eq 0 ]
    [ "$(_snapshot)" = "$before" ]
}

@test "integration: names with a newline pass the .stowignore and git filters" {
    local pkg="$SOURCE_DIR/pkg"
    git -C "$TEST_DIR" init -q dotfiles
    mkdir -p "$pkg/"$'d\n1'
    touch "$pkg/"$'a\n.bak' "$pkg/"$'a\n.log' "$pkg/"$'a\n.txt' "$pkg/"$'d\n1/x.bak' "$pkg/"$'d\n1/y'
    echo '*.bak' > "$pkg/.stowignore"
    echo '*.log' > "$SOURCE_DIR/.gitignore"

    run "$STOW_SH" -g --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/"$'a\n.txt' ]
    [ -L "$TARGET_DIR/"$'d\n1/y' ]
    [ ! -e "$TARGET_DIR/"$'a\n.bak' ]
    [ ! -e "$TARGET_DIR/"$'a\n.log' ]
    [ ! -e "$TARGET_DIR/"$'d\n1/x.bak' ]
}

@test "integration: a stale fold point with newlines evicts the filtered file" {
    local pkg="$SOURCE_DIR/pkg" action
    for action in -S -R; do
        rm -rf "$SOURCE_DIR" "$TARGET_DIR"
        mkdir -p "$pkg/"$'app\n' "$TARGET_DIR"
        echo "conf" > "$pkg/"$'app\n/conf\n1'
        git -C "$TEST_DIR" init -q dotfiles
        git -C "$SOURCE_DIR" add -A
        "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
        [ -L "$TARGET_DIR/"$'app\n' ]
        echo "state" > "$TARGET_DIR/"$'app\n/sta\nte\n'
        printf '%s\n' 'sta*' > "$SOURCE_DIR/.gitignore"

        run "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "$action" pkg
        [ "$status" -eq 0 ]
        [ ! -L "$TARGET_DIR/"$'app\n' ]
        [ -L "$TARGET_DIR/"$'app\n/conf\n1' ]
        [ "$(cat "$TARGET_DIR/"$'app\n/conf\n1')" = "conf" ]
        [ ! -L "$TARGET_DIR/"$'app\n/sta\nte\n' ]
        [ "$(cat "$TARGET_DIR/"$'app\n/sta\nte\n')" = "state" ]
        [ ! -e "$pkg/"$'app\n/sta\nte\n' ]
    done

    # A tracked file with such a name blocks the eviction.
    rm -rf "$SOURCE_DIR" "$TARGET_DIR"
    mkdir -p "$pkg/"$'app\n' "$TARGET_DIR"
    touch "$pkg/"$'app\n/conf\n1' "$pkg/"$'app\n/tra\ncked'
    git -C "$TEST_DIR" init -q dotfiles
    git -C "$SOURCE_DIR" add -A
    "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S pkg
    run "$STOW_SH" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -I '*tra*' -S pkg
    [ "$status" -eq 1 ]
    [[ "$output" == *"git tracks it"* ]]
    [ -L "$TARGET_DIR/"$'app\n' ]
}

@test "integration: two packages share a directory with a newline in its name" {
    mkdir -p "$SOURCE_DIR/a/"$'d\n' "$SOURCE_DIR/b/"$'d\n'
    touch "$SOURCE_DIR/a/"$'d\n/a' "$SOURCE_DIR/b/"$'d\n/b'
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ -L "$TARGET_DIR/"$'d\n' ]

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    [ "$status" -eq 0 ]
    [ ! -L "$TARGET_DIR/"$'d\n' ]
    [ -L "$TARGET_DIR/"$'d\n/a' ]
    [ -L "$TARGET_DIR/"$'d\n/b' ]
}

@test "integration: source, target and package names can hold a newline" {
    local src="$TEST_DIR/"$'src\n' dst="$TEST_DIR/"$'dst\n'
    mkdir -p "$src/"$'pkg\n/.con\nfig\n/app' "$dst"
    touch "$src/"$'pkg\n/.con\nfig\n/app/f'

    # The package comes from the discovery, and the XDG directory is a barrier.
    XDG_CONFIG_HOME="$dst/"$'.con\nfig\n' run "$STOW_SH" -G -d "$src" -t "$dst"
    [ "$status" -eq 0 ]
    [ ! -L "$dst/"$'.con\nfig\n' ]
    [ -L "$dst/"$'.con\nfig\n/app' ]
    [ -f "$dst/"$'.con\nfig\n/app/f' ]

    cd "$src"
    run "$STOW_SH" -G --no-xdg -t "$dst" -D $'pkg\n'
    [ "$status" -eq 0 ]
    [ -z "$(ls -A "$dst")" ]
}

# ============================================================
# Sequence of the actions
# ============================================================

@test "integration: a restow takes the paths of a package that the run unstows" {
    local a="$SOURCE_DIR/a" b="$SOURCE_DIR/b" shape order
    local -a args
    for shape in file fold ignored; do
        for order in "-D a -R b" "-R b -D a" "-D a -R b -S c"; do
            rm -rf "$SOURCE_DIR" "$TARGET_DIR"
            mkdir -p "$a/d" "$b/d" "$SOURCE_DIR/c/d" "$TARGET_DIR"
            echo "c" > "$SOURCE_DIR/c/d/c"
            echo "a" > "$a/d/a"
            echo "b" > "$b/d/b"
            [[ "$shape" != file ]] || echo "b" | tee "$b/d/a" > /dev/null
            "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
            [ -L "$TARGET_DIR/d" ]
            # A split would hide this file, so only the unstow opens the path.
            [[ "$shape" != ignored ]] || { echo "x" > "$a/d/x"; echo "x" > "$a/.stowignore"; }

            read -r -a args <<< "$order"
            run "$STOW_SH" -n -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "${args[@]}"
            echo "$shape $order: $output"
            [ "$status" -eq 0 ]
            run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "${args[@]}"
            echo "$shape $order: $output"
            [ "$status" -eq 0 ]
            [ "$(cat "$TARGET_DIR/d/b")" = "b" ]
            [ -z "$(find -L "$TARGET_DIR" -type f -exec grep -l '^a$' {} +)" ]
            [[ "$order" != *c ]] || [ "$(cat "$TARGET_DIR/d/c")" = "c" ]
        done
    done
}

# ============================================================
# Packages below the first level of the source directory
# ============================================================

@test "integration: a later run shares a directory with a nested package" {
    local a="$SOURCE_DIR/sub/deep/a" flags force
    for flags in "" --dotfiles; do
        for force in "" --force; do
            rm -rf "$SOURCE_DIR" "$TARGET_DIR"
            mkdir -p "$a/dot-x##!no/d" "$SOURCE_DIR/b/dot-x/d" "$TARGET_DIR"
            echo "a" > "$a/dot-x##!no/d/a"
            echo "b" > "$SOURCE_DIR/b/dot-x/d/b"
            local -a base=("$STOW_SH" -G --no-xdg ${flags:+"$flags"} -d "$SOURCE_DIR" -t "$TARGET_DIR")
            local x="$TARGET_DIR/dot-x"
            [[ -z "$flags" ]] || x="$TARGET_DIR/.x"
            "${base[@]}" -S sub/deep/a
            [ -L "$x" ]

            run "${base[@]}" ${force:+"$force"} -S b
            echo "$output"
            [ "$status" -eq 0 ]
            [[ "$output" == *"unfold $x (shared fold point)"* ]]
            [ "$(cat "$x/d/a")" = "a" ]
            [ "$(cat "$x/d/b")" = "b" ]

            # Each package comes off alone.
            run "${base[@]}" -D b
            [ "$status" -eq 0 ]
            [ "$(cat "$x/d/a")" = "a" ]
            run "${base[@]}" -D sub/deep/a
            [ "$status" -eq 0 ]
            [ -z "$(ls -A "$TARGET_DIR")" ]
        done
    done
}

@test "integration: a nested package that is not neutral keeps its fold point" {
    mkdir -p "$SOURCE_DIR/sub/a/d" "$SOURCE_DIR/b/d"
    touch "$SOURCE_DIR/sub/a/d/"{f,x} "$SOURCE_DIR/b/d/b"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S sub/a
    echo "x" > "$SOURCE_DIR/sub/a/.stowignore"
    before="$(_snapshot)"

    local flag
    for flag in "" --force --adopt; do
        run "$STOW_SH" -G --no-xdg ${flag:+"$flag"} -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
        [ "$status" -eq 1 ]
        [[ "$output" == *"is a fold point of another package"*"stow that package in the same run"* ]]
        [ "$(_snapshot)" = "$before" ]
    done
}

@test "integration: a file of a nested package conflicts and stays on unstow" {
    mkdir -p "$SOURCE_DIR/sub/a" "$SOURCE_DIR/b"
    echo "a" > "$SOURCE_DIR/sub/a/rc"
    echo "b" > "$SOURCE_DIR/b/rc"
    "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S sub/a
    before="$(_snapshot)"

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    [ "$status" -eq 1 ]
    [ "$(_snapshot)" = "$before" ]

    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -D b
    [ "$status" -eq 0 ]
    [[ "$output" == *"~ skip $TARGET_DIR/rc (not a link of b)"* ]]
    [ "$(_snapshot)" = "$before" ]
}

@test "integration: a user symlink into the source stays a user symlink" {
    mkdir -p "$SOURCE_DIR/a/sub/x/d" "$SOURCE_DIR/b/d" "$SOURCE_DIR/b/e"
    touch "$SOURCE_DIR/a/sub/x/d/f" "$SOURCE_DIR/b/d/b" "$SOURCE_DIR/b/e/b"
    # Neither maps to its own link path in any directory of the source.
    ln -s "$SOURCE_DIR/a/sub/x" "$TARGET_DIR/d"
    ln -s "$SOURCE_DIR/a" "$TARGET_DIR/e"
    before="$(_snapshot)"
    run "$STOW_SH" -G --no-xdg --force -d "$SOURCE_DIR" -t "$TARGET_DIR" --no-folding -S b
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: '$TARGET_DIR/d' is a fold point"* ]]
    [[ "$output" == *"Conflict: '$TARGET_DIR/e' is a fold point"* ]]
    [ "$(_snapshot)" = "$before" ]

    # It maps in the subdirectory a/sub/x, which is content of a package of the run.
    rm "$TARGET_DIR"/{d,e}
    ln -s "$SOURCE_DIR/a/sub/x/d" "$TARGET_DIR/d"
    before="$(_snapshot)"
    run "$STOW_SH" -G --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a b
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: '$TARGET_DIR/d'"* ]]
    [ "$(_snapshot)" = "$before" ]
}

# ============================================================
# Fold points below a symlink of the user
# ============================================================

@test "integration: a split below a user symlink keeps what the package serves" {
    local before flag
    export XDG_CONFIG_HOME="$TARGET_DIR/.config"
    mkdir -p "$SOURCE_DIR/a/.config/d" "$SOURCE_DIR/b/.config/d" "$TEST_DIR/ext"
    touch "$SOURCE_DIR/a/.config/d/"{a,x} "$SOURCE_DIR/b/.config/d/b"
    ln -s ../ext "$TARGET_DIR/.config"
    "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
    [ -L "$TEST_DIR/ext/d" ]
    echo "x" > "$SOURCE_DIR/a/.stowignore"
    before="$(_snapshot)"

    for flag in "" --force --adopt; do
        run "$STOW_SH" -G ${flag:+"$flag"} -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
        [ "$status" -eq 1 ]
        [[ "$output" == *"stow that package in the same run to share the directory"* ]]
        [ "$(_snapshot)" = "$before" ]
    done
}

@test "integration: a tracked symlink below a user symlink keeps a working link" {
    local names
    export XDG_CONFIG_HOME="$TARGET_DIR/.config"
    mkdir -p "$SOURCE_DIR/a/.config/d" "$SOURCE_DIR/b/.config/d"
    git -C "$SOURCE_DIR" init -q
    echo "a" > "$SOURCE_DIR/a/.config/d/f"
    echo "b" > "$SOURCE_DIR/b/.config/d/b"
    ln -s f "$SOURCE_DIR/a/.config/d/lnk"
    git -C "$SOURCE_DIR" add -A

    for names in "a b" "b a"; do
        rm -rf "$TARGET_DIR" "$TEST_DIR/ext"
        mkdir -p "$TARGET_DIR" "$TEST_DIR/ext/deep"
        ln -s ../ext/deep "$TARGET_DIR/.config"
        "$STOW_SH" -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
        [ -L "$TEST_DIR/ext/deep/d" ]
        # shellcheck disable=SC2086
        run "$STOW_SH" -d "$SOURCE_DIR" -t "$TARGET_DIR" -S $names
        [ "$status" -eq 0 ]
        [ "$(readlink "$TARGET_DIR/.config/d/lnk")" = "../../../dotfiles/a/.config/d/lnk" ]
        [ "$(cat "$TARGET_DIR/.config/d/lnk")" = "a" ]
        [ "$(cat "$TARGET_DIR/.config/d/b")" = "b" ]
    done
}

@test "integration: a fold point with two paths through a user symlink splits in each order" {
    local names name
    export XDG_CONFIG_HOME="$TARGET_DIR/.config"
    mkdir -p "$SOURCE_DIR/a/.config/d" "$SOURCE_DIR/b/.config/d" "$SOURCE_DIR/c/cfg/d"
    echo "a" > "$SOURCE_DIR/a/.config/d/a"
    echo "b" > "$SOURCE_DIR/b/.config/d/b"
    echo "c" > "$SOURCE_DIR/c/cfg/d/c"

    for names in "b c" "c b" "a b c" "c b a"; do
        rm -rf "$TARGET_DIR"
        mkdir -p "$TARGET_DIR/cfg"
        ln -s cfg "$TARGET_DIR/.config"
        "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
        [ -L "$TARGET_DIR/cfg/d" ]
        # shellcheck disable=SC2086
        run "$STOW_SH" -G --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S $names
        echo "$names: $output"
        [ "$status" -eq 0 ]
        for name in a b c; do [ "$(cat "$TARGET_DIR/cfg/d/$name")" = "$name" ]; done
    done
}

@test "integration: two paths of one directory do not fold in one run" {
    local names state
    mkdir -p "$SOURCE_DIR/a/cfg/d" "$SOURCE_DIR/b/.config/d"
    echo "a" > "$SOURCE_DIR/a/cfg/d/a"
    echo "b" > "$SOURCE_DIR/b/.config/d/b"
    export XDG_CONFIG_HOME="$TARGET_DIR/.config"

    for state in fresh stowed; do
        for names in "a b" "b a" b; do
            [[ "$state" == stowed || "$names" != b ]] || continue
            rm -rf "$TARGET_DIR"
            mkdir -p "$TARGET_DIR/cfg"
            ln -s cfg "$TARGET_DIR/.config"
            [[ "$state" == fresh ]] || "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a
            # shellcheck disable=SC2086
            run "$STOW_SH" -G -d "$SOURCE_DIR" -t "$TARGET_DIR" -S $names
            echo "$state $names: $output"
            [ "$status" -eq 0 ]
            [ "$(readlink "$TARGET_DIR/cfg/d/a")" = "../../../dotfiles/a/cfg/d/a" ]
            [ "$(readlink "$TARGET_DIR/cfg/d/b")" = "../../../dotfiles/b/.config/d/b" ]
        done
    done
}

@test "integration: a fold point inside another package does not split" {
    local before
    # The user links ~/.config to a directory of package c, which holds a link
    # that has the form of a fold point of package a.
    mkdir -p "$SOURCE_DIR/a/.config/d" "$SOURCE_DIR/b/.config/d" "$SOURCE_DIR/c/x"
    touch "$SOURCE_DIR/a/.config/d/a" "$SOURCE_DIR/b/.config/d/b"
    ln -s ../../a/.config/d "$SOURCE_DIR/c/x/d"
    ln -s "$SOURCE_DIR/c/x" "$TARGET_DIR/.config"
    before="$(_snapshot)"

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S b
    [ "$status" -eq 1 ]
    [[ "$output" == *"Conflict: '$TARGET_DIR/.config/d' is a fold point"* ]]
    [ "$(_snapshot)" = "$before" ]
}

@test "integration: the pre-flight sees that an unstow empties a directory with two names" {
    local before
    mkdir -p "$SOURCE_DIR/a/.config" "$SOURCE_DIR/b/cfg" "$SOURCE_DIR/c/cfg" "$SOURCE_DIR/c/.config" "$TARGET_DIR/cfg"
    touch "$SOURCE_DIR/a/.config/f" "$SOURCE_DIR/b/cfg/g" "$SOURCE_DIR/c/.config/f" "$SOURCE_DIR/c/cfg/g"
    ln -s cfg "$TARGET_DIR/.config"
    before="$(_snapshot)"

    # The links exist only as claims of the pass.
    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -R c c
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"'$TARGET_DIR/.config' leads to '$TARGET_DIR/cfg', which this run removes"* ]]
    [ "$(_snapshot)" = "$before" ]

    "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" b
    before="$(_snapshot)"
    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -S a -D b
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"'$TARGET_DIR/.config' leads to '$TARGET_DIR/cfg', which this run removes"* ]]
    [ "$(_snapshot)" = "$before" ]
}

@test "integration: an unstow frees a path that another package gives a second name" {
    mkdir -p "$SOURCE_DIR/a/.config" "$SOURCE_DIR/b/cfg" "$TARGET_DIR/cfg"
    echo "a" > "$SOURCE_DIR/a/.config/f"
    echo "b" > "$SOURCE_DIR/b/cfg/f"
    touch "$TARGET_DIR/cfg/user"
    ln -s cfg "$TARGET_DIR/.config"
    "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" b

    run "$STOW_SH" -G --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -D b -S a
    echo "$output"
    [ "$status" -eq 0 ]
    [ "$(cat "$TARGET_DIR/cfg/f")" = a ]
}

@test "integration: the dry-run of a restow prints the lines of the real run after an unfold" {
    local planned
    git -C "$SOURCE_DIR" init -q
    mkdir -p "$SOURCE_DIR/pkg/cfg" "$SOURCE_DIR/pkg/e"
    touch "$SOURCE_DIR/pkg/cfg/f" "$SOURCE_DIR/pkg/e/f" "$SOURCE_DIR/pkg/cfg/file"
    ln -s file "$SOURCE_DIR/pkg/cfg/link"
    git -C "$SOURCE_DIR" add -A
    # The user links e to another directory of the package.
    ln -s ../dotfiles/pkg/cfg "$TARGET_DIR/e"

    run "$STOW_SH" -n --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    echo "$output"
    [ "$status" -eq 0 ]
    planned="$(sed -e 's/^? WOULD link /+ /' -e 's/^? WOULD /+ /' <<< "$output")"
    run "$STOW_SH" --no-xdg --no-folding -d "$SOURCE_DIR" -t "$TARGET_DIR" -R pkg
    echo "$output"
    [ "$status" -eq 0 ]
    [ "$output" = "$planned" ]
}

# ============================================================
# --defer and --override
# ============================================================

# Run stow.sh without XDG barriers, and without git if GIT_FLAG does not say -g.
_stow() {
    "$STOW_SH" "${GIT_FLAG:--G}" --no-xdg -d "$SOURCE_DIR" -t "$TARGET_DIR" "$@"
}

# Write a file for each path, with the package name as its content.
#
# Usage: _package name path ...
_package() {
    local name="$1" path
    shift
    for path in "$@"; do
        mkdir -p "$(dirname "$SOURCE_DIR/$name/$path")"
        echo "$name" > "$SOURCE_DIR/$name/$path"
    done
}

# Run stow.sh with -n and then for real. The dry-run must change nothing and
# print the lines of the real run. The lines of the real run stay in $output.
#
# Usage: _stow_predicted [args ...]
_stow_predicted() {
    local before planned
    before="$(_snapshot)"
    run _stow -n "$@"
    echo "$output"
    [ "$status" -eq 0 ]
    [ "$(_snapshot)" = "$before" ]
    planned="$(sed -e 's/^? WOULD link /+ /' -e 's/^? WOULD unlink /- /' -e 's/^? WOULD /+ /' <<< "$output")"

    run _stow "$@"
    echo "$output"
    [ "$status" -eq 0 ]
    [ "$output" = "$planned" ]
}

# Run stow.sh and expect a conflict that changes nothing, with and without -n.
#
# Usage: _stow_refused text [args ...]
_stow_refused() {
    local before text="$1" dry
    shift
    before="$(_snapshot)"
    for dry in -n ""; do
        run _stow $dry "$@"
        echo "$output"
        [ "$status" -eq 1 ]
        [[ "$output" == *"$text"* ]]
        [ "$(_snapshot)" = "$before" ]
    done
}

@test "integration: --defer keeps the link of another package" {
    _package bash .bashrc
    _package work .bashrc .vimrc
    _stow bash

    _stow_predicted --defer='\.bash' work
    [[ "$output" == *"~ skip $TARGET_DIR/.bashrc (deferred to package bash)"* ]]
    [ "$(cat "$TARGET_DIR/.bashrc")" = bash ]
    [ "$(cat "$TARGET_DIR/.vimrc")" = work ]

    # A second run finds nothing to do.
    _stow_predicted --defer='\.bash' work
    [ "$output" = "+ stow work (2 targets)
~ skip $TARGET_DIR/.bashrc (deferred to package bash)" ]

    # A deferred path belongs to its package for the rest of the run.
    _package third .bashrc
    _stow_predicted --defer='\.bash' work third
    [[ "$output" == *"+ stow third (1 targets)
~ skip $TARGET_DIR/.bashrc (deferred to package bash)"* ]]
}

@test "integration: --override replaces only the matching link of another package" {
    _package bash .bashrc .profile
    _package work .bashrc
    _stow bash

    _stow_predicted --override='\.bashrc' work
    [[ "$output" == *"+ override $TARGET_DIR/.bashrc (link of package bash)
+ $TARGET_DIR/.bashrc -> ../dotfiles/work/.bashrc"* ]]
    [ "$(cat "$TARGET_DIR/.bashrc")" = work ]
    [ "$(cat "$TARGET_DIR/.profile")" = bash ]
    [ "$(cat "$SOURCE_DIR/bash/.bashrc")" = bash ]
}

@test "integration: a link of another package without a match is a conflict" {
    _package bash .bashrc
    _package work .bashrc
    _stow bash

    local text="Conflict: '$TARGET_DIR/.bashrc' is a link of package bash (-> '../dotfiles/bash/.bashrc'); --defer keeps it, --override or --force replaces it"
    _stow_refused "$text" work
    _stow_refused "$text" --defer=bashrc --override=vim work
    [[ "$output" == *"For a link of another package, see --defer and --override."* ]]
}

@test "integration: --defer comes before --override and --force" {
    _package bash .bashrc
    _package work .bashrc
    _stow bash

    _stow_predicted --override='.*' --defer='.*' work
    [ "$(cat "$TARGET_DIR/.bashrc")" = bash ]
    _stow_predicted --force --defer='\.bashrc' work
    [ "$(cat "$TARGET_DIR/.bashrc")" = bash ]
}

@test "integration: --defer and --override decide between the packages of one run" {
    local name
    for name in a b c; do _package "$name" d/f "d/$name"; done
    _stow_refused "map to '$TARGET_DIR/d/f' (--defer or --override decides between packages)" a b

    _stow_predicted --defer=d/f a b c
    [ "$(cat "$TARGET_DIR/d/f")" = a ]
    for name in a b c; do [ "$(cat "$TARGET_DIR/d/$name")" = "$name" ]; done

    _stow -D a b c
    _stow_predicted --override=d/f a b c
    [ "$(cat "$TARGET_DIR/d/f")" = c ]
    for name in a b c; do [ "$(cat "$TARGET_DIR/d/$name")" = "$name" ]; done

    # The packages take the link in turn again, with the same result.
    local before
    before="$(_snapshot)"
    _stow_predicted --override=d/f a b c
    [ "$(_snapshot)" = "$before" ]
}

@test "integration: a fold point splits before --defer or --override decides on a file" {
    _package a d/f d/a
    _package b d/f d/b

    _stow a
    [ -L "$TARGET_DIR/d" ]
    _stow_predicted --override=d/f b
    [ "$(cat "$TARGET_DIR/d/f" "$TARGET_DIR/d/a" "$TARGET_DIR/d/b")" = "b
a
b" ]

    _stow -D a b
    _stow a
    [ -L "$TARGET_DIR/d" ]
    _stow_predicted --defer=d/f b
    [ "$(cat "$TARGET_DIR/d/f" "$TARGET_DIR/d/a" "$TARGET_DIR/d/b")" = "a
a
b" ]
}

@test "integration: a refused split stays a conflict with --defer and --override" {
    _package a d/f
    _package b d/f
    ln -s f "$SOURCE_DIR/a/d/link"
    _stow a

    _stow_refused "is a fold point of another package" --override='.*' b
    _stow_refused "is a fold point of another package" --defer='.*' b
}

@test "integration: --defer and --override decide between a file and a directory" {
    _package file x
    _package dir x/f

    _stow dir
    _stow_predicted --defer=x file
    [ "$(cat "$TARGET_DIR/x/f")" = dir ]
    _stow_predicted --override=x file
    [ "$(cat "$TARGET_DIR/x")" = file ]
    _stow_predicted --defer=x dir
    [ "$(cat "$TARGET_DIR/x")" = file ]
    _stow_predicted --override=x dir
    [ "$(cat "$TARGET_DIR/x/f")" = dir ]

    # The same in one run.
    _stow -D dir
    _stow_predicted --override=x dir file
    [ "$(cat "$TARGET_DIR/x")" = file ]
    _stow -D file
    _stow_predicted --override=x file dir
    [ "$(cat "$TARGET_DIR/x/f")" = dir ]
}

@test "integration: a path below or above a link of another package stays a conflict" {
    _package a x
    _package b x/f
    _stow a
    _stow_refused "'$TARGET_DIR/x' is not a directory" --no-folding --override='.*' b
    _stow_refused "'$TARGET_DIR/x' is not a directory" --no-folding --defer='.*' b

    _stow -D a
    _stow_refused "below the path '$TARGET_DIR/x'" --no-folding --override='.*' a b
    _stow_refused "holds other links of this run" --no-folding --override='.*' b a
}

@test "integration: --defer and --override leave a path that no package owns" {
    _package a .rc
    _package tools/vim .rc
    local option
    for option in --defer --override; do
        rm -f "$TARGET_DIR/.rc"
        echo "user" > "$TARGET_DIR/.rc"
        _stow_refused "'$TARGET_DIR/.rc' already exists" "$option=.*" a

        rm "$TARGET_DIR/.rc"
        ln -s elsewhere "$TARGET_DIR/.rc"
        _stow_refused "is a symlink to 'elsewhere' (use --force to replace it)" "$option=.*" a

        # Nothing shows that the nested directory is a package.
        ln -sfn ../dotfiles/tools/vim/.rc "$TARGET_DIR/.rc"
        _stow_refused "is a symlink to '../dotfiles/tools/vim/.rc'" "$option=.*" a

        # A hidden directory is no package either.
        ln -sfn ../dotfiles/.git/.rc "$TARGET_DIR/.rc"
        _stow_refused "is a symlink to '../dotfiles/.git/.rc'" "$option=.*" a
    done

    # The run names the package.
    ln -sfn ../dotfiles/tools/vim/.rc "$TARGET_DIR/.rc"
    _stow_predicted --override=.rc -S tools/vim a
    [ "$(cat "$TARGET_DIR/.rc")" = a ]
}

@test "integration: --override does not replace a file that the run evicts" {
    git -C "$SOURCE_DIR" init -q
    _package a d/f
    _package b d/state
    git -C "$SOURCE_DIR" add -A
    _stow a
    echo "application" > "$TARGET_DIR/d/state"
    echo "/a/d/state" > "$SOURCE_DIR/.gitignore"
    GIT_FLAG=-g _stow_refused "'$SOURCE_DIR/b/d/state' map to '$TARGET_DIR/d/state'" --override='.*' a b
}

@test "integration: two true variants stay a conflict with --override" {
    _package a 'rc##os.linux' 'rc##!no'
    [ "$(uname -s)" = Linux ] || skip "needs Linux"
    _stow_refused "map to '$TARGET_DIR/rc'" --override='.*' a
    _package b rc
    _stow b
    _stow_refused "map to '$TARGET_DIR/rc'" --override='.*' a
}

@test "integration: --defer and --override match the translated name" {
    _package a dot-bashrc
    _package b 'dot-bashrc##!no'
    _stow --dotfiles a
    _stow_refused "is a link of package a" --dotfiles --override=dot- b
    _stow_predicted --dotfiles --override='\.bashrc$' b
    [ "$(cat "$TARGET_DIR/.bashrc")" = b ]
    # The other package sees a link to a variant of its own name.
    _stow_predicted --dotfiles --override='\.bashrc$' a
    [ "$(cat "$TARGET_DIR/.bashrc")" = a ]
}

@test "integration: --defer and --override work below a symlink of the user" {
    local place
    _package a .config/app/rc
    _package b .config/app/rc
    for place in "$TARGET_DIR/cfg" "$TEST_DIR/elsewhere"; do
        mkdir -p "$place"
        ln -sfn "$place" "$TARGET_DIR/.config"
        _stow --no-folding a
        _stow_predicted --no-folding --defer=.config/app b
        [ "$(cat "$place/app/rc")" = a ]
        _stow_predicted --no-folding --override=.config/app b
        [ "$(cat "$place/app/rc")" = b ]
        [ -L "$TARGET_DIR/.config" ]
        _stow -D b
    done
}

@test "integration: --override follows a path that has two names" {
    _package a .config/x
    _package b cfg/x
    mkdir "$TARGET_DIR/cfg"
    # The file keeps the directory at the unstow.
    echo "user" > "$TARGET_DIR/cfg/user"
    ln -s cfg "$TARGET_DIR/.config"
    _stow --no-folding b

    # Package a takes the link of b, and b takes it back under its own name.
    _stow_predicted --no-folding --override='.*' a b
    [ "$(cat "$TARGET_DIR/cfg/x")" = b ]
    # The unstow frees the path under the other name.
    _stow_predicted --no-folding --defer='.*' -D b -S a
    [ "$(cat "$TARGET_DIR/cfg/x")" = a ]
    # A restow meets the link that the run made under the other name.
    _stow -D --no-folding a
    _stow_predicted --no-folding --defer='.*' -R b a
    [[ "$output" == *"~ skip $TARGET_DIR/.config/x (deferred to package b)" ]]
    [ "$(cat "$TARGET_DIR/cfg/x")" = b ]
}

@test "integration: --adopt and --override in one run" {
    _package a rc
    _package b rc
    echo "user" > "$TARGET_DIR/rc"
    run _stow --adopt --override=rc a b
    echo "$output"
    [ "$status" -eq 0 ]
    [ "$(cat "$SOURCE_DIR/a/rc")" = user ]
    [ "$(cat "$TARGET_DIR/rc")" = b ]
}

@test "integration: the next runs after an override" {
    _package loser rc
    _package winner rc
    _stow loser
    _stow --override=rc winner

    _stow_predicted -R winner
    [ "$(cat "$TARGET_DIR/rc")" = winner ]
    _stow_refused "is a link of package winner" -R loser
    _stow_predicted -R --defer=rc loser
    [ "$output" = "+ restow loser (1 targets)
~ skip $TARGET_DIR/rc (not a link of loser)
~ skip $TARGET_DIR/rc (deferred to package winner)" ]
    _stow_predicted -D loser
    [[ "$output" == *"~ skip $TARGET_DIR/rc (not a link of loser)"* ]]
    [ "$(cat "$TARGET_DIR/rc")" = winner ]
    _stow_predicted -R --override=rc loser
    [ "$(cat "$TARGET_DIR/rc")" = loser ]

    # An unstow ignores the options and restores no link.
    _stow_predicted -D --override=rc --defer=rc loser
    [ ! -L "$TARGET_DIR/rc" ]
}

@test "integration: --override follows the run order" {
    _package a rc
    _package b rc
    _stow_predicted -R a b --override=rc
    [ "$(cat "$TARGET_DIR/rc")" = b ]
    # A restow comes before a stow, so package a is last.
    _stow_predicted --override=rc -S a -R b
    [ "$(cat "$TARGET_DIR/rc")" = a ]
}

@test "integration: a conflict elsewhere cancels a planned override" {
    _package a rc
    _package b rc other
    _stow a
    echo "user" > "$TARGET_DIR/other"
    _stow_refused "'$TARGET_DIR/other' already exists" --override=rc b
}

@test "integration: --override needs write permission in the directory of the link" {
    _package a d/rc
    _package b d/rc
    _stow --no-folding a
    chmod a-w "$TARGET_DIR/d"
    [ ! -w "$TARGET_DIR/d" ] || skip "root can write to each directory"
    run _stow --no-folding --override=d b
    chmod u+w "$TARGET_DIR/d"
    [ "$status" -eq 1 ]
    [[ "$output" == *"no permission to change the entries of '$TARGET_DIR/d'"* ]]
    [ "$(cat "$TARGET_DIR/d/rc")" = a ]
}

@test "integration: a restow does not unfold a fold point that an override replaced" {
    git -C "$SOURCE_DIR" init -q
    _package a x
    _package b x/f
    _stow b
    [ -L "$TARGET_DIR/x" ]
    # The filter removes the only file of the folded directory.
    echo "f" > "$SOURCE_DIR/.gitignore"
    GIT_FLAG=-g _stow_predicted --override=x -R a b
    [[ "$output" != *unfold* ]]
    [ "$(cat "$TARGET_DIR/x")" = a ]
    [ -f "$SOURCE_DIR/b/x/f" ]
}

# ============================================================
# .stowrc
# ============================================================

# Write the .stowrc file of the source directory, one line for each argument. HOME
# is the target directory.
_stowrc() {
    printf '%s\n' "$@" > "$SOURCE_DIR/.stowrc"
    export HOME="$TARGET_DIR"
    unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_BIN_HOME XDG_RUNTIME_DIR
}

@test "integration: .stowrc gives the target and the options of a run" {
    _package a dot-config/app/rc
    _stowrc "# my options" "--target ~" --dotfiles --no-git
    "$STOW_SH" -d "$SOURCE_DIR" a 2> "$TEST_DIR/log"
    [ ! -s "$TEST_DIR/log" ]
    [ -L "$TARGET_DIR/.config" ]
    [ "$(cat "$TARGET_DIR/.config/app/rc")" = a ]

    # The other actions use the same options.
    run "$STOW_SH" -d "$SOURCE_DIR" -L
    [ "$output" = "folded"$'\t'"a"$'\t'"$(cd "$TARGET_DIR" && pwd -P)/.config/app/rc"$'\t'"via $(cd "$TARGET_DIR" && pwd -P)/.config" ]
    "$STOW_SH" -d "$SOURCE_DIR" -D a
    [ ! -L "$TARGET_DIR/.config" ]
}

@test "integration: .stowrc is read from each spelling of the source directory" {
    local -a spellings=("-d dotfiles" "-ddotfiles" "-Gd dotfiles" "--dir dotfiles" "--dir=dotfiles" "-d home -d dotfiles")
    local spelling
    _package a f
    _stowrc "--target=~" -G
    cd "$TEST_DIR"
    for spelling in "${spellings[@]}"; do
        # shellcheck disable=SC2086
        "$STOW_SH" $spelling a
        [ -L "$TARGET_DIR/f" ]
        rm "$TARGET_DIR/f"
    done
    cd "$SOURCE_DIR"
    "$STOW_SH" a
    [ -L "$TARGET_DIR/f" ]
}

@test "integration: .stowrc is read only from the source directory" {
    local dir
    _package a f
    _package tools/b g
    _stowrc
    rm "$SOURCE_DIR/.stowrc"
    mkdir "$TEST_DIR/cwd"
    for dir in "$HOME" "$TEST_DIR" "$SOURCE_DIR/a" "$SOURCE_DIR/tools" "$TEST_DIR/cwd"; do
        echo --bogus > "$dir/.stowrc"
    done
    cd "$TEST_DIR/cwd"
    # That of package a is content, and it is a file of the user at the target.
    _stow --ignore='^\.stowrc$' a tools/b
    [ -L "$TARGET_DIR/f" ]
    [ -L "$TARGET_DIR/g" ]
}

@test "integration: a source directory with a newline has a .stowrc" {
    local dir="$TEST_DIR/new"$'\n'
    mkdir -p "$dir/a"
    echo a > "$dir/a/f"
    _stowrc
    printf '%s\n' "--target ~" -G > "$dir/.stowrc"
    "$STOW_SH" -d "$dir" a
    [ "$(cat "$TARGET_DIR/f")" = a ]
}

@test "integration: a relative target of .stowrc does not depend on the current directory" {
    _package a f
    _stowrc "--target ../home" -G
    (cd / && "$STOW_SH" -d "$SOURCE_DIR" a)
    [ -L "$TARGET_DIR/f" ]
    # A variable is a name, so the target is a path in the source directory.
    mkdir "$SOURCE_DIR/\$HOME"
    _stowrc '--target $HOME' -G
    run "$STOW_SH" -d "$SOURCE_DIR" a
    [ "$status" -eq 1 ]
    [[ "$output" == *"is inside the source or package directory"* ]]
}

@test "integration: an option that .stowrc cannot hold stops the run before a change" {
    local line
    _package a f
    echo "user" > "$TARGET_DIR/f"
    for line in --force -f -vf -nf --adopt "-S a" -D -vD "-R a" -d/ "-d /" "--dir=/" -- --bogus a; do
        _stowrc "" "$line"
        _stow_refused "$SOURCE_DIR/.stowrc:2: " a
    done
    [ "$(cat "$TARGET_DIR/f")" = user ]
}

@test "integration: nothing in .stowrc is executed" {
    local line
    _package a f
    cd "$TEST_DIR"
    for line in '--target=$(touch marker)' '--target=`touch marker`' '--ignore=$(touch marker)' \
        '--ignore-glob x[$(touch marker)]' '--defer=a[$(touch marker)]' '--verbose=x[$(touch marker)]' \
        '--color=$(touch marker)' '$(touch marker)' '-v; touch marker' '--$(touch marker)' \
        '--dotfiles | touch marker'; do
        _stowrc "$line"
        run "$STOW_SH" -G -vvv -n -d "$SOURCE_DIR" a
        [ -z "$(find "$TEST_DIR" -name '*marker*')" ]
    done
}

@test "integration: --no-stowrc ignores the file" {
    _package a f
    _stowrc --bogus
    _stow_refused ".stowrc:1: Unknown option: --bogus" a
    _stow_predicted --no-stowrc a
    [ -L "$TARGET_DIR/f" ]
}

@test "integration: -v names the options of .stowrc, and -n shows the target" {
    _package a f
    _stowrc "--target ~" "# comment" -G
    "$STOW_SH" -n -v -d "$SOURCE_DIR" a 2> "$TEST_DIR/log" | grep -F "? WOULD link $TARGET_DIR/f -> "
    [ "$(grep -F .stowrc "$TEST_DIR/log")" = "[DEB] Default options of '$SOURCE_DIR/.stowrc': --target ~, -G" ]
    "$STOW_SH" -n -d "$SOURCE_DIR" a 2> "$TEST_DIR/log" | grep -F "? WOULD link $TARGET_DIR/f -> "
    [ ! -s "$TEST_DIR/log" ]
}

@test "integration: .stowrc of a package is content, as each other file" {
    _package a .stowrc f sub/.stowrc sub/g
    _stow_predicted a
    [ -L "$TARGET_DIR/.stowrc" ]
    [ -L "$TARGET_DIR/f" ]
    [ -L "$TARGET_DIR/sub" ]
    [ -f "$TARGET_DIR/sub/.stowrc" ]
    run _stow -L a
    [ "$status" -eq 0 ]
    [[ "$output" == *$'linked\ta\t'"$TARGET_DIR/.stowrc"* ]]
}

@test "integration: .stowrc is not stowed in self-stow mode" {
    echo x > "$SOURCE_DIR/f"
    _stowrc -G "--target ~"
    cd "$SOURCE_DIR"
    run "$STOW_SH"
    [ "$status" -eq 0 ]
    [ -L "$TARGET_DIR/f" ]
    [ ! -e "$TARGET_DIR/.stowrc" ]
}

@test "integration: --defer in .stowrc applies to each restow" {
    _package a rc
    _package b rc
    _stow a
    _stow --override=rc b
    _stow_refused "link" -R a
    _stowrc --defer=rc
    _stow_predicted -R a
    [ "$(cat "$TARGET_DIR/rc")" = b ]
}

@test "integration: the bundle reads .stowrc" {
    local bundle="$BATS_TEST_TMPDIR/stow.sh"
    "$BATS_TEST_DIRNAME/../scripts/bundle.sh" "$bundle"
    _package a f
    _stowrc "--target ~" -G
    "$bundle" -d "$SOURCE_DIR" a
    [ -L "$TARGET_DIR/f" ]
    _stowrc --force
    run "$bundle" -d "$SOURCE_DIR" a
    [ "$status" -eq 1 ]
    [ "$output" = "[ERR] $SOURCE_DIR/.stowrc:1: Option --force is not allowed in this file" ]
}

@test "integration: .stowrc sends no control sequence to the terminal" {
    _package a f
    local line
    for line in $'--target /x/no\033]0;t\a/y' $'-I \033[31m' $'--verbose=3\r\033'; do
        _stowrc -G "$line"
        _stow_refused "A control character is not permitted" a
        [[ "$output" != *$'\033'* ]]
    done
    _stowrc $'-G\t' $'--target\t~'
    _stow_predicted a
}

@test "integration: --override of a fold point names the place of its files" {
    _package a d/x
    _package b d
    _stow a
    echo state > "$TARGET_DIR/d/state"
    run _stow -n --override=d b
    [ "$status" -eq 0 ]
    [[ "$output" == *"Its files stay in the package at '$SOURCE_DIR/a/d'"* ]]
    run _stow --override=d b
    [ "$status" -eq 0 ]
    [ "$(grep -c "Its files stay in the package at '$SOURCE_DIR/a/d'" <<< "$output")" -eq 1 ]
    [ "$(cat "$SOURCE_DIR/a/d/state")" = state ]
}

@test "integration: a variant for each host, and no file for another user" {
    local host
    host="$(uname -n)"
    _package a "rc##host.$host" "rc##!host.$host" "key##user.no-such-user" "bin##arch.no-such-arch"
    _stow_predicted a
    [ "$(readlink "$TARGET_DIR/rc")" = "../dotfiles/a/rc##host.$host" ]
    [ ! -e "$TARGET_DIR/key" ]
    [ ! -e "$TARGET_DIR/bin" ]
}
