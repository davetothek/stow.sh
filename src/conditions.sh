# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# conditions.sh — annotation parsing, condition evaluation, and plugin loading
#
# Paths can be annotated with conditions using the ## delimiter:
#   file##os.linux          → deploy only on Linux
#   file##shell.bash        → deploy only if default shell is bash
#   file##!docker           → deploy only if NOT in a Docker container
#   file##os.linux,exe.nvim → deploy only on Linux AND if nvim is in PATH
#
# Condition predicates are loaded as plugins. Each plugin defines one or more
# functions following the naming convention: stow_sh::condition::<type>()
#
# Loading order:
#   1. Built-in conditions from conditions.d/*.sh (shipped with stow.sh)
#      Searched in: $STOW_ROOT/conditions.d/ (dev), then
#                   $XDG_DATA_HOME/stow.sh/conditions.d/ (installed)
#   2. User conditions from $XDG_CONFIG_HOME/stow.sh/conditions/*.sh
#
# User plugins can override built-ins by defining the same function name.
#
# Depends on: log.sh

# --- Plugin Loading ---

# Source all *.sh files from a directory.
#
# Usage: stow_sh::__load_conditions_from /path/to/dir
stow_sh::__load_conditions_from() {
    local dir="$1"

    if [[ ! -d "$dir" ]]; then
        stow_sh::log debug 2 "Condition directory not found: '$dir'"
        return 0
    fi

    local plugin
    for plugin in "$dir"/*.sh; do
        [[ -f "$plugin" ]] || continue
        stow_sh::log debug 2 "Loading condition plugin: $plugin"
        # shellcheck source=/dev/null
        source "$plugin"
    done
}

# Load all condition plugins: built-ins first, then user overrides.
#
# Call this once during startup (after log.sh is sourced).
#
# Usage: stow_sh::load_condition_plugins
stow_sh::load_condition_plugins() {
    local builtin_loaded=false

    # 1. Built-ins: try STOW_ROOT first (running from checkout)
    if [[ -n "${STOW_ROOT:-}" && -d "$STOW_ROOT/conditions.d" ]]; then
        stow_sh::log debug 2 "Loading built-in conditions from STOW_ROOT"
        stow_sh::__load_conditions_from "$STOW_ROOT/conditions.d"
        builtin_loaded=true
    fi

    # 2. Built-ins: fall back to XDG_DATA_HOME (installed)
    if [[ "$builtin_loaded" == false ]]; then
        local data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/stow.sh/conditions.d"
        stow_sh::log debug 2 "Loading built-in conditions from XDG_DATA_HOME"
        stow_sh::__load_conditions_from "$data_dir"
    fi

    # 3. User plugins from XDG_CONFIG_HOME (always loaded, can override built-ins)
    local user_dir="${XDG_CONFIG_HOME:-$HOME/.config}/stow.sh/conditions"
    stow_sh::__load_conditions_from "$user_dir"
}

# --- Annotation Parsing ---

# Check if a path segment contains a ## annotation.
#
# Usage: stow_sh::has_annotation "file##os.linux"
# Returns: 0 if annotated, 1 otherwise
stow_sh::has_annotation() {
    [[ "$1" == *"##"* ]]
}

# Check if any path in a list has a ## annotation in any segment.
#
# Usage: stow_sh::any_has_annotation path1 path2 ...
# Returns: 0 if any path is annotated, 1 otherwise
stow_sh::any_has_annotation() {
    local path
    for path in "$@"; do
        if [[ "$path" == *"##"* ]]; then
            return 0
        fi
    done
    return 1
}

# Extract the condition string from an annotated path segment.
#
# The LAST ## in the basename is used (handles nested dirs).
#
# Usage: stow_sh::extract_conditions "file##os.linux,shell.bash"
# Output: "os.linux,shell.bash"
stow_sh::extract_conditions() {
    local path="$1"
    local basename="${path##*/}"
    if [[ "$basename" == *"##"* ]]; then
        printf '%s\n' "${basename##*##}"
    fi
}

