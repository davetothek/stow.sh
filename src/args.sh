# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# args.sh — CLI argument parsing, path setup, and getter functions
#
# Parses command-line options into internal state variables and resolves the
# source and target directories. Other modules read a value directly from its
# state variable, and a flag through its predicate. Neither forks.
#
# An action flag (-S/-D/-R/-L) applies to the packages that follow it; packages
# before the first one are stowed. -L does not combine with another action.
# When the command line names no package, auto-discovers subdirectories of the
# source directory. If none are found, falls back to self-stow mode (treating
# the source directory itself as the package).
#
# Depends on: log.sh (which also owns the verbosity level), path.sh,
#             generate.sh (--completion, --man)

# --- Module state ---

_stow_sh_force=false
_stow_sh_dry_run=false
# Internal: set during the conflict pre-flight pass. When true, operations
# run mutation-free (like dry-run) and user-facing reports are suppressed —
# only conflict errors are printed. Not a user-facing flag.
_stow_sh_preflight=false
_stow_sh_color_mode="auto"
_stow_sh_adopt=false
# Eviction moves a filtered file out of a stale fold point and into the
# target. On by default — see stow.sh for the safety rules.
_stow_sh_evict=true
_stow_sh_dotfiles=false
_stow_sh_no_folding=false
_stow_sh_xdg_mode=true
_stow_sh_git_mode="auto" # auto, true, false
_stow_sh_dir=""
_stow_sh_target=""
_stow_sh_source=""
declare -a _stow_sh_ignore=()
declare -a _stow_sh_ignore_glob=()
# Regexes of --defer and --override. __precedence (stow.sh) matches them against
# the link path relative to the target directory.
declare -ga _stow_sh_defer=()
declare -ga _stow_sh_override=()
declare -a _stow_sh_stow_packages=()
declare -a _stow_sh_unstow_targets=()
declare -a _stow_sh_restow_targets=()
declare -a _stow_sh_list_packages=()

# The operations that take packages, in the order in which the parser and the
# path setup examine their lists.
_stow_sh_ops=(stow unstow restow list)

# The canonical directory of each package of the run, whatever its operation.
# setup_paths fills it.
declare -ga _stow_sh_run_packages=()

# Directory names that __discover_packages finds.
declare -ga _stow_sh_discovered=()

# The short options that take a value, as the next word or attached.
readonly _STOW_SH_VALUE_SHORTS="dtiI"

# The long options that take a value, as the next word or after "=".
readonly _STOW_SH_VALUE_LONGS=(--dir --target --ignore --ignore-glob --defer --override --completion)

# The words that the value of an option can be, by the name that the usage text
# gives to the value.
declare -grA _STOW_SH_VALUE_WORDS=(
    [WHEN]="auto always never"
    [SHELL]="bash zsh fish"
)

# Names for the reports: "operation:index" of a package in its list → name.
# setup_paths fills it, because the lists hold canonical paths after it. The
# path of a package that is a symlink does not end with the package name.
declare -gA _stow_sh_package_names=()

# --- Getter functions ---
# Each getter prints the corresponding state variable. They serve callers
# outside src/, such as the tests: a command substitution forks a subshell.

stow_sh::get_force() { echo "$_stow_sh_force"; }
stow_sh::get_debug() { echo "$_stow_sh_debug_level"; }
stow_sh::get_dry_run() { echo "$_stow_sh_dry_run"; }
stow_sh::get_color_mode() { echo "$_stow_sh_color_mode"; }
stow_sh::get_dir() { printf '%s\n' "$_stow_sh_dir"; }
stow_sh::get_target() { printf '%s\n' "$_stow_sh_target"; }
stow_sh::get_source() { printf '%s\n' "$_stow_sh_source"; }
stow_sh::get_git_mode() { echo "$_stow_sh_git_mode"; }
stow_sh::get_ignore() { printf '%s\n' "${_stow_sh_ignore[@]}"; }
stow_sh::get_ignore_glob() { printf '%s\n' "${_stow_sh_ignore_glob[@]}"; }
stow_sh::get_stow_packages() { printf '%s\n' "${_stow_sh_stow_packages[@]}"; }
stow_sh::get_unstow_packages() { printf '%s\n' "${_stow_sh_unstow_targets[@]}"; }
stow_sh::get_restow_packages() { printf '%s\n' "${_stow_sh_restow_targets[@]}"; }

