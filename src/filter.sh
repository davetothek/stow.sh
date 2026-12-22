# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# filter.sh — path filtering engine
#
# Filters candidate paths through up to four layers, in this order:
#   1. Stowignore: patterns from .stowignore file(s) in the package
#   2. Git-aware: batch git check-ignore via --stdin (single fork). Also
#      excludes git's own bookkeeping — .git/ and the root .gitignore.
#   3. Regex: user-supplied -i patterns matched against relative paths
#   4. Glob: user-supplied -I patterns matched against relative paths
#
# Reads paths from stdin (one per line) and writes survivors to stdout.
#
# Depends on: log.sh, args.sh (state variables _stow_sh_ignore,
#             _stow_sh_ignore_glob, _stow_sh_git_mode)

shopt -s globstar extglob 2> /dev/null  # enable ** and extglob support

# The -i/-I pattern arrays belong to args.sh; default them for standalone use.
# A plain assignment keeps them global when a function sources this file.
[[ -v _stow_sh_ignore ]] || _stow_sh_ignore=()
[[ -v _stow_sh_ignore_glob ]] || _stow_sh_ignore_glob=()

: "${_stow_sh_git_mode:=false}"

# Stowignore glob patterns loaded from .stowignore files.
# The .stowignore file itself is always excluded.
declare -a _stow_sh_stowignore_glob=()