# Var-returning core for sanitize_path: sets _stow_sh_sanitized.
#
# Avoids the subshell fork of $(sanitize_path ...) in per-target hot loops.
#
# Usage: stow_sh::__sanitize_path_var "foo##os.linux/bar##wm.sway"
#        echo "$_stow_sh_sanitized"
stow_sh::__sanitize_path_var() {
    local rest="${1%/}/"
    local sanitized=""
    local token

    while [[ -n "$rest" ]]; do
        token="${rest%%/*}"
        rest="${rest#*/}"
        sanitized+="${token%%##*}/"
    done
    _stow_sh_sanitized="${sanitized%/}"
}

# Strip ## annotations from every segment of a full path.
#
# Usage: stow_sh::sanitize_path "foo##os.linux/bar##wm.sway"
# Output: "foo/bar"
stow_sh::sanitize_path() {
    stow_sh::__sanitize_path_var "$1"
    stow_sh::log debug 3 "Sanitized '$1' → '$_stow_sh_sanitized'"
    printf '%s\n' "$_stow_sh_sanitized"
}

# --- Condition Evaluation ---

# Join the words of a condition with dots. __eval_condition_string splits the text
# after the type at each dot, and a name such as "host.example.com" has dots.
#
# Usage: stow_sh::__join_words "$@"
# Sets: REPLY
stow_sh::__join_words() {
    local IFS=.
    REPLY="$*"
}

# Evaluate a single condition string (comma-separated conditions from one
# ## annotation). Each condition is looked up as a plugin function and called.
# Negation (!) inverts the expected result.
#
# Usage: stow_sh::__eval_condition_string "os.linux,!docker" "context_label"
# Returns: 0 if all conditions pass, 1 otherwise
stow_sh::__eval_condition_string() {
    local condition_string="$1"
    local context="$2"

    if [[ -z "$condition_string" ]]; then
        return 0
    fi

    local rest="${condition_string%,}," args
    local condition expected func cond_type
    local -a cond_args
    while [[ -n "$rest" ]]; do
        condition="${rest%%,*}"
        rest="${rest#*,}"
        expected=0
        if [[ "$condition" == !* ]]; then
            condition="${condition:1}"
            expected=1
        fi

        args="${condition%.}."
        cond_type="${args%%.*}"
        args="${args#*.}"
        cond_args=()
        while [[ -n "$args" ]]; do
            cond_args+=("${args%%.*}")
            args="${args#*.}"
        done
        func="stow_sh::condition::${cond_type}"

        if ! declare -f "$func" > /dev/null 2>&1; then
            stow_sh::log warn "Unknown condition type: '$cond_type' in '$context'"
            return 1
        fi

        "$func" "${cond_args[@]}"
        local result=$?

        if [[ "$result" -ne "$expected" ]]; then
            stow_sh::log debug 2 "Condition '${condition}' not met for '$context'"
            return 1
        else
            stow_sh::log debug 2 "Condition '${condition}' met for '$context'"
        fi
    done
    return 0
}

# Evaluate all conditions on a candidate path.
#
# Checks ## annotations on EVERY path segment, not just the basename.
# If any segment's conditions fail, the entire path is skipped. This
# enables directory-level propagation: a dir##no/ causes all files
# inside to be skipped.
#
# Usage: stow_sh::check_conditions "dir##no/file##os.linux"
# Returns: 0 if all conditions pass (file should be deployed), 1 otherwise
stow_sh::check_conditions() {
    local candidate="$1"

    if ! stow_sh::has_annotation "$candidate"; then
        return 0
    fi

    # Check conditions on each path segment
    local rest="$candidate/" segment
    while [[ -n "$rest" ]]; do
        segment="${rest%%/*}"
        rest="${rest#*/}"
        if [[ "$segment" == *"##"* ]]; then
            local cond_str="${segment##*##}"
            if ! stow_sh::__eval_condition_string "$cond_str" "$candidate"; then
                return 1
            fi
        fi
    done
    return 0
}