# --- Boolean predicates ---
# Return 0 (true) or 1 (false) directly — suitable for use in if/&& chains.

stow_sh::is_folding_disabled() { [[ "${_stow_sh_no_folding:-false}" == true ]]; }
stow_sh::is_xdg_mode() { [[ "${_stow_sh_xdg_mode:-true}" == true ]]; }
stow_sh::is_dry_run() { [[ "${_stow_sh_dry_run:-false}" == true ]]; }
stow_sh::is_force() { [[ "${_stow_sh_force:-false}" == true ]]; }
stow_sh::is_adopt() { [[ "${_stow_sh_adopt:-false}" == true ]]; }
stow_sh::is_evict() { [[ "${_stow_sh_evict:-true}" == true ]]; }
stow_sh::is_dotfiles() { [[ "${_stow_sh_dotfiles:-false}" == true ]]; }
stow_sh::is_preflight() { [[ "${_stow_sh_preflight:-false}" == true ]]; }

# Print the help text.
#
# __read_usage (generate.sh) reads this text for the shell completion and the man
# page. The text therefore keeps this format:
#   - The first line is the name and the summary, with " — " between them. The last
#     line is the version.
#   - A section heading has no indent and ends with ":".
#   - An option entry is a line with an indent of 2 to 6 spaces whose first
#     character is "-". The spellings of the option come first, with ", " between
#     them. The description starts after two or more spaces, or on the next line.
#     Its other lines have an indent of more than 6 spaces.
#   - A spelling is -x, --long, "--long NAME" or "--long=NAME". NAME is the kind of
#     the value, in capital letters. In the form with a space the value is the next
#     word, and the parser takes it after "=" too.
#   - The kind PACKAGE is no value: packages follow an action, but do not belong to
#     it. DIR is a directory. _STOW_SH_VALUE_WORDS holds the words of a kind that
#     has a fixed set.
#   - "Usage:" has one line for each form of the command. "Examples:" has entries
#     that start with a command. An empty line ends a paragraph or an entry.
#
# Usage: stow_sh::usage_text
stow_sh::usage_text() {
    cat << HELPEOF

stow.sh — a symlink manager for dotfiles

Creates symlinks from a source (dotfiles) directory into a target (home)
directory. Supports conditional files (## annotations), directory folding,
and git-aware filtering.

Usage:
  stow.sh [OPTIONS] [PACKAGE ...]
  stow.sh -S PACKAGE ... [-t TARGET] [-d SOURCE]
  stow.sh -D PACKAGE ... [-t TARGET]
  stow.sh -R PACKAGE ... [-t TARGET] [-d SOURCE]
  stow.sh -L [PACKAGE ...] [-t TARGET] [-d SOURCE]

A PACKAGE is a subdirectory of the source directory containing files to
symlink. An action applies to the packages that follow it; packages before
any action are stowed. If no packages are given, the last action (default
stow) covers all subdirectories of the source directory (or the source
itself if it has no subdirectories).

A short option takes its value as the next word or attached (-t ~, -t/path),
and flags combine (-vn).

Actions:
  -S, --stow PACKAGE ...    Create symlinks for the given package(s)
  -D, --delete PACKAGE ...  Remove symlinks for the given package(s)
  -R, --restow PACKAGE ...  Remove then re-create symlinks (useful after
                            updating dotfiles)
  -L, --list [PACKAGE ...]  Show the state of each file at the target, without
                            a change: linked, folded, missing, stale, other,
                            blocked, skipped or ignored (not with another
                            action)

Directories:
  -d, --dir DIR, --dir=DIR  Source directory where packages live
                            (default: current directory)
  -t, --target DIR, --target=DIR
                            Target directory for symlinks
                            (default: parent of source directory)
                            It must not be, or lie inside, the source
                            directory or a package

Filtering:
  -g, --git                 Use .gitignore rules to skip ignored files
  -G, --no-git              Disable git-aware filtering
                            (default: auto-detect based on git repo)
  -i, --ignore REGEX        Skip files matching a regex pattern
  -I, --ignore-glob GLOB    Skip files matching a glob pattern
                            (each takes one pattern; repeat the option
                            for more)

  A .stowignore file in a package directory can list glob patterns
  (one per line) to permanently exclude files and directories. A leading
  / anchors a pattern at the package root. The .stowignore file itself is
  always excluded. Lines starting with # are comments.

  Files can be annotated with ## conditions (e.g. file##os.linux).
  Custom conditions can be added as shell scripts in
  \$XDG_CONFIG_HOME/stow.sh/conditions/ (see README for details).

Folding:
  --no-folding              Symlink each file individually instead of
                            symlinking entire directories when possible
  --no-xdg                  Don't treat XDG directories (e.g. ~/.config)
                            as fold barriers

Naming:
  --dotfiles                Translate a leading 'dot-' to '.' per path
                            component (e.g. dot-bashrc → .bashrc). Lets
                            dotfiles live un-hidden in the package.

Conflict handling:
  -f, --force               Overwrite conflicting files and symlinks (never
                            a real directory)
  --adopt                   Move existing target files into the source
                            package, then create the symlink
  --evict                   Move filtered files out of a stale fold point
                            and into the target (default)
  --no-evict                Keep a stale fold point in place and warn
      --defer REGEX         Skip a path that another package links, if the
                            regex matches the start of the path
      --override REGEX      Replace the link of another package, if the
                            regex matches the start of the path
                            (--defer is examined first; repeat an option
                            for more patterns)

Output:
  -v, --verbose             Show more detail (repeat for more: -vvv)
      --verbose=N           Set verbosity to level N directly
      --color=WHEN          Color output: auto, always, never (default: auto)
  -n, --no, --dry-run       Show what would be done without making changes

Info:
  -h, --help                Show this help
      --version             Show version
      --completion SHELL    Print a completion script: bash, zsh or fish
      --man                 Print the man page (roff) to stdout

Examples:
  stow.sh                   Stow all packages from . into ..
  stow.sh vim bash          Stow only the vim and bash packages
  stow.sh -t ~ -d ~/dotfiles -S vim
                            Stow vim from ~/dotfiles into ~
  stow.sh -D vim            Remove symlinks created by the vim package
  stow.sh -R vim            Re-stow vim (unstow + stow)
  stow.sh -L vim            Show which files of vim are at the target
  stow.sh -n -vv            Dry-run with verbose output — see what
                            would happen without changing anything

stow.sh version $STOW_SH_VERSION
HELPEOF
}

# Print the help text and exit.
#
# Usage: stow_sh::usage exit_code
stow_sh::usage() {
    stow_sh::usage_text
    exit "$1"
}

# Name the state array that holds the packages of an operation.
#
# Usage: stow_sh::__op_array stow|unstow|restow|list
# Sets: REPLY
stow_sh::__op_array() {
    case "$1" in
        stow) REPLY=_stow_sh_stow_packages ;;
        unstow) REPLY=_stow_sh_unstow_targets ;;
        restow) REPLY=_stow_sh_restow_targets ;;
        list) REPLY=_stow_sh_list_packages ;;
    esac
}