# Load ignore patterns from a .stowignore file.
#
# The file uses glob patterns, one per line. Blank lines and lines
# starting with # are skipped. The .stowignore file itself is always
# excluded from stow.
#
# Appends to the loaded patterns. Call stow_sh::reset_stowignore first to hold
# the patterns of a single package.
#
# Usage: stow_sh::load_stowignore /path/to/.stowignore
stow_sh::load_stowignore() {
    local file="$1"
    [[ -f "$file" ]] || return 0

    stow_sh::log debug 2 "Loading .stowignore from '$file'"
    local line
    while IFS= read -r line || [[ -n "$line" ]]; do
        # Strip leading/trailing whitespace
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        # Skip blank lines and comments
        [[ -z "$line" || "$line" == \#* ]] && continue
        _stow_sh_stowignore_glob+=("$line")
        stow_sh::log debug 2 "  pattern: $line"
    done < "$file"
}

# Reset stowignore patterns (called between packages).
#
# Usage: stow_sh::reset_stowignore
stow_sh::reset_stowignore() {
    _stow_sh_stowignore_glob=()
}

# Check if a path matches any .stowignore glob pattern.
#
# Also always excludes .stowignore itself.
#
# Matching rules: a pattern is checked against the path and every ancestor
# directory, so ".github" excludes ".github/CODEOWNERS" and "src/lib" excludes
# "src/lib/foo.sh". The shape of the pattern decides what it can match:
#   - Leading '/' and no other '/' (/AGENTS.md, /*.md, /build): anchored to
#     the package root (like .gitignore), so it matches only the root-level
#     entry — a root file, or the first directory of the path.
#   - Any other '/' (src/lib, /src/lib): anchored to the package root, matched
#     against the full relative path and ancestor paths.
#   - No '/' (Makefile, *.bak): matches anywhere — full paths and basenames.
#
# Usage: stow_sh::match_stowignore path
# Returns: 0 if matched (should ignore), 1 otherwise
stow_sh::match_stowignore() {
    local path="$1"

    # Always exclude the .stowignore file itself
    if [[ "${path##*/}" == ".stowignore" ]]; then
        return 0
    fi

    local pattern shape candidate
    for pattern in "${_stow_sh_stowignore_glob[@]}"; do
        if [[ "$pattern" == /* ]]; then
            pattern="${pattern#/}"
            shape=root
            [[ "$pattern" == */* ]] && shape=path
        elif [[ "$pattern" == */* ]]; then
            shape=path
        else
            shape=name
        fi

        # Walk the path, then each ancestor: "a/b/c", "a/b", "a".
        candidate="$path"
        while [[ -n "$candidate" ]]; do
            # SC2053: stowignore entries are globs, so the unquoted right-hand
            # sides are intentional.
            # shellcheck disable=SC2053
            case "$shape" in
                root) [[ "$candidate" != */* && "$candidate" == $pattern ]] && return 0 ;;
                path) [[ "$candidate" == $pattern ]] && return 0 ;;
                name) [[ "$candidate" == $pattern || "${candidate##*/}" == $pattern ]] && return 0 ;;
            esac
            [[ "$candidate" == */* ]] || break
            candidate="${candidate%/*}"
        done
    done
    return 1
}

# Check whether a single path should be ignored by git rules.
#
# Uses `git check-ignore --verbose` to distinguish between matched ignore
# rules and negation patterns (lines starting with !). The .git/ directory
# and the package-root .gitignore are always ignored.
#
# Note: this forks a subprocess per call — use __build_git_ignored_set for
# bulk filtering. Kept as a public function for testability.
#
# Usage: stow_sh::git_should_ignore relpath path
# Returns: 0 if ignored, 1 if kept
stow_sh::git_should_ignore() {
    local relpath="$1"
    local path="$2"
    local check_path output last_line

    # Always ignore .git/ directory explicitly
    if [[ "$path" == ".git" || "$path" == .git/* ]]; then
        return 0
    fi

    # The package-root .gitignore is the repository's own bookkeeping, not
    # payload. git never reports it as ignored (it is normally tracked), so
    # without this it would be stowed as ~/.gitignore.
    #
    # Root only: a nested .gitignore is content belonging to whatever subtree
    # ships it (a vendored tree, a project template) and still deploys. And
    # matched on the source name, so a --dotfiles `dot-gitignore` is untouched.
    if [[ "$path" == ".gitignore" ]]; then
        return 0
    fi

    if [[ "$relpath" == "." ]]; then
        check_path="$path"
    else
        check_path="$relpath/$path"
    fi

    local rc=0
    output=$(git check-ignore --verbose "$check_path" 2> /dev/null) || rc=$?

    if [[ $rc -eq 0 ]]; then
        last_line=$(tail -n1 <<< "$output")
        if [[ "$last_line" =~ ^.*:[0-9]+:!.*$ ]]; then
            return 1  # explicitly re-included via negation pattern
        else
            return 0  # matched an ignore rule
        fi
    elif [[ $rc -eq 1 ]]; then
        return 1  # not ignored
    else
        return 1  # unknown failure — default to keeping the path
    fi
}

# Build a set of git-ignored paths using a single batched call.
#
# Pipes all paths through `git check-ignore -n --verbose --stdin` and
# parses the output to determine which paths are ignored. Negation
# patterns (lines starting with !) are handled correctly.
#
# Usage: stow_sh::__build_git_ignored_set paths_array ignored_set_name [pkg_dir]
#   paths_array — name of array containing package-relative paths to check
#   ignored_set_name — name of associative array to populate (path → 1)
#   pkg_dir — directory the paths are relative to (default: cwd). Git runs
#             there, so the paths resolve against the package, not the cwd.
stow_sh::__build_git_ignored_set() {
    local -n _paths="$1"
    local -n _ignored="$2"
    local pkg_dir="${3:-.}"

    local -a check_paths=()
    local p
    for p in "${_paths[@]}"; do
        # .git/ is always ignored — mark it directly, skip git check-ignore
        if [[ "$p" == ".git" || "$p" == .git/* ]]; then
            _ignored["$p"]=1
            continue
        fi
        # Same for the root .gitignore — see stow_sh::git_should_ignore.
        if [[ "$p" == ".gitignore" ]]; then
            _ignored["$p"]=1
            stow_sh::log debug 3 "Git metadata (never stowed): '$p'"
            continue
        fi
        check_paths+=("$p")
    done

    [[ ${#check_paths[@]} -eq 0 ]] && return 0

    # Single batched call: -n shows non-matching lines too so we can
    # distinguish ignored / negated / clean in one pass.
    # Output format: <source>:<linenum>:<pattern>\t<pathname>
    #   ignored:  ".gitignore:1:lazy-lock.json\tpath"
    #   negated:  ".gitignore:5:!pattern\tpath"  (pattern starts with !)
    #   clean:    "::\tpath"
    local output
    output=$(printf '%s\n' "${check_paths[@]}" \
        | git -C "$pkg_dir" check-ignore -n --verbose --stdin 2> /dev/null) || true

    local line rule tab_part
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        # Split on tab: left side is source:linenum:pattern, right side is pathname
        rule="${line%%	*}"
        tab_part="${line#*	}"

        if [[ "$rule" == "::" ]]; then
            # Not ignored — skip
            continue
        fi

        # Extract the pattern (after second colon)
        local pattern="${rule#*:}"    # "linenum:pattern"
        pattern="${pattern#*:}"       # "pattern"

        if [[ "$pattern" == !* ]]; then
            # Negation pattern — explicitly re-included
            stow_sh::log debug 3 "Git re-included (negation): '$tab_part'"
        else
            # Matched an ignore rule
            _ignored["$tab_part"]=1
            stow_sh::log debug 3 "Git ignored: '$tab_part'"
        fi
    done <<< "$output"
}

# Check if a path matches any user-supplied regex ignore pattern (-i).
#
# Usage: stow_sh::match_regex_ignore path
# Returns: 0 if matched (should ignore), 1 otherwise
stow_sh::match_regex_ignore() {
    local path="$1" pattern
    for pattern in "${_stow_sh_ignore[@]}"; do
        [[ "$path" =~ $pattern ]] && return 0
    done
    return 1
}

# Check if a path matches any user-supplied glob ignore pattern (-I).
#
# Usage: stow_sh::match_glob_ignore path
# Returns: 0 if matched (should ignore), 1 otherwise
stow_sh::match_glob_ignore() {
    local path="$1" pattern
    # SC2053: -I patterns are globs; the unquoted RHS is intentional.
    # shellcheck disable=SC2053
    for pattern in "${_stow_sh_ignore_glob[@]}"; do
        [[ "$path" == $pattern ]] && return 0
    done
    return 1
}

# Check if a path is in the git-ignored set of the current filter run.
#
# Reads the associative array git_ignored from the calling
# stow_sh::filter_candidates; the set is empty when git mode is off.
#
# Usage: stow_sh::__match_git_ignored path
# Returns: 0 if matched (should ignore), 1 otherwise
stow_sh::__match_git_ignored() {
    [[ "$_stow_sh_git_mode" == true && -n "${git_ignored[$1]+set}" ]]
}

# The filter layers in evaluation order, one "name:predicate" entry each. A
# predicate takes a path and returns 0 to exclude it.
_stow_sh_filter_layers=(
    ".stowignore:stow_sh::match_stowignore"
    "gitignore:stow_sh::__match_git_ignored"
    "regex ignore:stow_sh::match_regex_ignore"
    "glob ignore:stow_sh::match_glob_ignore"
)

# Read candidate paths from stdin and emit only those that survive all
# filter layers (stowignore, git, regex, glob).
#
# Git filtering is done in a single batched call rather than per-file
# to avoid O(n) subprocess forks.
#
# Usage: printf '%s\n' "${paths[@]}" | stow_sh::filter_candidates [pkg_dir]
#   pkg_dir — directory the paths are relative to (default: cwd)
# Output: surviving paths, one per line
stow_sh::filter_candidates() {
    local pkg_dir="${1:-.}"

    # Read all paths into an array first (needed for batched git check)
    local -a all_paths=()
    local path
    while IFS= read -r path; do
        all_paths+=("$path")
    done

    # Build git-ignored set in one batched call
    local -A git_ignored=()
    if [[ "$_stow_sh_git_mode" == true ]]; then
        stow_sh::__build_git_ignored_set all_paths git_ignored "$pkg_dir"
    fi

    # The first layer that matches excludes the path.
    local keep layer
    for path in "${all_paths[@]}"; do
        keep=true
        stow_sh::log debug 3 "Filtering: $path"

        for layer in "${_stow_sh_filter_layers[@]}"; do
            if "${layer#*:}" "$path"; then
                stow_sh::log debug 3 "  → excluded by ${layer%%:*}"
                keep=false
                break
            fi
        done

        if [[ $keep == true ]]; then
            stow_sh::log debug 3 "  → kept"
            echo "$path"
        fi
    done
}