# Append packages to the list of an operation.
#
# Usage: stow_sh::__add_packages stow|unstow|restow|list [package ...]
stow_sh::__add_packages() {
    local op="$1" pkg
    shift
    stow_sh::__op_array "$op"
    local -n _packages="$REPLY"
    for pkg in "$@"; do
        _packages+=("$pkg")
        stow_sh::log debug 2 "Added $op target: $pkg"
    done
}

# Exit with an error unless an option that takes a value has one.
#
# Usage: stow_sh::__require_value option value
stow_sh::__require_value() {
    if [[ -z "$2" ]]; then
        stow_sh::log error "Option $1 requires a value"
        exit 1
    fi
}

# Exit with an error unless a value is one of the words of its kind.
#
# Usage: stow_sh::__require_word kind label value
#   kind — key of _STOW_SH_VALUE_WORDS
#   label — what the value is, for the message
stow_sh::__require_word() {
    local -a words
    local word list
    read -r -a words <<< "${_STOW_SH_VALUE_WORDS[$1]}"
    for word in "${words[@]}"; do
        [[ "$word" != "$3" ]] || return 0
    done
    printf -v list '%s, ' "${words[@]:0:${#words[@]}-1}"
    stow_sh::log error "Invalid $2: '$3' (expected ${list%, } or ${words[-1]})"
    exit 1
}

# Test a regex against the empty string.
#
# Usage: stow_sh::__try_regex pattern
# Returns: 0 on a match, 1 on no match, 2 when bash cannot compile the regex
stow_sh::__try_regex() {
    [[ "" =~ $1 ]] 2> /dev/null
}

# Add the regex of an option to its list, or exit with an error when bash
# cannot compile it.
#
# Usage: stow_sh::__add_regex label array_name pattern [anchored]
#   label — kind of the pattern, for the messages
#   array_name — state array that receives the regex
#   anchored — the regex matches only at the start of a value
stow_sh::__add_regex() {
    local label="$1" pattern="$3" regex="$3" status=0
    local -n _regexes="$2"
    [[ "${4:-}" == anchored ]] && regex="^($pattern)"

    # "a)|(b" compiles only inside the group of the anchor, and escapes it. The
    # pattern as typed has to compile too.
    stow_sh::__try_regex "$pattern" || status=$?
    [[ $status -eq 2 ]] || { status=0 && stow_sh::__try_regex "$regex"; } || status=$?
    if [[ $status -eq 2 ]]; then
        stow_sh::log error "Invalid $label regex: '$pattern'"
        exit 1
    fi
    _regexes+=("$regex")
    stow_sh::log debug 2 "Added $label pattern: $pattern"
}

# Exit with an error when both of two exclusive flags are given.
#
# Usage: stow_sh::__reject_both first_seen second_seen description
#   first_seen, second_seen — non-empty when the flag is given
stow_sh::__reject_both() {
    if [[ -n "$1" && -n "$2" ]]; then
        stow_sh::log error "$3 are mutually exclusive"
        exit 1
    fi
}

# Succeed when the source dir or the cwd is inside a git work tree.
# Packages live in the source directory, so it is checked first. The cwd
# covers layouts where each package is its own repository and the user
# runs from inside one. The filter itself anchors at the package dir.
stow_sh::__in_git_work_tree() {
    git -C "${_stow_sh_dir:-.}" rev-parse --show-toplevel &> /dev/null \
        || git rev-parse --show-toplevel &> /dev/null
}

# Resolve the source directory into _stow_sh_source, once.
# Defaults to the current directory when -d is not given. The path is physical
# (symlinks resolved): the default target derives from it, and relative link
# text computed from a symlinked path resolves to the wrong place.
stow_sh::__resolve_source() {
    [[ -n "$_stow_sh_source" ]] && return 0
    stow_sh::__resolve_dir "${_stow_sh_dir:-.}"
    # shellcheck disable=SC2154  # set by __resolve_dir
    _stow_sh_source="$_stow_sh_canonical"
}

# Resolve the source or the target directory, or exit with an error. The directory
# itself can be missing. The directories above it must exist.
#
# Usage: stow_sh::__resolve_dir path
# Sets: _stow_sh_canonical
stow_sh::__resolve_dir() {
    stow_sh::__canonical_path "$1"
    [[ -z "$_stow_sh_canonical" ]] || return 0
    stow_sh::log error "Cannot resolve the directory '$1'"
    exit 1
}

# Find the directories that are packages when the command line names none: the
# visible subdirectories of a directory.
#
# Usage: stow_sh::__discover_packages dir
# Sets: _stow_sh_discovered — directory names, empty if there are none
stow_sh::__discover_packages() {
    local entry name
    _stow_sh_discovered=()
    stow_sh::__list_dir "$1"
    # shellcheck disable=SC2154  # set by __list_dir (path.sh)
    for entry in "${_stow_sh_entries[@]}"; do
        [[ -d "$entry" && ! -L "$entry" ]] || continue
        name="${entry##*/}"
        [[ "$name" == .* ]] && continue
        # Under --dotfiles, a dot- directory is hidden content (→ .name),
        # not a package. Skip it so a repo of only dotfiles self-stows.
        if stow_sh::is_dotfiles && [[ "$name" == dot-* ]]; then
            continue
        fi
        _stow_sh_discovered+=("$name")
    done
}

# Find the source directory of a command line that is not parsed yet. The scan
# reads the options as parse_args does, but it reports no error and changes no
# option.
#
# Usage: stow_sh::__scan_source_dir [arg ...]
# Sets: _stow_sh_scanned_dir — the value of the last -d/--dir as typed, empty
#                              without one
#       _stow_sh_scanned_dotfiles — true if --dotfiles is given
stow_sh::__scan_source_dir() {
    local word letters
    _stow_sh_scanned_dir=""
    _stow_sh_scanned_dotfiles=false
    while [[ $# -gt 0 ]]; do
        word="$1"
        shift
        case "$word" in
            --) return 0 ;;
            --dir=*) _stow_sh_scanned_dir="${word#*=}" ;;
            --dotfiles) _stow_sh_scanned_dotfiles=true ;;
            --*)
                [[ " ${_STOW_SH_VALUE_LONGS[*]} " == *" $word "* && $# -gt 0 ]] || continue
                [[ "$word" != --dir ]] || _stow_sh_scanned_dir="$1"
                shift
                ;;
            -?*)
                letters="${word#-}"
                while [[ -n "$letters" ]]; do
                    # parse_args expands "-v-" to "-v" and "--".
                    [[ "$letters" != -* ]] || return 0
                    if [[ "$_STOW_SH_VALUE_SHORTS" == *"${letters:0:1}"* ]]; then
                        # The value is the rest of the word, or the next word.
                        if [[ ${#letters} -eq 1 ]]; then
                            [[ $# -gt 0 ]] || return 0
                            letters+="$1"
                            shift
                        fi
                        [[ "$letters" != d* ]] || _stow_sh_scanned_dir="${letters:1}"
                        break
                    fi
                    letters="${letters:1}"
                done
                ;;
        esac
    done
}

# Parse command-line arguments into module state.
#
# Handles short-flag expansion (e.g. -vvn → -v -v -n, -t/path), long options,
# multi-value flags (-i pat1 pat2), and auto-detection of git mode. Every
# package argument joins the list of the current action, which is stow until
# an -S/-D/-R/-L flag sets another. After parsing, discovers packages for the
# current action if none are given.
#
# Usage: stow_sh::parse_args "$@"
stow_sh::parse_args() {
    stow_sh::log debug 3 "parse_args() invoked with args: $*"
    local -A explicit_ops=() # operation name → action flag as typed
    local -A flag_seen=()    # keyed by flag, for the exclusivity checks
    local current_op=stow
    local -a expanded_short_opts
    local i op

    while [[ $# -gt 0 ]]; do
        # Expand combined short flags: -vvn → -v -v -n. An option that takes
        # a value claims the rest of the word: -vt/path → -v -t /path
        if [[ "$1" =~ ^-[^-] && "${#1}" -gt 2 ]]; then
            expanded_short_opts=()
            for ((i = 1; i < ${#1}; i++)); do
                expanded_short_opts+=("-${1:i:1}")
                if [[ "$_STOW_SH_VALUE_SHORTS" == *"${1:i:1}"* && $((i + 1)) -lt ${#1} ]]; then
                    expanded_short_opts+=("${1:i+1}")
                    break
                fi
            done
            set -- "${expanded_short_opts[@]}" "${@:2}"
            continue
        fi
        case "$1" in
            -d | --dir)
                stow_sh::__require_value "$1" "${2:-}"
                _stow_sh_dir="$2"
                stow_sh::log debug 2 "Set dir: $_stow_sh_dir"
                shift 2
                ;;
            --dir=*)
                stow_sh::__require_value --dir "${1#*=}"
                _stow_sh_dir="${1#*=}"
                stow_sh::log debug 2 "Set dir: $_stow_sh_dir"
                shift
                ;;
            -t | --target)
                stow_sh::__require_value "$1" "${2:-}"
                _stow_sh_target="$2"
                stow_sh::log debug 2 "Set target: $_stow_sh_target"
                shift 2
                ;;
            --target=*)
                stow_sh::__require_value --target "${1#*=}"
                _stow_sh_target="${1#*=}"
                stow_sh::log debug 2 "Set target: $_stow_sh_target"
                shift
                ;;
            -f | --force)
                _stow_sh_force=true
                stow_sh::log debug 2 "Enabled force mode"
                shift
                ;;
            -n | --no | --dry-run)
                _stow_sh_dry_run=true
                stow_sh::log debug 2 "Enabled dry-run mode"
                shift
                ;;
            -v | --verbose)
                _stow_sh_debug_level=$((_stow_sh_debug_level + 1))
                stow_sh::log debug 2 "Increased verbosity to $_stow_sh_debug_level"
                shift
                ;;
            --verbose=*)
                if [[ ! "${1#*=}" =~ ^[0-9]+$ ]]; then
                    stow_sh::log error "Invalid verbosity level: '${1#*=}' (expected a number)"
                    exit 1
                fi
                _stow_sh_debug_level=$((10#${1#*=}))
                stow_sh::log debug 2 "Set verbosity level to $_stow_sh_debug_level"
                shift
                ;;
            --color=*)
                stow_sh::__require_word WHEN "color mode" "${1#*=}"
                _stow_sh_color_mode="${1#*=}"
                stow_sh::log debug 2 "Set color_mode=$_stow_sh_color_mode"
                shift
                ;;
            -i | --ignore)
                stow_sh::__require_value "$1" "${2:-}"
                stow_sh::__add_regex ignore _stow_sh_ignore "$2"
                shift 2
                ;;
            --ignore=*)
                stow_sh::__require_value --ignore "${1#*=}"
                stow_sh::__add_regex ignore _stow_sh_ignore "${1#*=}"
                shift
                ;;
            -I | --ignore-glob)
                stow_sh::__require_value "$1" "${2:-}"
                _stow_sh_ignore_glob+=("$2")
                stow_sh::log debug 2 "Added ignore-glob pattern: $2"
                shift 2
                ;;
            --ignore-glob=*)
                stow_sh::__require_value --ignore-glob "${1#*=}"
                _stow_sh_ignore_glob+=("${1#*=}")
                stow_sh::log debug 2 "Added ignore-glob pattern: ${1#*=}"
                shift
                ;;
            -g | --git)
                _stow_sh_git_mode=true
                flag_seen[git]=1
                stow_sh::log debug 2 "Explicitly enabled git mode"
                shift
                ;;
            -G | --no-git)
                _stow_sh_git_mode=false
                flag_seen['no-git']=1
                stow_sh::log debug 2 "Explicitly disabled git mode"
                shift
                ;;
            -S | --stow | -D | --delete | -R | --restow | -L | --list)
                case "$1" in
                    -S | --stow) current_op=stow ;;
                    -D | --delete) current_op=unstow ;;
                    -R | --restow) current_op=restow ;;
                    *) current_op=list ;;
                esac
                explicit_ops[$current_op]="$1"
                shift
                ;;
            --adopt)
                _stow_sh_adopt=true
                stow_sh::log debug 2 "Enabled adopt mode"
                shift
                ;;
            --evict)
                _stow_sh_evict=true
                flag_seen[evict]=1
                stow_sh::log debug 2 "Enabled evict mode"
                shift
                ;;
            --no-evict)
                _stow_sh_evict=false
                flag_seen['no-evict']=1
                stow_sh::log debug 2 "Disabled evict mode"
                shift
                ;;
            --defer)
                stow_sh::__require_value "$1" "${2:-}"
                stow_sh::__add_regex defer _stow_sh_defer "$2" anchored
                shift 2
                ;;
            --defer=*)
                stow_sh::__require_value --defer "${1#*=}"
                stow_sh::__add_regex defer _stow_sh_defer "${1#*=}" anchored
                shift
                ;;
            --override)
                stow_sh::__require_value "$1" "${2:-}"
                stow_sh::__add_regex override _stow_sh_override "$2" anchored
                shift 2
                ;;
            --override=*)
                stow_sh::__require_value --override "${1#*=}"
                stow_sh::__add_regex override _stow_sh_override "${1#*=}" anchored
                shift
                ;;
            --dotfiles)
                _stow_sh_dotfiles=true
                stow_sh::log debug 2 "Enabled dotfiles name translation"
                shift
                ;;
            --no-folding)
                _stow_sh_no_folding=true
                stow_sh::log debug 2 "Disabled folding"
                shift
                ;;
            --no-xdg)
                _stow_sh_xdg_mode=false
                stow_sh::log debug 2 "Disabled XDG-aware fold barriers"
                shift
                ;;
            -h | --help)
                stow_sh::usage 0
                ;;
            --version)
                echo "stow.sh version $STOW_SH_VERSION"
                exit 0
                ;;
            --completion)
                stow_sh::__require_value "$1" "${2:-}"
                stow_sh::__require_word SHELL shell "$2"
                stow_sh::print_completion "$2"
                exit 0
                ;;
            --completion=*)
                stow_sh::__require_value --completion "${1#*=}"
                stow_sh::__require_word SHELL shell "${1#*=}"
                stow_sh::print_completion "${1#*=}"
                exit 0
                ;;
            --man)
                stow_sh::print_man
                exit 0
                ;;
            --)
                shift
                stow_sh::__add_packages "$current_op" "$@"
                break
                ;;
            -*)
                stow_sh::log error "Unknown option: $1"
                stow_sh::usage 1
                ;;
            *)
                stow_sh::__add_packages "$current_op" "$1"
                shift
                ;;
        esac
    done

    # --- Mutual exclusion checks ---
    if [[ "$_stow_sh_force" == true && "$_stow_sh_adopt" == true ]]; then
        stow_sh::log error "--force and --adopt are mutually exclusive"
        exit 1
    fi
    stow_sh::__reject_both "${flag_seen[git]:-}" "${flag_seen['no-git']:-}" "-g/--git and -G/--no-git"
    stow_sh::__reject_both "${flag_seen[evict]:-}" "${flag_seen['no-evict']:-}" "--evict and --no-evict"

    if [[ -n "${explicit_ops[list]:-}" ]] \
        && [[ ${#explicit_ops[@]} -gt 1 || ${#_stow_sh_stow_packages[@]} -gt 0 ]]; then
        stow_sh::log error "-L/--list cannot be combined with -S, -D or -R, or with a package before it"
        exit 1
    fi

    # Git mode is "auto" when neither -g nor -G is given. An explicit -g
    # requires a work tree.
    if [[ "$_stow_sh_git_mode" == auto ]]; then
        if stow_sh::__in_git_work_tree; then
            _stow_sh_git_mode=true
            stow_sh::log debug 2 "Auto-enabled git mode (inside git repo)"
        else
            _stow_sh_git_mode=false
            stow_sh::log debug 2 "Not inside git repo — git mode disabled"
        fi
    elif [[ "$_stow_sh_git_mode" == true ]] && ! stow_sh::__in_git_work_tree; then
        stow_sh::log error "Cannot enable --git: neither the source dir nor the cwd is inside a git repository"
        exit 1
    fi
    if [[ "$_stow_sh_git_mode" == true ]]; then
        stow_sh::log debug 2 "Git-aware mode enabled"
    fi

    # An action flag needs a package of its own once the command line names
    # any package. Without packages, discovery covers the current action.
    local package_count=0 empty_flag=""
    for op in "${_stow_sh_ops[@]}"; do
        stow_sh::__op_array "$op"
        local -n op_packages="$REPLY"
        package_count=$((package_count + ${#op_packages[@]}))
        if [[ -n "${explicit_ops[$op]:-}" && ${#op_packages[@]} -eq 0 ]]; then
            empty_flag="${explicit_ops[$op]}"
        fi
    done
    if [[ $package_count -gt 0 && -n "$empty_flag" ]]; then
        stow_sh::log error "No package follows $empty_flag (an action applies to the packages after it)"
        exit 1
    fi

    # Auto-discover when the command line names no package: scan for
    # subdirectories, falling back to the source itself (".") when none exist.
    if [[ $package_count -eq 0 ]]; then
        stow_sh::__resolve_source
        stow_sh::log debug 1 "No packages specified — discovering subdirs in $_stow_sh_source"

        stow_sh::__discover_packages "$_stow_sh_source"

        # Self-stow/unstow fallback: treat the source dir itself as the package
        if [[ ${#_stow_sh_discovered[@]} -eq 0 ]]; then
            _stow_sh_discovered+=(".")
            stow_sh::log debug 1 "No subdirectories found — using self-stow/unstow mode (.)"
        fi

        stow_sh::__add_packages "$current_op" "${_stow_sh_discovered[@]}"
    fi
}

# Resolve source and target directories to absolute paths.
#
# If -d was not given, defaults to the current directory. If -t was not given,
# defaults to the parent of the source directory (matching GNU Stow behavior).
# A target inside the source or a package directory is an error.
#
# Usage: stow_sh::setup_paths
# Sets: _stow_sh_package_names, _stow_sh_run_packages
stow_sh::setup_paths() {
    stow_sh::log debug 3 "setup_paths() with dir='$_stow_sh_dir' and target='$_stow_sh_target'"

    stow_sh::__resolve_source

    if [[ -n "$_stow_sh_target" ]]; then
        stow_sh::__resolve_dir "$_stow_sh_target"
        _stow_sh_target="$_stow_sh_canonical"
    else
        stow_sh::__parent_of "$_stow_sh_source"
        # shellcheck disable=SC2154  # set by __parent_of (path.sh)
        _stow_sh_target="$_stow_sh_parent"
    fi

    stow_sh::log debug 2 "Using source: $_stow_sh_source"
    stow_sh::log debug 2 "Using target: $_stow_sh_target"

    # Resolve package names to absolute paths
    local op pkg canonical name
    for op in "${_stow_sh_ops[@]}"; do
        stow_sh::__op_array "$op"
        local -n packages="$REPLY"
        local -a resolved=()
        for pkg in "${packages[@]}"; do
            [[ -z "$pkg" ]] && continue
            if [[ ! -d "$_stow_sh_source/$pkg" ]]; then
                stow_sh::log error "Package '$pkg' not found in source directory '$_stow_sh_source' or is not a directory"
                exit 1
            fi
            stow_sh::__canonical_path "$_stow_sh_source/$pkg"
            # shellcheck disable=SC2154  # set by __canonical_path (path.sh)
            canonical="$_stow_sh_canonical"
            # The last component as typed. "." and ".." name no package, so
            # the directory gives the name.
            name="${pkg%"${pkg##*[!/]}"}"
            name="${name##*/}"
            [[ "$name" == "." || "$name" == ".." || -z "$name" ]] && name="${canonical##*/}"
            _stow_sh_package_names["$op:${#resolved[@]}"]="$name"
            resolved+=("$canonical")
        done
        packages=("${resolved[@]}")
    done
    # __find_fold_package takes the first package that fits a link, so the
    # packages that the run links come first.
    _stow_sh_run_packages=("${_stow_sh_stow_packages[@]}" "${_stow_sh_restow_targets[@]}" "${_stow_sh_unstow_targets[@]}" "${_stow_sh_list_packages[@]}")

    stow_sh::__check_target
}

# Exit with an error when the target overlaps content to be linked: a target
# that is or lies inside the source directory or a package of the run. Links
# there would replace or pollute package files. The source directory, and a
# package, may lie inside the target.
#
# Usage: stow_sh::__check_target
stow_sh::__check_target() {
    local dir op
    local -a dirs=("$_stow_sh_source")
    for op in "${_stow_sh_ops[@]}"; do
        stow_sh::__op_array "$op"
        local -n op_dirs="$REPLY"
        dirs+=("${op_dirs[@]}")
    done
    for dir in "${dirs[@]}"; do
        if stow_sh::__is_within "$_stow_sh_target" "$dir"; then
            stow_sh::log error "Target directory '$_stow_sh_target' is inside the source or package directory '$dir'"
            exit 1
        fi
    done
}
