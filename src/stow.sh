# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# stow.sh — stow and unstow operations
#
# Creates and removes symlinks for resolved targets. Each target is either
# a fold point (directory symlink) or an individual file symlink.
#
# Stow: for each target, evaluate ## conditions, strip annotations from
# the link name, create parent directories, and create the symlink.
#
# Unstow: for each target, verify the symlink points into the package,
# remove it, and clean up empty parent directories. A path that holds no link of
# the package stays.
#
# Depends on: log.sh, args.sh (is_dry_run, is_force, is_adopt, is_evict, the
#             source directory _stow_sh_source, _stow_sh_run_packages, and the
#             regex lists _stow_sh_defer and _stow_sh_override),
#             path.sh (parent, relative paths, ancestor walks, listings),
#             conditions.sh (check_conditions, sanitize_path, has_annotation),
#             dotfiles.sh (dotfiles_translate), resolve.sh (link paths, and
#             the targets of another package for a split), fold.sh
#             (__dir_has_files), filter.sh (__matches_any_regex)

# Cache of symlink contents (link_path → readlink output). The conflict
# pre-flight and the apply pass read the same links; caching halves the
# readlink forks, and __prime_readlink_cache reads the links of a package with
# one process. Entries are invalidated whenever a link is removed or created.
declare -gA _stow_sh_readlink_cache=()

# The plan of a run for one package. __plan_and_sweep builds the sets again for
# each package.
#
# The first set holds the link paths. __create_link reads it to tell a planned
# fold point from a stale one. The other two hold the package paths of the
# targets and the ancestor directories of those. __unfold_stale_walk reads them
# to tell package content from application state. A link path cannot answer that,
# because annotated names (rc##os.linux, rc##no) and rc share one link path.
declare -gA _stow_sh_planned_links=()
declare -gA _stow_sh_planned_sources=()
declare -gA _stow_sh_planned_source_dirs=()

# Stale fold points that this pass handled, mapped to their outcome:
# "unfolded", "dropped" (unfolded, and the empty directory is gone), "kept", or
# "error". One fold point can cover many files, and a dry-run pass does not
# remove it. Each file below it therefore finds it again, also from another
# package. The map keeps the report to one line and repeats the outcome.
declare -gA _stow_sh_unfolded_folds=()

# Real path of each fold point in _stow_sh_unfolded_folds → its link path there.
# A symlink of the user can give one fold point two link paths.
declare -gA _stow_sh_unfold_names=()

# Files that git tracks below the current stale fold point, and their parent
# directories. __unfold_stale fills the set, and __unfold_stale_walk reads
# it. Eviction refuses a tracked file — see __unfold_stale.
declare -gA _stow_sh_evict_tracked=()

# True after __unfold_stale keeps a stale fold point in place, because
# eviction is off or the package is outside git. The caller then treats the
# files below the fold point as already stowed.
declare -g _stow_sh_fold_kept=false

# Name of the package that the run works on, as the command line gives it.
# main.sh sets it for the reports.
declare -g _stow_sh_package_name=""

# True after an operation moves a file into or out of a package directory.
# main.sh then drops the cached resolution of that package.
declare -g _stow_sh_pkg_mutated=false

# Links that the current pass claims: link path → source. A pre-flight pass
# creates nothing, so only this record shows that two targets, of one package
# or of two, map to one link path. The second map holds the ancestor directories of
# the claimed links, each with its number of claims. They are real directories
# after the pass. __claim and __release_claim keep both maps in step. The keys of
# both are real paths (see __real_path).
declare -gA _stow_sh_claims=()
declare -gA _stow_sh_claimed_under=()

# Link path of each claim → key in _stow_sh_claims. The two differ below a
# foreign symlink, where the claim uses the canonical path.
declare -gA _stow_sh_claim_keys=()

# Claims of eviction destinations. Such a path holds a file of the user after the
# pass, not a link, so --defer and --override do not apply to it.
declare -gA _stow_sh_claim_moves=()

# Links that this pass made. No application wrote through one of them yet.
declare -gA _stow_sh_made_links=()

# Paths that a dry-run pass would delete: links, and directories that the
# parent cleanup would find empty. They are still on disk, and the later
# operations of the pass must not see them. Always empty in a real pass. A path
# below a symlink of the user is a key under its real path too.
declare -gA _stow_sh_vacated=()

# Number of entries that stay in a directory of the vacated paths. The disk
# does not change in a dry-run pass, so one listing for each directory is
# enough, and each deletion then lowers the number.
declare -gA _stow_sh_vacate_left=()

# Canonical directories of the packages that lie outside the stow source
# directory, because the package is a symlink. __load_outer_packages fills the
# list one time for each run.
declare -ga _stow_sh_outer_packages=()
declare -g _stow_sh_outer_loaded=false

# Symlinks of the user at the target → the directory that each leads to. They
# stay in place, so each needs one readlink for the run.
declare -gA _stow_sh_foreign_dirs=()

# Start a pass over all packages: forget the claims and the deletions of the
# pass before it.
#
# Usage: stow_sh::begin_pass
stow_sh::begin_pass() {
    _stow_sh_claims=()
    _stow_sh_claimed_under=()
    _stow_sh_claim_keys=()
    _stow_sh_claim_moves=()
    _stow_sh_made_links=()
    _stow_sh_vacated=()
    _stow_sh_vacate_left=()
    _stow_sh_unfolded_folds=()
    _stow_sh_unfold_names=()
}

# Resolve the symlinks of the user above a path. The last component stays as it
# is, and so does a symlink into the source directory: it is a fold point, and a
# dry-run still sees one that this pass takes apart.
#
# Usage: stow_sh::__real_path path target_dir
# Sets: _stow_sh_real_path
stow_sh::__real_path() {
    _stow_sh_real_path="$1"
    local dir
    stow_sh::__parent_of "$1"
    # shellcheck disable=SC2154  # set by __parent_of (path.sh)
    dir="$_stow_sh_parent"
    while [[ "$dir" != "$2" && "$dir" != "." && "$dir" != "/" ]]; do
        if [[ -L "$dir" ]]; then
            if [[ -z "${_stow_sh_foreign_dirs[$dir]+set}" ]]; then
                stow_sh::__canonical_path "$dir"
                # shellcheck disable=SC2154  # set by __canonical_path (path.sh)
                stow_sh::__is_in_source "$_stow_sh_canonical" "$2" \
                    || _stow_sh_foreign_dirs["$dir"]="$_stow_sh_canonical"
            fi
            # The nearest symlink gives the full path.
            if [[ -n "${_stow_sh_foreign_dirs[$dir]+set}" ]]; then
                _stow_sh_real_path="${_stow_sh_foreign_dirs[$dir]%/}${1#"$dir"}"
                return 0
            fi
        fi
        stow_sh::__parent_of "$dir"
        dir="$_stow_sh_parent"
    done
}

# Check if this pass has links below a path, or makes a directory there.
#
# Usage: stow_sh::__has_claims_under path target_dir
# Returns: 0 if the path is a directory after the pass, 1 otherwise
stow_sh::__has_claims_under() {
    stow_sh::__real_path "$1" "$2"
    [[ -n "${_stow_sh_claimed_under[$_stow_sh_real_path]+set}" ]]
}

# Add a number to the claim count of each ancestor directory of a path. A
# directory without claims leaves the map.
#
# Usage: stow_sh::__count_claims_under path target_dir number
stow_sh::__count_claims_under() {
    local count
    stow_sh::__parent_of "$1"
    while [[ "$_stow_sh_parent" != "$2" && "$_stow_sh_parent" != "." && "$_stow_sh_parent" != "/" ]]; do
        # Read first: an arithmetic subscript expands twice, and a path with
        # $(...) runs as a command.
        count="${_stow_sh_claimed_under[$_stow_sh_parent]:-0}"
        count=$((count + $3))
        if [[ $count -gt 0 ]]; then
            _stow_sh_claimed_under["$_stow_sh_parent"]="$count"
        else
            unset '_stow_sh_claimed_under[$_stow_sh_parent]'
        fi
        stow_sh::__parent_of "$_stow_sh_parent"
    done
    return 0
}

# Claim a link path for a source.
#
# Usage: stow_sh::__claim source_path link_path claim_path target_dir
#   claim_path — canonical form of link_path, the key of the claim
stow_sh::__claim() {
    _stow_sh_claim_keys["$2"]="$3"
    [[ -n "${_stow_sh_claims[$3]+set}" ]] || stow_sh::__count_claims_under "$3" "$4" 1
    _stow_sh_claims["$3"]="$1"
}

# Give up the claim on a link path, if there is one.
#
# Usage: stow_sh::__release_claim link_path target_dir
stow_sh::__release_claim() {
    local claim_path="${_stow_sh_claim_keys[$1]:-}"
    unset '_stow_sh_claim_keys[$1]'
    [[ -n "$claim_path" && -n "${_stow_sh_claims[$claim_path]+set}" ]] || return 0
    unset '_stow_sh_claims[$claim_path]'
    stow_sh::__count_claims_under "$claim_path" "$2" -1
}

# Find the link of a package that this pass made at a path or above it.
#
# Usage: stow_sh::__find_own_claim link_path pkg_dir target_dir
# Sets: _stow_sh_claim_link — the link path of the claim
# Returns: 0 if the package has such a claim, 1 otherwise
stow_sh::__find_own_claim() {
    _stow_sh_claim_link="$1"
    if [[ -z "${_stow_sh_claim_keys[$1]+set}" ]]; then
        stow_sh::__has_ancestor_in "$1" _stow_sh_claim_keys "$3" || return 1
        _stow_sh_claim_link="$_stow_sh_parent"
    fi
    local claim_path="${_stow_sh_claim_keys[$_stow_sh_claim_link]}"
    stow_sh::__is_within "${_stow_sh_claims[$claim_path]:-}" "$2"
}

# Check if a path, or an ancestor of it, is one that this dry-run pass would
# delete. What the disk shows at the path is then void.
#
# Usage: stow_sh::__is_vacated path target_dir
# Returns: 0 if the path would be gone, 1 otherwise
stow_sh::__is_vacated() {
    [[ ${#_stow_sh_vacated[@]} -gt 0 ]] || return 1
    [[ -n "${_stow_sh_vacated[$1]+set}" ]] && return 0
    stow_sh::__has_ancestor_in "$1" _stow_sh_vacated "$2" && return 0

    # The pass can delete the path under another name.
    stow_sh::__real_path "$1" "$2"
    [[ "$_stow_sh_real_path" != "$1" ]] || return 1
    [[ -n "${_stow_sh_vacated[$_stow_sh_real_path]+set}" ]] \
        || stow_sh::__has_ancestor_in "$_stow_sh_real_path" _stow_sh_vacated "$2"
}

# Check in a dry-run pass that the real pass can create, move, or delete an
# entry of a directory. Without the check, the real pass stops halfway.
#
# The pass can create the directory, or replace it, before it changes the entry.
# The directory that counts is then the one that holds the topmost such path.
#
# Usage: stow_sh::__check_writable dir target_dir
# Returns: 0 if the directory is writable or in a real pass, 1 otherwise
stow_sh::__check_writable() {
    stow_sh::is_dry_run || return 0

    local dir="$1" path="$1"
    while [[ "$path" != "$2" && "$path" != "." && "$path" != "/" ]]; do
        if [[ ! -d "$path" || -n "${_stow_sh_vacated[$path]+set}" ]] \
            || { [[ -L "$path" ]] && stow_sh::__has_claims_under "$path" "$2"; }; then
            stow_sh::__parent_of "$path"
            dir="$_stow_sh_parent"
        fi
        stow_sh::__parent_of "$path"
        path="$_stow_sh_parent"
    done

    [[ -w "$dir" && -x "$dir" ]] && return 0
    stow_sh::log error "Conflict: no permission to change the entries of '$dir'"
    return 1
}

# Record that a dry-run pass would delete a link, and each parent directory
# that only holds deleted entries then. This mirrors the parent cleanup of
# __unlink. A link that exists only as a claim of the pass is not on disk, but
# its deletion can leave an empty directory behind too.
#
# Usage: stow_sh::__vacate link_path target_dir
# Returns: 0 on success, 1 if the real pass has no permission for a deletion
stow_sh::__vacate() {
    local path="$1"
    local target_dir="$2"

    local dir entry left deleted
    while true; do
        stow_sh::__parent_of "$path"
        dir="$_stow_sh_parent"

        # Number of entries of the parent that go away on disk.
        deleted=0
        if [[ (-e "$path" || -L "$path") && -z "${_stow_sh_vacated[$path]+set}" ]]; then
            deleted=1
            _stow_sh_vacated["$path"]=1
            stow_sh::__vacate_real_path "$path" "$target_dir"
            stow_sh::__check_writable "$dir" "$target_dir" || return 1
        fi
        [[ "$dir" == "$target_dir" || "$dir" == "/" || -L "$dir" ]] && return 0

        if [[ -n "${_stow_sh_vacate_left[$dir]+set}" ]]; then
            # Read first: an arithmetic subscript expands twice, and a path
            # with $(...) runs as a command.
            left="${_stow_sh_vacate_left[$dir]}"
            left=$((left - deleted))
        else
            left=0
            stow_sh::__list_dir "$dir"
            # shellcheck disable=SC2154  # set by __list_dir (path.sh)
            for entry in "${_stow_sh_entries[@]}"; do
                [[ -n "${_stow_sh_vacated[$entry]+set}" ]] || left=$((left + 1))
            done
        fi
        _stow_sh_vacate_left["$dir"]="$left"

        [[ $left -eq 0 ]] || return 0
        stow_sh::__has_claims_under "$dir" "$target_dir" && return 0
        path="$dir"
    done
}

# Record a deleted path under its real path too, if a symlink of the user lies
# above it. A later operation can meet the path under that name.
#
# Usage: stow_sh::__vacate_real_path path target_dir
stow_sh::__vacate_real_path() {
    local left
    stow_sh::__real_path "$1" "$2"
    [[ "$_stow_sh_real_path" != "$1" ]] || return 0
    _stow_sh_vacated["$_stow_sh_real_path"]=1
    stow_sh::__parent_of "$_stow_sh_real_path"
    [[ -n "${_stow_sh_vacate_left[$_stow_sh_parent]+set}" ]] || return 0
    left="${_stow_sh_vacate_left[$_stow_sh_parent]}"
    _stow_sh_vacate_left["$_stow_sh_parent"]=$((left - 1))
}

# Read a symlink's content (raw, not canonicalized) through the cache.
# Sets _stow_sh_readlink.
#
# Usage: stow_sh::__readlink_cached /path/to/symlink
stow_sh::__readlink_cached() {
    local p="$1"
    if [[ -n "${_stow_sh_readlink_cache[$p]+x}" ]]; then
        _stow_sh_readlink="${_stow_sh_readlink_cache[$p]}"
    else
        stow_sh::__read_link "$p"
        # shellcheck disable=SC2154  # set by __read_link (path.sh)
        _stow_sh_readlink="$_stow_sh_link_text"
        _stow_sh_readlink_cache["$p"]="$_stow_sh_readlink"
    fi
}

# Read the link of each target into the cache with one process, not with one
# process for each link. If the readlink of the platform cannot do that, or a link
# vanished, the cache stays as it is and __readlink_cached reads each link on its
# own.
#
# Usage: stow_sh::__prime_readlink_cache target_dir target1 target2 ...
stow_sh::__prime_readlink_cache() {
    local target_dir="$1"
    shift

    local target link_path
    local -a links=() contents=()
    local joined
    for target in "$@"; do
        [[ -z "$target" ]] && continue
        stow_sh::__link_rel "$target"
        # shellcheck disable=SC2154  # set by __link_rel (resolve.sh)
        link_path="${target_dir%/}/$_stow_sh_link_rel"
        [[ -L "$link_path" && -z "${_stow_sh_readlink_cache[$link_path]+x}" ]] && links+=("$link_path")
    done
    [[ ${#links[@]} -gt 0 ]] || return 0

    stow_sh::__is_portable && return 0
    # The number of records shows if the output is complete. GNU readlink ends
    # each with NUL. BSD readlink has no -z and ends each with a newline, so a
    # newline in the content of a link gives too many records. The empty record
    # shows there that no link failed. BusyBox readlink takes one link only.
    #
    # BSD readlink adds no newline to a content that ends with one, and the number
    # of records is then right although that newline is lost. The output of -n has
    # each byte of the contents, so a comparison with it finds the loss.
    mapfile -d '' -t contents < <(printf '%s\0' "${links[@]}" | xargs -0 readlink -z -- 2> /dev/null)
    if [[ ${#contents[@]} -ne ${#links[@]} ]]; then
        mapfile -t contents < <(printf '%s\0' "${links[@]}" | xargs -0 readlink -- 2> /dev/null && printf '\n')
        [[ ${#contents[@]} -eq $((${#links[@]} + 1)) && -z "${contents[-1]}" ]] || return 0
        IFS= read -r -d '' joined < <(printf '%s\0' "${links[@]}" | xargs -0 readlink -n -- 2> /dev/null) || true
        local IFS=''
        [[ "$joined" == "${contents[*]}" ]] || return 0
    fi

    local i
    for i in "${!links[@]}"; do
        link_path="${links[i]}"
        _stow_sh_readlink_cache["$link_path"]="${contents[i]}"
    done
}

# Log "Already stowed" at debug level only.
#
# This is not reported to stdout — it's not actionable information.
# The user cares about what changed, not what was already fine.
#
# Usage: stow_sh::__log_already_stowed "description"
stow_sh::__log_already_stowed() {
    stow_sh::log debug 1 "Already stowed: $1"
}

# Run one operation and report it. This is the single place that branches on
# dry-run for a reported operation.
#
# A dry-run logs and reports the operation with a "WOULD" prefix, and does not
# run the command. A real run reports the operation only after the command
# succeeds. A command that fails gives an error, because the callers run under
# "||", where set -e has no effect.
#
# Usage: stow_sh::__run_op dry_log dry_report log symbol report command [args ...]
#   dry_log, dry_report — dry-run texts, without the "WOULD " prefix
#   log — debug text of a real run
#   symbol, report — report line of a real run
#   command, args — the command that performs the operation
# Returns: 0 if the command succeeded, 1 if it failed, 2 on a dry-run
stow_sh::__run_op() {
    local dry_log="$1" dry_report="$2" log_text="$3" symbol="$4" report_text="$5"
    shift 5

    if stow_sh::is_dry_run; then
        stow_sh::log debug 1 "WOULD $dry_log"
        stow_sh::report "?" "WOULD $dry_report"
        return 2
    fi
    stow_sh::log debug 1 "$log_text"
    if ! "$@"; then
        stow_sh::log error "Operation failed: $log_text"
        return 1
    fi
    stow_sh::report "$symbol" "$report_text"
    return 0
}

# Delete a symlink and drop its cached content.
#
# Usage: stow_sh::__delete_link link_path
# Returns: 0 on success, 1 if the deletion failed
stow_sh::__delete_link() {
    local link_path="$1"
    rm "$link_path" || return 1
    # Single quotes: unset expands the subscript itself. In double quotes it
    # expands twice, and a path with $(...) runs as a command.
    unset '_stow_sh_readlink_cache[$link_path]' '_stow_sh_foreign_dirs[$link_path]'
}

# Create a symlink at a path that holds nothing. An existing path is an error.
#
# -n keeps ln from following a symlink to a directory. The check covers a real
# directory, where ln would create the link inside it. No option for that exists
# on each platform.
#
# Usage: stow_sh::__make_link content link_path
# Returns: 0 on success, 1 if the path is a directory, or the status of ln
stow_sh::__make_link() {
    if [[ -d "$2" && ! -L "$2" ]]; then
        stow_sh::log error "Refusing to create a link in the directory '$2'"
        return 1
    fi
    ln -sn -- "$1" "$2" || return
    _stow_sh_made_links["$2"]=1
}

# Move a file or a directory to a path. A file there is replaced. A directory
# there, also through a symlink, is an error, because mv would move the entry
# into it. No option against that exists on each platform.
#
# -f keeps mv from asking about a file without write permission on a terminal. The
# answer "no" would stop a run in the middle.
#
# Usage: stow_sh::__move source_path dest_path
# Returns: 0 on success, 1 if the path is a directory, or the status of mv
stow_sh::__move() {
    if [[ -d "$2" ]]; then
        stow_sh::log error "Refusing to move '$1' into the directory '$2'"
        return 1
    fi
    mv -f -- "$1" "$2"
}

# Replace a directory symlink with an empty real directory.
#
# Usage: stow_sh::__link_to_dir link_path
# Returns: 0 on success, 1 if a command failed
stow_sh::__link_to_dir() {
    stow_sh::__delete_link "$1" && mkdir "$1"
}

# Stow resolved targets from a package into the target directory.
#
# Each entry in resolved_targets is a relative path from pkg_dir. It may
# be a directory (fold point) or a file. Annotated entries (##) have
# conditions evaluated and annotations stripped from the link name.
#
# Usage: stow_sh::stow_package pkg_dir target_dir target1 target2 ...
# Returns: 0 on success, 1 if any target had a conflict that couldn't be resolved
stow_sh::stow_package() {
    local pkg_dir="$1"
    local target_dir="$2"
    shift 2

    local had_error=false
    stow_sh::__plan_and_sweep "$pkg_dir" "$target_dir" "$@" || had_error=true
    stow_sh::__link_targets "$pkg_dir" "$target_dir" "$@" || had_error=true
    stow_sh::__drop_empty_unfolds || had_error=true

    [[ "$had_error" == true ]] && return 1
    return 0
}

# Restow a package: unstow it, then stow it again.
#
# The sweep for stale fold points runs before the unstow. The unstow deletes a
# fold point without a look at the files that it serves, so an application's
# file would stay in the package and vanish from the target.
#
# Usage: stow_sh::restow_package pkg_dir target_dir unstow_name stow_name
#   unstow_name, stow_name — names of the arrays with the resolved targets
# Returns: 0 on success, 1 if any target had an error
stow_sh::restow_package() {
    local pkg_dir="$1"
    local target_dir="$2"
    local -n _restow_unstow="$3"
    local -n _restow_stow="$4"

    local had_error=false
    if ! stow_sh::__plan_and_sweep "$pkg_dir" "$target_dir" "${_restow_stow[@]}"; then
        # A dry-run goes on, so that it shows each conflict.
        stow_sh::is_dry_run || return 1
        had_error=true
    fi
    stow_sh::__unlink_targets "$pkg_dir" "$target_dir" "${_restow_unstow[@]}" || had_error=true
    stow_sh::__link_targets "$pkg_dir" "$target_dir" "${_restow_stow[@]}" || had_error=true
    stow_sh::__drop_empty_unfolds || had_error=true

    [[ "$had_error" == true ]] && return 1
    return 0
}

# Record the plan for a package, then take apart its stale fold points.
#
# Usage: stow_sh::__plan_and_sweep pkg_dir target_dir target1 target2 ...
# Returns: 0 on success, 1 if a stale fold point could not come apart
stow_sh::__plan_and_sweep() {
    local pkg_dir="$1"
    local target_dir="$2"

    # Record the plan before the run creates a link. The run then checks each
    # target against the full plan, not against the targets seen so far.
    _stow_sh_pkg_mutated=false
    stow_sh::__record_plan "$@"

    # Sweep for stale fold points before the link loop. The loop's own
    # detection needs a planned link below a fold point, and a fold point
    # whose whole subtree the filter removed has none.
    stow_sh::__sweep stow "$pkg_dir" "" "$target_dir"
}

# Record the plan for a package: the link paths and the package paths of its
# targets. The plan keeps the targets that fail their conditions. A fold point
# with a failed condition is no proof that the fold point is stale.
#
# Usage: stow_sh::__record_plan pkg_dir target_dir target1 target2 ...
stow_sh::__record_plan() {
    local pkg_dir="$1"
    local target_dir="$2"
    shift 2

    _stow_sh_planned_links=()
    _stow_sh_planned_sources=()
    _stow_sh_planned_source_dirs=()
    local _plan_target
    for _plan_target in "$@"; do
        [[ -z "$_plan_target" ]] && continue
        stow_sh::__link_rel "$_plan_target"
        _stow_sh_planned_links["${target_dir%/}/$_stow_sh_link_rel"]=1
        _stow_sh_planned_sources["$pkg_dir/$_plan_target"]=1
        stow_sh::__mark_ancestors "$pkg_dir/$_plan_target" _stow_sh_planned_source_dirs "$pkg_dir"
    done
}

# Create the link for each resolved target whose conditions pass.
#
# Usage: stow_sh::__link_targets pkg_dir target_dir target1 target2 ...
# Returns: 0 on success, 1 if any target had a conflict that couldn't be resolved
stow_sh::__link_targets() {
    local pkg_dir="$1"
    local target_dir="$2"
    shift 2
    local -a resolved_targets=("$@")

    stow_sh::log debug 1 "Stowing ${#resolved_targets[@]} targets from '$pkg_dir' into '$target_dir'"
    stow_sh::__prime_readlink_cache "$target_dir" "${resolved_targets[@]}"

    local had_error=false
    local target
    for target in "${resolved_targets[@]}"; do
        [[ -z "$target" ]] && continue

        # Evaluate ## conditions — skip target if conditions fail
        if stow_sh::has_annotation "$target"; then
            if ! stow_sh::check_conditions "$target"; then
                stow_sh::log debug 1 "Skipping '$target' — conditions not met"
                stow_sh::report "~" "skip $target (conditions not met)"
                continue
            fi
        fi

        # Compute source (what the symlink points to) and link path
        local source_path="$pkg_dir/$target"
        stow_sh::__link_rel "$target"
        local link_path="${target_dir%/}/$_stow_sh_link_rel"

        stow_sh::__create_link "$source_path" "$link_path" "$pkg_dir" "$target_dir" || had_error=true
    done

    if [[ "$had_error" == true ]]; then
        return 1
    fi
    return 0
}

# Unstow a package: remove the links of the resolved targets, then the links of
# the package that no target covers. The filter can remove a file or a whole
# folded directory from the targets, and a symlink of the package is never one.
#
# Usage: stow_sh::unstow_package pkg_dir target_dir target1 target2 ...
# Returns: 0 on success, 1 if any target had an error
stow_sh::unstow_package() {
    local had_error=false
    stow_sh::__unlink_targets "$@" || had_error=true

    # The sweep prunes at planned links, and an unstow plans none.
    _stow_sh_planned_links=()
    stow_sh::__sweep unstow "$1" "" "$2" || had_error=true

    [[ "$had_error" == true ]] && return 1
    return 0
}

# Remove the symlinks of resolved targets that point into the package.
#
# Usage: stow_sh::__unlink_targets pkg_dir target_dir target1 target2 ...
# Returns: 0 on success, 1 if any target had an error
stow_sh::__unlink_targets() {
    local pkg_dir="$1"
    local target_dir="$2"
    shift 2
    local -a resolved_targets=("$@")

    local had_error=false

    # Reset ancestor tracking for this package (global so __remove_link can access it).
    # Prevents duplicate reports when multiple files share the same ancestor fold point.
    declare -gA _stow_sh_handled_ancestors=()
    # Link paths that __skip_unowned reported for this package.
    declare -gA _stow_sh_skipped_links=()

    stow_sh::log debug 1 "Unstowing ${#resolved_targets[@]} targets from '$pkg_dir' out of '$target_dir'"
    stow_sh::__prime_readlink_cache "$target_dir" "${resolved_targets[@]}"

    local target
    for target in "${resolved_targets[@]}"; do
        [[ -z "$target" ]] && continue

        # Compute the link path (annotation stripping + dotfiles translation)
        stow_sh::__link_rel "$target"
        local link_path="${target_dir%/}/$_stow_sh_link_rel"
        local source_path="$pkg_dir/$target"

        stow_sh::__remove_link "$source_path" "$link_path" "$pkg_dir" "$target_dir" || had_error=true
    done

    if [[ "$had_error" == true ]]; then
        return 1
    fi
    return 0
}

# --- Internal helpers ---

# Walk the package and handle each of its links that no target covers.
#
# The per-file detection in __create_link and __remove_link needs a target
# below the fold point. A fold point whose whole subtree the filter removed
# has none, so no file ever finds it (#5). This sweep checks the target
# directly: for each package entry, compute its link path and look there.
#
#   * A path the plan holds — prune. As a symlink, it is a correct fold
#     point that serves everything below it. As a real directory, the
#     link loop auto-unfolds it and links its children, so every fold
#     point below it serves planned content.
#   * A symlink where the package has a directory, into the package, that the
#     plan does not hold — stale. A stow takes the fold point apart under the
#     usual rules (__unfold_stale). An unstow deletes it (__unlink_swept_fold).
#   * A symlink where the package has a file or a symlink — an unstow deletes it
#     if stow made it (__unlink_swept_link). A stow leaves it.
#   * A real directory — descend: a deeper link can hide below it.
#   * A foreign symlink to a directory — it stays, and the walk descends, because
#     a stow links through it.
#   * Anything else — prune. Below a path that does not exist at the target,
#     nothing is stowed. A path in the stow source directory is package
#     content, not a target.
#
# The walk descends only where the target mirrors the package with
# directories, so the cost is a few lstat calls per run.
#
# Usage: stow_sh::__sweep stow|unstow pkg_dir rel target_dir [real_dir]
#   rel — package-relative directory, "" at the package root
#   real_dir — canonical path of the directory that rel maps to at the target
#              (default: target_dir)
# Returns: 0 on success, 1 if an operation reported an error
stow_sh::__sweep() {
    local mode="$1"
    local pkg_dir="$2"
    local rel="$3"
    local target_dir="$4"
    local real_dir="${5:-$4}"

    local had_error=false
    local entry name link_path real_path is_dir link_target
    stow_sh::__list_dir "$pkg_dir${rel:+/$rel}"
    # shellcheck disable=SC2154  # set by __list_dir (path.sh)
    for entry in "${_stow_sh_entries[@]}"; do
        is_dir=false
        [[ -d "$entry" && ! -L "$entry" ]] && is_dir=true
        [[ "$is_dir" == true || "$mode" == unstow ]] || continue
        name="${entry##*/}"
        [[ -z "$rel" && "$name" == ".git" ]] && continue
        stow_sh::__link_rel "${rel:+$rel/}$name"
        link_path="${target_dir%/}/$_stow_sh_link_rel"
        if [[ -L "$entry" ]]; then
            # The scan never emits a symlink, so its annotation stays in the
            # name of the link.
            stow_sh::__dotfiles_translate_var "$name"
            link_path="${link_path%/*}/$_stow_sh_dtrans"
        fi

        real_path="${real_dir%/}/${link_path##*/}"

        # The plan covers this path — prune, whatever its current form.
        [[ -n "${_stow_sh_planned_links[$link_path]+set}" ]] && continue
        stow_sh::__is_vacated "$link_path" "$target_dir" && continue
        stow_sh::__is_in_source "$real_path" "$target_dir" && continue

        if [[ "$is_dir" == false ]]; then
            stow_sh::__unlink_swept_link "$entry" "$link_path" "$real_path" "$target_dir" || had_error=true
        elif [[ -n "${_stow_sh_claims[$real_path]+set}" ]]; then
            # This pass has a link here, of another package. A dry-run still
            # sees the fold point that the link replaces.
            continue
        elif [[ -L "$link_path" ]]; then
            stow_sh::__canonical_path "$link_path"
            link_target="$_stow_sh_canonical"
            # After the operation, the target below holds only fresh content,
            # and a kept symlink hides nothing of stow's. No descent.
            if stow_sh::__is_within "$link_target" "$pkg_dir"; then
                if [[ "$mode" == stow ]]; then
                    stow_sh::__unfold_stale "$link_path" "$link_target" "$target_dir" || had_error=true
                else
                    stow_sh::__unlink_swept_fold "$link_path" "$real_path" "$link_target" "$pkg_dir" "$target_dir" || had_error=true
                fi
            elif [[ -d "$link_path" ]]; then
                # A link_target in the source directory gives no entry below:
                # each real_path fails the source check above.
                stow_sh::__sweep "$mode" "$pkg_dir" "${rel:+$rel/}$name" "$target_dir" "$link_target" || had_error=true
            fi
        elif [[ -d "$link_path" ]]; then
            stow_sh::__sweep "$mode" "$pkg_dir" "${rel:+$rel/}$name" "$target_dir" "$real_path" || had_error=true
        fi
    done

    [[ "$had_error" == true ]] && return 1
    return 0
}

# Delete a fold point of the package that the sweep of an unstow found. An unstow
# moves no file, so the warning names the place of what the fold point served.
#
# A dry-run still sees a symlink where this pass makes a link or a directory.
# A user's link to another path of the package stays.
#
# Usage: stow_sh::__unlink_swept_fold fold_link real_path source_dir pkg_dir \
#        target_dir
#   real_path — canonical form of fold_link, the key of a claim
# Returns: 0 on success, 1 if a command failed or would fail
stow_sh::__unlink_swept_fold() {
    [[ -z "${_stow_sh_claims[$2]+set}" && -z "${_stow_sh_claimed_under[$2]+set}" ]] || return 0
    stow_sh::__is_own_link "$3" "$1" "$4" "$5" || return 0
    stow_sh::__unlink "$1" "$5" || return 1
    stow_sh::is_preflight || stow_sh::log warn "Fold point '$1' served filtered files. They stay in the package at '$3'."
}

# Delete the link to a file or a symlink of the package that the sweep of an
# unstow found: a filtered file, or a symlink that an auto-unfold linked.
#
# The link must have the exact content that stow writes for the entry. A link
# that resolves to the same file can be one of the user, or the entry can be a
# symlink to a file of another package.
#
# Usage: stow_sh::__unlink_swept_link entry link_path real_path target_dir
#   entry — path of the file or symlink in the package
#   real_path — canonical form of link_path, the key of a claim
# Returns: 0 on success, 1 if a command failed or would fail
stow_sh::__unlink_swept_link() {
    [[ -L "$2" ]] || return 0
    [[ "${_stow_sh_claims[$3]:-$1}" == "$1" && -z "${_stow_sh_claimed_under[$3]+set}" ]] || return 0
    stow_sh::__readlink_cached "$2"
    stow_sh::__parent_of "$3"
    stow_sh::__relpath "$_stow_sh_parent" "$1"
    # shellcheck disable=SC2154  # set by __relpath (path.sh)
    [[ "$_stow_sh_readlink" == "$_stow_sh_rel" ]] || return 0
    stow_sh::__unlink "$2" "$4"
}

# Take a stale fold point apart. Replace the directory symlink with a real
# directory. Then move each file that the run does not plan to link. The
# files move out of the package and into the target.
#
# The move is the purpose of the operation, not a side effect. An
# application wrote such a file through the fold point, so the write landed
# in the package. The package does not track the file, because a tracked
# file does not make a fold point stale. A file that stays in the package
# hides application state in the repository, where `git clean` removes it.
# A file that moves to the target stays where the application reads it.
#
# Usage: stow_sh::__unfold_stale fold_link source_dir target_dir [reason]
#   fold_link — the directory symlink at the target
#   source_dir — canonical path it points to, inside the package
#   reason — text for the report (default: stale fold point)
# Returns: 0 on success, 1 if a command failed or an entry could not move
stow_sh::__unfold_stale() {
    local fold_link="$1"
    local source_dir="$2"
    local target_dir="$3"
    local reason="${4:-stale fold point}"
    _stow_sh_fold_kept=false

    local real_link
    stow_sh::__real_path "$fold_link" "$target_dir"
    real_link="$_stow_sh_real_path"
    fold_link="${_stow_sh_unfold_names[$real_link]:-$fold_link}"
    _stow_sh_unfold_names["$real_link"]="$fold_link"

    # Each planned file below the fold point finds it again, and a dry-run
    # pass keeps it. Act one time for each pass, and repeat the outcome.
    if [[ -n "${_stow_sh_unfolded_folds[$fold_link]+set}" ]]; then
        case "${_stow_sh_unfolded_folds[$fold_link]}" in
            kept)
                _stow_sh_fold_kept=true; return 0
                ;;
            error) return 1 ;;
            *) return 0 ;;
        esac
    fi

    # A fold point that serves only planned files comes apart without a move,
    # so the eviction rules do not apply to it. The plan holds each file of a
    # directory that it links as a whole.
    local needs_evict=false
    if [[ -z "${_stow_sh_planned_sources[$source_dir]+set}" ]] \
        && ! stow_sh::__has_ancestor_in "$source_dir" _stow_sh_planned_sources; then
        stow_sh::__has_unplanned "$source_dir" && needs_evict=true
    fi

    # --no-evict: keep the fold point and tell the user what it hides. The
    # files stay visible at the target through the symlink, so nothing
    # breaks, but they live in the package until the user acts.
    if [[ "$needs_evict" == true ]] && ! stow_sh::is_evict; then
        _stow_sh_unfolded_folds["$fold_link"]="kept"
        _stow_sh_fold_kept=true
        stow_sh::is_preflight || stow_sh::log warn "Stale fold point kept (--no-evict): '$fold_link' serves filtered files from inside the package. Re-run with --evict to unfold it, or with -n --evict to preview."
        return 0
    fi

    # Eviction moves only files that git does not track. A package outside a
    # git work tree gives no way to tell package content from application
    # state, so keep the fold point and warn.
    if [[ "$needs_evict" == true ]] && ! git -C "$source_dir" rev-parse --is-inside-work-tree &> /dev/null; then
        _stow_sh_unfolded_folds["$fold_link"]="kept"
        _stow_sh_fold_kept=true
        stow_sh::is_preflight || stow_sh::log warn "Stale fold point kept: '$fold_link' — the package is outside a git work tree, so stow.sh cannot tell package content from application state. Unfold it manually if intended."
        return 0
    fi

    # Without the list of tracked files, the walk would move repository content.
    if [[ "$needs_evict" == true ]] && ! git -C "$source_dir" ls-files -z > /dev/null; then
        stow_sh::log error "Cannot list the tracked files in '$source_dir' — '$fold_link' stays"
        _stow_sh_unfolded_folds["$fold_link"]="error"
        return 1
    fi

    # Record each tracked file below the fold point, and each parent
    # directory of a tracked file. The walk refuses to move them.
    _stow_sh_evict_tracked=()
    local _tracked
    while IFS= read -r -d '' _tracked; do
        _stow_sh_evict_tracked["$_tracked"]=1
        while [[ "$_tracked" == */* ]]; do
            _tracked="${_tracked%/*}"
            _stow_sh_evict_tracked["$_tracked"]=1
        done
    done < <(git -C "$source_dir" ls-files -z 2> /dev/null)

    stow_sh::__parent_of "$fold_link"
    if ! stow_sh::__check_writable "$_stow_sh_parent" "$target_dir"; then
        _stow_sh_unfolded_folds["$fold_link"]="error"
        return 1
    fi

    # A directory after the pass, also if no claim lies below it.
    local count="${_stow_sh_claimed_under[$real_link]:-0}"
    _stow_sh_claimed_under["$real_link"]=$((count + 1))

    local status=0
    stow_sh::__run_op \
        "unfold $reason: '$fold_link' -> '$source_dir'" \
        "unfold $fold_link ($reason)" \
        "Unfolding $reason: '$fold_link' -> '$source_dir'" \
        "+" "unfold $fold_link ($reason)" \
        stow_sh::__link_to_dir "$fold_link" || status=$?

    # The walk needs the real directory. A dry-run walks without it.
    [[ $status -eq 2 ]] && status=0
    if [[ $status -eq 0 && "$needs_evict" == true ]]; then
        stow_sh::__unfold_stale_walk "$source_dir" "$fold_link" "" "$target_dir" "$real_link" || status=1
    fi

    if [[ $status -ne 0 ]]; then
        _stow_sh_unfolded_folds["$fold_link"]="error"
        return 1
    fi
    _stow_sh_unfolded_folds["$fold_link"]="unfolded"
    return 0
}

# Remove each directory that an unfold made and that got no entry, or only the
# given one. That happens when the conditions of every file below it fail. The
# parent directories are older than the run, so they stay.
#
# Usage: stow_sh::__drop_empty_unfolds [fold_link]
#   fold_link — a key of _stow_sh_unfolded_folds
# Returns: 0 on success, 1 if a directory could not be removed
stow_sh::__drop_empty_unfolds() {
    local dir real_dir left
    for real_dir in "${!_stow_sh_unfold_names[@]}"; do
        dir="${_stow_sh_unfold_names[$real_dir]}"
        [[ $# -eq 0 || "$dir" == "$1" ]] || continue

        # The unfold itself counts as one claim. More claims are entries.
        [[ "${_stow_sh_unfolded_folds[$dir]:-}" == unfolded ]] || continue
        [[ "${_stow_sh_claimed_under[$real_dir]:-0}" -eq 1 ]] || continue

        if stow_sh::is_dry_run; then
            _stow_sh_vacated["$dir"]=1
            stow_sh::__parent_of "$dir"
            if [[ -n "${_stow_sh_vacate_left[$_stow_sh_parent]+set}" ]]; then
                left="${_stow_sh_vacate_left[$_stow_sh_parent]}"
                _stow_sh_vacate_left["$_stow_sh_parent"]=$((left - 1))
            fi
        else
            stow_sh::__is_dir_empty "$dir" || continue
            stow_sh::log debug 2 "Removing empty directory: '$dir'"
            if ! rmdir "$dir"; then
                stow_sh::log error "Cannot remove empty directory: '$dir'"
                return 1
            fi
        fi
        unset '_stow_sh_claimed_under[$real_dir]'
        _stow_sh_unfolded_folds["$dir"]="dropped"
    done
    return 0
}

# Find the package that a fold point or a file link belongs to. A symlink of the
# user into a package maps to another link path, and is no link of the package.
#
# A package can lie at any depth of the source directory, so each directory above
# the link target can be the package. The shortest one that maps to the link path
# is. A directory below a package of the run is content of that package, not a
# package of its own.
#
# A symlink of the user can give the link a second path (~/.config → ~/cfg). The
# link then belongs to the package under that path.
#
# Usage: stow_sh::__find_fold_package source_dir fold_link target_dir
#   source_dir — canonical path that the link points to
# Sets: _stow_sh_fold_package
#       _stow_sh_fold_name — the link path that the package gives to the link
# Returns: 0 if a package has this link, 1 otherwise
stow_sh::__find_fold_package() {
    stow_sh::__is_in_source "$1" "$3" || return 1

    # shellcheck disable=SC2154  # set by setup_paths (args.sh)
    local -a packages=("${_stow_sh_run_packages[@]}")
    local -a parents=()
    local dir="$1" package real_link
    while dir="${dir%/*}" && [[ "$dir" != "$_stow_sh_source" ]] && stow_sh::__is_in_source "$dir" "$3"; do
        for package in "${packages[@]}"; do
            stow_sh::__is_within "$dir" "$package" && continue 2
        done
        parents=("$dir" "${parents[@]}")
    done
    packages+=("${parents[@]}")

    for package in "${packages[@]}"; do
        if stow_sh::__is_own_link "$1" "$2" "$package" "$3"; then
            _stow_sh_fold_package="$package"
            _stow_sh_fold_name="$2"
            return 0
        fi
    done

    stow_sh::__real_path "$2" "$3"
    real_link="$_stow_sh_real_path"
    for package in "${packages[@]}"; do
        [[ "$1" == "$package"/* ]] || continue
        stow_sh::__link_rel "${1#"$package"/}"
        _stow_sh_fold_name="${3%/}/$_stow_sh_link_rel"
        stow_sh::__real_path "$_stow_sh_fold_name" "$3"
        if [[ "$_stow_sh_real_path" == "$real_link" ]]; then
            _stow_sh_fold_package="$package"
            return 0
        fi
    done
    return 1
}

# Find the package that a link belongs to, if that is certain.
#
# A package of the run is certain, and so is a package at the top level of the
# source directory, also one that is a symlink to another place. A hidden
# directory (.git) and a directory at a deeper level are not, if the run does not
# name them. A deeper one can be the content of a package, and a link of the user
# into it has the form of a link of a package.
#
# Usage: stow_sh::__find_link_owner holder link_path target_dir
#   holder — canonical path that the link leads to
# Sets: _stow_sh_link_owner
#       _stow_sh_owner_label — name of the package for a message: the path in the
#           source directory, or the last component of a path outside it
# Returns: 0 if a certain package has this link, 1 otherwise
stow_sh::__find_link_owner() {
    stow_sh::__find_fold_package "$@" || return 1
    _stow_sh_link_owner="$_stow_sh_fold_package"

    local package is_certain=false
    if [[ "${_stow_sh_link_owner%/*}" == "${_stow_sh_source%/}" && "${_stow_sh_link_owner##*/}" != .* ]]; then
        is_certain=true
    else
        for package in "${_stow_sh_run_packages[@]}" "${_stow_sh_outer_packages[@]}"; do
            [[ "$package" == "$_stow_sh_link_owner" ]] || continue
            is_certain=true
            break
        done
    fi
    [[ "$is_certain" == true ]] || return 1

    _stow_sh_owner_label="${_stow_sh_link_owner##*/}"
    if [[ "$_stow_sh_link_owner" == "${_stow_sh_source%/}"/* ]]; then
        _stow_sh_owner_label="${_stow_sh_link_owner#"${_stow_sh_source%/}"/}"
    fi
}

# Check if a package meets the link of another package, and only one of the two
# can have the path. Two directories can share the path: the fold point splits.
#
# Usage: stow_sh::__is_link_of_other source_path link_path holder pkg_dir target_dir
#   holder — canonical path that the link leads to, or an empty string
# Sets: _stow_sh_owner_label — the other package
# Returns: 0 if another package has the link, 1 otherwise
stow_sh::__is_link_of_other() {
    [[ -n "$3" ]] || return 1
    [[ -d "$1" && -d "$3" ]] && return 1
    stow_sh::__find_link_owner "$3" "$2" "$5" || return 1
    [[ "$_stow_sh_link_owner" != "$4" ]]
}

# Decide between two packages for one link path, with the regexes of --defer and
# --override. The regexes match the link path relative to the target directory,
# as the package gives it.
#
# The check of the claims and the check of the disk both ask this function. A
# condition in only one of them would let the pre-flight pass and the apply pass
# fail.
#
# Usage: stow_sh::__precedence source_path link_path holder pkg_dir target_dir
#   holder — canonical path that the link of the other package leads to
# Sets: _stow_sh_precedence — "defer" to keep the link, "override" to replace it
#       _stow_sh_owner_label — the other package
# Returns: 0 if a regex decides, 1 otherwise
stow_sh::__precedence() {
    # shellcheck disable=SC2154  # set by parse_args (args.sh)
    [[ ${#_stow_sh_defer[@]} -gt 0 || ${#_stow_sh_override[@]} -gt 0 ]] || return 1
    stow_sh::__is_link_of_other "$@" || return 1

    local rel="${2#"${5%/}"/}"
    if stow_sh::__matches_any_regex "$rel" _stow_sh_defer; then
        _stow_sh_precedence=defer
    elif stow_sh::__matches_any_regex "$rel" _stow_sh_override; then
        _stow_sh_precedence=override
    else
        return 1
    fi
}

# Report a path that a package leaves to another package.
#
# Usage: stow_sh::__report_deferred link_path label
stow_sh::__report_deferred() {
    stow_sh::log debug 1 "Skipping '$1' — deferred to package '$2'"
    stow_sh::report "~" "skip $1 (deferred to package $2)"
}

# Split a fold point of another package, so that this package can link into the
# same directory. A real directory takes the place of the fold point, and the
# other package gets a link for each of its targets there. __targets_into folds
# nothing that a package of the run needs as a directory, so one split is
# enough for all levels below.
#
# A run must not change what a package that it does not stow serves at the
# target. If the split would do that (see __is_split_neutral), the fold point
# stays, and that is a conflict, which --force and --adopt do not resolve. If
# the run stows the other package too, the eviction rules of __unfold_stale
# decide about its filtered files. A link that lies in the source directory
# itself, seen through a symlink, is package content and stays too.
#
# Usage: stow_sh::__split_fold fold_link link_path target_dir
#   link_path — the link that needs the directory: fold_link, or a path below it
# Returns: 0 if the directory is open, 1 on a conflict or a failed command
stow_sh::__split_fold() {
    local fold_link="$1"
    local link_path="$2"
    local target_dir="$3"

    local source_dir other_pkg fold_name
    stow_sh::__canonical_path "$fold_link"
    source_dir="$_stow_sh_canonical"
    stow_sh::__find_fold_package "$source_dir" "$fold_link" "$target_dir" || return 1
    other_pkg="$_stow_sh_fold_package"
    fold_name="$_stow_sh_fold_name"

    # The functions below read the plan. These locals hide the plan of the
    # package that the caller stows.
    local -A _stow_sh_planned_links=() _stow_sh_planned_sources=() _stow_sh_planned_source_dirs=()
    local _stow_sh_pkg_mutated=false _stow_sh_fold_kept=false

    # The links of the other package restore what the fold point served, so
    # --defer and --override do not apply to them.
    local -a _stow_sh_defer=() _stow_sh_override=()

    local -a other_targets=() split_targets=()
    local target can_split=true remedy=""
    stow_sh::__targets_into other_targets "$other_pkg" || return 1
    for target in "${other_targets[@]}"; do
        [[ "$other_pkg/$target" == "$source_dir"/* ]] && split_targets+=("$target")
        stow_sh::__is_within "$source_dir" "$other_pkg/$target" && can_split=false
    done
    stow_sh::__record_plan "$other_pkg" "$target_dir" "${split_targets[@]}"

    stow_sh::__parent_of "$fold_link"
    stow_sh::__canonical_path "$_stow_sh_parent"
    if stow_sh::__is_in_source "$_stow_sh_canonical" "$target_dir"; then
        can_split=false
    elif ! stow_sh::__is_linked_by_run "$other_pkg" \
        && ! stow_sh::__is_split_neutral "$source_dir" "$other_pkg" "${split_targets[@]}"; then
        can_split=false
        remedy="stow that package in the same run to share the directory"
    fi
    if [[ "$can_split" == true ]]; then
        stow_sh::__unfold_stale "$fold_name" "$source_dir" "$target_dir" "shared fold point" || return 1
        if [[ "$_stow_sh_fold_kept" == true ]]; then
            can_split=false
            remedy="it serves entries that this run does not move, so unstow that package in an earlier run"
        fi
    fi
    if [[ "$can_split" == false ]]; then
        stow_sh::__log_fold_conflict "$fold_link" "$source_dir" "$link_path" "$remedy"
        return 1
    fi

    stow_sh::__link_targets "$other_pkg" "$target_dir" "${split_targets[@]}" || return 1
    stow_sh::__drop_empty_unfolds "$fold_name"
}

# Check if the split of a fold point keeps what the fold point serves. It does
# not if the directory holds an entry that is no target (a filtered file, or a
# symlink), if the conditions of a target fail in this run, or if a link gets
# another name than the entry in the package. The fold point serves the names of
# the package, and the links use the annotations and --dotfiles of this run.
#
# Usage: stow_sh::__is_split_neutral source_dir pkg_dir [target ...]
#   source_dir — canonical path that the fold point points to
#   target — targets of its package below source_dir, which the plan holds
# Returns: 0 if the links of the targets serve the same files, 1 otherwise
stow_sh::__is_split_neutral() {
    local prefix="${1#"$2"/}"
    stow_sh::__has_unplanned "$1" && return 1
    shift 2

    local target name
    for target in "$@"; do
        stow_sh::check_conditions "$target" || return 1
        name="${target#"$prefix"/}"
        stow_sh::__link_rel "$name"
        [[ "$_stow_sh_link_rel" == "$name" ]] || return 1
    done
    return 0
}

# Report a fold point of another package that stands in the way of a link.
#
# Usage: stow_sh::__log_fold_conflict fold_link source_dir link_path [remedy]
#   remedy — what the user can do about it
stow_sh::__log_fold_conflict() {
    local effect="so '$3' cannot be created below it"
    [[ "$1" == "$3" ]] && effect="and it cannot come apart"
    stow_sh::log error "Conflict: '$1' is a fold point of another package (-> '$2'), $effect${4:+ — $4}"
}

# Split the fold point that __create_link met, then create the link.
#
# Usage: stow_sh::__split_and_link source_path link_path pkg_dir target_dir
# Returns: 0 on success, 1 on a conflict or a failed command
stow_sh::__split_and_link() {
    stow_sh::__split_fold "$_stow_sh_shared_fold" "$2" "$4" || return 1
    stow_sh::__create_link "$@"
}

# Check if a fold point serves an entry that the plan does not hold.
#
# Usage: stow_sh::__has_unplanned source_dir
#   source_dir — canonical path of a directory in the package
# Returns: 0 if there is such an entry at any depth, 1 otherwise
stow_sh::__has_unplanned() {
    local entry
    stow_sh::__list_dir "$1"
    for entry in "${_stow_sh_entries[@]}"; do
        [[ -n "${_stow_sh_planned_sources[$entry]+set}" ]] && continue
        [[ -n "${_stow_sh_planned_source_dirs[$entry]+set}" ]] || return 0
        stow_sh::__has_unplanned "$entry" && return 0
    done
    return 1
}

# Walk the source directory of a stale fold point. Move each entry that the
# run does not plan to link.
#
# The plan from stow_package gives three cases for each entry:
#   * The entry is a planned target. Leave it. The target loop in stow_package
#     creates it as a file link or as an inner fold point, or skips it if its
#     conditions fail.
#   * The entry holds planned targets deeper down. If it holds unplanned
#     entries too, make the directory and walk into it to move them. If not,
#     leave it to the target loop, which makes the directories it needs.
#   * Neither case applies. This run links nothing in the entry, so the
#     entry moves to the target.
#
# A move needs one more permission: git must not track the entry. A tracked
# file that drops out of the plan points at a transient filter — a one-off
# -I or -i flag, or a new .stowignore pattern — and a move would pull
# repository content out of the repository. That is an error, and the
# pre-flight turns it into an atomic abort. An untracked file is the
# application state that #4 describes, and it moves.
#
# A tracked symlink is the exception: the scan never emits symlinks, so
# no plan can hold one, and only the fold point served it. The walk keeps
# it in the package and creates a link to it at the target (#11).
#
# Usage: stow_sh::__unfold_stale_walk source_dir dest_dir rel_prefix target_dir \
#        real_dest_dir
#   rel_prefix — path of source_dir relative to the fold point's source,
#                or "" at the fold point itself. Keys _stow_sh_evict_tracked.
#   real_dest_dir — real path of dest_dir (see __real_path), the base of the
#                   claims and of a relative link
# Returns: 0 on success, 1 on a tracked entry, an occupied destination, or a
#          failed command. The walk continues with the next entry.
stow_sh::__unfold_stale_walk() {
    local source_dir="$1"
    local dest_dir="$2"
    local rel_prefix="$3"
    local target_dir="$4"
    local real_dest_dir="$5"

    local had_error=false
    local entry name dest real_dest rel rc
    stow_sh::__list_dir "$source_dir"
    for entry in "${_stow_sh_entries[@]}"; do
        name="${entry##*/}"
        stow_sh::__dotfiles_translate_var "$name"
        # shellcheck disable=SC2154  # set by __dotfiles_translate_var (dotfiles.sh)
        dest="$dest_dir/$_stow_sh_dtrans"
        real_dest="$real_dest_dir/$_stow_sh_dtrans"
        rel="${rel_prefix}${rel_prefix:+/}$name"

        [[ -n "${_stow_sh_planned_sources[$entry]+set}" ]] && continue

        if [[ -n "${_stow_sh_planned_source_dirs[$entry]+set}" ]]; then
            stow_sh::__has_unplanned "$entry" || continue
            # The links below this directory use its name without annotation.
            stow_sh::__link_rel "$name"
            dest="$dest_dir/$_stow_sh_link_rel"
            if stow_sh::is_dry_run; then
                stow_sh::log debug 2 "WOULD mkdir '$dest' (unfold)"
            elif ! mkdir -p "$dest"; then
                stow_sh::log error "Cannot create directory: '$dest'"
                had_error=true
                continue
            fi
            stow_sh::__unfold_stale_walk "$entry" "$dest" "$rel" "$target_dir" "$real_dest_dir/$_stow_sh_link_rel" || had_error=true
            continue
        fi

        # A tracked symlink is package content, but the scan never emits
        # symlinks, so no plan holds it — only the fold point served it.
        # Keep it in the package and link it at the target, so the path
        # it served keeps resolving.
        if [[ -L "$entry" && -n "${_stow_sh_evict_tracked[$rel]+set}" ]]; then
            if ! stow_sh::is_dry_run && [[ -e "$dest" || -L "$dest" ]]; then
                stow_sh::log error "Refusing to link '$entry': '$dest' already exists"
                had_error=true
                continue
            fi
            stow_sh::__claim "$entry" "$dest" "$real_dest" "$target_dir"
            stow_sh::__relpath "$real_dest_dir" "$entry"
            rc=0
            # shellcheck disable=SC2154  # set by __relpath (path.sh)
            stow_sh::__run_op \
                "link tracked symlink: '$dest' -> '$entry'" \
                "link $dest -> $_stow_sh_rel" \
                "Linking tracked symlink: '$dest' -> '$entry'" \
                "+" "$dest -> $_stow_sh_rel" \
                stow_sh::__make_link "$_stow_sh_rel" "$dest" || rc=$?
            [[ $rc -eq 1 ]] && had_error=true
            continue
        fi

        if [[ -n "${_stow_sh_evict_tracked[$rel]+set}" ]]; then
            stow_sh::log error "Refusing to evict '$entry': git tracks it. The run's filters exclude repository content — drop the filter, or move the file manually."
            had_error=true
            continue
        fi

        # The run made this destination tree empty. A path that exists here
        # shows a change from another process. Refuse. Do not overwrite. A
        # dry-run still sees the entry itself through the fold point.
        if ! stow_sh::is_dry_run && [[ -e "$dest" || -L "$dest" ]]; then
            stow_sh::log error "Refusing to evict '$entry': '$dest' already exists"
            had_error=true
            continue
        fi
        # A directory that moves to another parent must be writable itself.
        if ! stow_sh::__check_writable "$source_dir" "$target_dir" \
            || { [[ -d "$entry" && ! -L "$entry" ]] && ! stow_sh::__check_writable "$entry" "$target_dir"; }; then
            had_error=true
            continue
        fi
        stow_sh::__claim "$entry" "$dest" "$real_dest" "$target_dir"
        _stow_sh_claim_moves["$real_dest"]=1
        rc=0
        stow_sh::__run_op \
            "evict: '$entry' -> '$dest'" \
            "evict $entry -> $dest" \
            "Evicting: '$entry' -> '$dest'" \
            "+" "evict $entry -> $dest" \
            stow_sh::__move "$entry" "$dest" || rc=$?
        [[ $rc -eq 1 ]] && had_error=true
        # A move that fails halfway can change the package too.
        [[ $rc -ne 2 ]] && _stow_sh_pkg_mutated=true
    done

    [[ "$had_error" == true ]] && return 1
    return 0
}

# Apply an operation to each immediate child of a package directory. This is
# the auto-unfold step: a package directory meets a real directory at the
# target, so the operation continues one level down. The operation recurses
# through this function where a child meets a real directory again.
#
# A dangling symlink in the package is skipped, because nothing can link to it.
#
# Usage: stow_sh::__each_child op source_dir link_dir [args ...]
#   op — function to call as: op source_path link_path [args ...]
# Returns: 0 if each call succeeded, 1 otherwise
stow_sh::__each_child() {
    local op="$1"
    local source_dir="$2"
    local link_dir="$3"
    shift 3

    local had_error=false
    local child
    stow_sh::__list_dir "$source_dir"
    for child in "${_stow_sh_entries[@]}"; do
        [[ -e "$child" ]] || continue
        stow_sh::__dotfiles_translate_var "${child##*/}"
        "$op" "$child" "$link_dir/$_stow_sh_dtrans" "$@" || had_error=true
    done

    [[ "$had_error" == true ]] && return 1
    return 0
}

# Check a link against the claims of this pass.
#
# Three cases are conflicts: the link path has another source, the link path
# lies below a link to another source, and a file claims a path that has links
# below it. A directory source in the last case is not a conflict, because it
# auto-unfolds. --defer and --override can resolve the first case, if the other
# source belongs to another package.
#
# Usage: stow_sh::__check_claims source_path claim_key target_dir pkg_dir link_path
#   claim_key — link_path, or its canonical path
# Sets: _stow_sh_owner_label — the other package, on return code 3
# Returns: 0 if the link fits the claims, 1 on a conflict, 2 if nothing is left
#          to do (deferred, or the claimed link leads to the same file), 3 if the
#          link replaces the link of another package
stow_sh::__check_claims() {
    local source_path="$1"
    local claim_key="$2"

    local claimed="${_stow_sh_claims[$claim_key]:-}"
    if [[ -n "$claimed" && "$claimed" != "$source_path" ]]; then
        local holder hint=""
        if [[ -z "${_stow_sh_claim_moves[$claim_key]+set}" ]]; then
            stow_sh::__canonical_path "$claimed"
            holder="$_stow_sh_canonical"
            if stow_sh::__precedence "$source_path" "$5" "$holder" "$4" "$3"; then
                if [[ "$_stow_sh_precedence" == defer ]]; then
                    stow_sh::__report_deferred "$5" "$_stow_sh_owner_label"
                    return 2
                fi
                stow_sh::__canonical_path "$source_path"
                [[ "$_stow_sh_canonical" != "$holder" ]] && return 3
                stow_sh::__log_already_stowed "'$5'"
                return 2
            fi
            stow_sh::__is_link_of_other "$source_path" "$5" "$holder" "$4" "$3" \
                && hint=" (--defer or --override decides between packages)"
        fi
        stow_sh::log error "Conflict: both '$claimed' and '$source_path' map to '$claim_key'$hint"
        return 1
    fi
    if [[ -n "${_stow_sh_claimed_under[$claim_key]+set}" && ! -d "$source_path" ]]; then
        stow_sh::log error "Conflict: '$source_path' maps to '$claim_key', which holds other links of this run"
        return 1
    fi
    if stow_sh::__has_ancestor_in "$claim_key" _stow_sh_claims "$3"; then
        claimed="${_stow_sh_claims[$_stow_sh_parent]}"
        if ! stow_sh::__is_within "$source_path" "$claimed"; then
            stow_sh::log error "Conflict: '$source_path' maps to '$claim_key', below the path '$_stow_sh_parent' of '$claimed'"
            return 1
        fi
    fi
    return 0
}

# Check if this pass gave a link path to a package other than pkg_dir: as a
# link, as a path below a link, or as a directory where the source is a file.
#
# Usage: stow_sh::__is_claimed_by_other source_path link_path pkg_dir target_dir
# Returns: 0 if another package holds the path, 1 otherwise
stow_sh::__is_claimed_by_other() {
    [[ ${#_stow_sh_claims[@]} -gt 0 || ${#_stow_sh_claimed_under[@]} -gt 0 ]] || return 1

    # The keys of the claims are real paths.
    local claim_key claimed
    stow_sh::__real_path "$2" "$4"
    claim_key="$_stow_sh_real_path"
    claimed="${_stow_sh_claims[$claim_key]:-}"
    if [[ -z "$claimed" ]] && stow_sh::__has_ancestor_in "$claim_key" _stow_sh_claims "$4"; then
        claimed="${_stow_sh_claims[$_stow_sh_parent]}"
    fi
    if [[ -n "$claimed" ]]; then
        ! stow_sh::__is_within "$claimed" "$3"
        return
    fi
    [[ -n "${_stow_sh_claimed_under[$claim_key]+set}" && ! -d "$1" ]]
}

# Collect the packages that lie outside the stow source directory: each visible
# entry of the source directory that is a symlink to a directory, and each
# package of this run. A directory that holds the target is left out. Every
# user symlink at the target would lead into it.
#
# Usage: stow_sh::__load_outer_packages target_dir
# Sets: _stow_sh_outer_packages
stow_sh::__load_outer_packages() {
    [[ "$_stow_sh_outer_loaded" == false ]] || return 0
    _stow_sh_outer_loaded=true

    # A caller of __is_in_source reads its own canonical path after the call.
    local _stow_sh_canonical
    # shellcheck disable=SC2154  # set by setup_paths (args.sh)
    local -a candidates=("${_stow_sh_run_packages[@]}")
    local entry
    stow_sh::__list_dir "$_stow_sh_source"
    # shellcheck disable=SC2154  # set by __list_dir (path.sh)
    for entry in "${_stow_sh_entries[@]}"; do
        [[ -L "$entry" && -d "$entry" && "${entry##*/}" != .* ]] && candidates+=("$entry")
    done
    [[ ${#candidates[@]} -gt 0 ]] || return 0

    for entry in "${candidates[@]}"; do
        stow_sh::__canonical_path "$entry"
        entry="$_stow_sh_canonical"
        [[ -n "$entry" ]] || continue
        stow_sh::__is_within "$entry" "$_stow_sh_source" && continue
        stow_sh::__is_within "$1" "$entry" && continue
        _stow_sh_outer_packages+=("$entry")
    done
}

# Check if a path lies in the stow source directory, or in a package of it that
# is a symlink to another place.
#
# Usage: stow_sh::__is_in_source canonical_path target_dir
# Returns: 0 if the path belongs to the source directory, 1 otherwise
stow_sh::__is_in_source() {
    [[ -n "$_stow_sh_source" ]] || return 1
    stow_sh::__is_within "$1" "$_stow_sh_source" && return 0

    stow_sh::__load_outer_packages "$2"
    local package
    for package in "${_stow_sh_outer_packages[@]}"; do
        stow_sh::__is_within "$1" "$package" && return 0
    done
    return 1
}

# Refuse a link path in the stow source directory or in a package. A link there
# would replace package content or point to itself, so neither --force nor
# --adopt resolves the conflict.
#
# Usage: stow_sh::__check_outside_source canonical_link_path pkg_dir target_dir
# Returns: 0 if the link path lies outside, 1 on a conflict
stow_sh::__check_outside_source() {
    stow_sh::__is_within "$1" "$2" || stow_sh::__is_in_source "$1" "$3" || return 0
    stow_sh::log error "Conflict: '$1' lies in the stow source directory or in a package, so no link can be created there"
    return 1
}

# Look for symlinks among the ancestor directories of a link path.
#
# A symlink into the package is a fold point from an earlier run. The plan of
# this run, not the symlink, shows whether the fold point is still correct:
#
#   * in the plan — the run keeps the fold point. Each file below it is
#     already stowed through the directory symlink.
#   * not in the plan — the fold point is stale. The run resolved individual
#     files, because the directory holds a file that the run must not stow. A
#     gitignored file is the usual cause. The fold point must come apart. If
#     it stays, it serves that file from inside the package.
#
# A symlink into another package of the stow source directory is a fold point of
# that package. A link below it would land inside that package, so the caller
# splits it. A symlink of the user into another package is a conflict, which
# --force and --adopt do not resolve.
#
# A symlink that leads into no package (a user's ~/.config → /somewhere) is
# foreign. It stays, and the link goes through it.
#
# An ancestor that exists and is not a directory is a conflict: a regular file
# or a dangling symlink cannot hold the link. A link that this pass takes apart
# can dangle too, and a dry-run still sees it. The claims hold it as a directory.
#
# The walk is bounded at target_dir: link_path is constructed as
# "$target_dir/...", and any fold point stow created lives below it.
#
# Usage: stow_sh::__check_ancestors link_path pkg_dir target_dir
# Sets: _stow_sh_ancestor_foreign — true if an ancestor is a foreign symlink.
#           Textual and canonical parents of link_path then diverge.
#       _stow_sh_ancestor_canonical — link_path with its foreign ancestors
#           resolved. Set only if there is one.
#       _stow_sh_link_void — true if what the disk shows at link_path is void:
#           a dry-run pass would delete the path or an ancestor, or an
#           ancestor is a stale fold point, of this package or of an earlier
#           one in this pass. The ancestor becomes a real directory, so the
#           two parents agree.
#       _stow_sh_shared_fold — the fold point to split. Set on return code 3.
# Returns: 0 to go on, 1 on an error, 2 if a fold point already serves
#          link_path, 3 if a fold point of another package must split first
stow_sh::__check_ancestors() {
    local link_path="$1"
    local pkg_dir="$2"
    local target_dir="$3"

    _stow_sh_ancestor_foreign=false
    _stow_sh_link_void=false

    # Start the walk above the topmost path that is gone. The disk shows
    # nothing valid below it.
    local dir="$link_path" ancestor_target
    if stow_sh::__is_vacated "$link_path" "$target_dir"; then
        _stow_sh_link_void=true
        while stow_sh::__has_ancestor_in "$dir" _stow_sh_vacated "$target_dir"; do
            dir="$_stow_sh_parent"
        done
    fi
    stow_sh::__parent_of "$dir"
    dir="$_stow_sh_parent"
    while [[ "$dir" != "$target_dir" && "$dir" != "/" ]]; do
        if [[ ! -d "$dir" && (-e "$dir" || -L "$dir") ]] && ! stow_sh::__has_claims_under "$dir" "$target_dir"; then
            stow_sh::log error "Conflict: '$dir' is not a directory, so '$link_path' cannot be created below it"
            return 1
        fi
        if [[ -L "$dir" ]]; then
            stow_sh::__canonical_path "$dir"
            ancestor_target="$_stow_sh_canonical"
            if stow_sh::__is_within "$ancestor_target" "$pkg_dir"; then
                if [[ -n "${_stow_sh_planned_links[$dir]+set}" ]]; then
                    stow_sh::__log_already_stowed "'$link_path' (via directory symlink at '$dir')"
                    return 2
                fi
                stow_sh::__unfold_stale "$dir" "$ancestor_target" "$target_dir" || return 1
                # A kept fold point still serves this file at the target.
                if [[ "$_stow_sh_fold_kept" == true ]]; then
                    stow_sh::__log_already_stowed "'$link_path' (via kept stale fold point at '$dir')"
                    return 2
                fi
                _stow_sh_link_void=true
            elif stow_sh::__is_in_source "$ancestor_target" "$target_dir"; then
                if stow_sh::__has_claims_under "$dir" "$target_dir"; then
                    # A dry-run still sees a fold point that this pass takes apart.
                    _stow_sh_link_void=true
                elif stow_sh::__find_fold_package "$ancestor_target" "$dir" "$target_dir"; then
                    _stow_sh_shared_fold="$dir"
                    return 3
                else
                    stow_sh::__log_fold_conflict "$dir" "$ancestor_target" "$link_path"
                    return 1
                fi
            else
                # A dry-run still sees a directory that this pass would delete.
                # The symlink to it dangles in the real pass.
                if [[ -z "${_stow_sh_claimed_under[$ancestor_target]+set}" ]] \
                    && stow_sh::__is_vacated "$ancestor_target" "$target_dir"; then
                    stow_sh::log error "Conflict: '$dir' leads to '$ancestor_target', which this run removes, so '$link_path' cannot be created below it"
                    return 1
                fi
                # The nearest symlink gives the full canonical path.
                [[ "$_stow_sh_ancestor_foreign" == true ]] \
                    || _stow_sh_ancestor_canonical="$ancestor_target${link_path#"$dir"}"
                _stow_sh_ancestor_foreign=true
            fi
        fi
        stow_sh::__parent_of "$dir"
        dir="$_stow_sh_parent"
    done
    return 0
}

# Handle a symlink that occupies the link path: accept it if it already
# points to the source, or remove it under --force. A fold point of another
# package is not removed if the source is a directory too: both packages can
# link into a real directory there. For another link of a package, the regexes of
# --defer and --override decide before --force.
#
# Usage: stow_sh::__clear_symlink source_path link_path rel_source pkg_dir \
#        target_dir
#   rel_source — the link content that stow creates for source_path
# Sets: _stow_sh_shared_fold — link_path, on return code 3
# Returns: 0 if the link path is free, 1 on a conflict or a failed command, 2 if nothing is left
#          to do (already stowed, deferred, or announced by a dry-run of --force), 3 if a fold point
#          of another package must split first
stow_sh::__clear_symlink() {
    local source_path="$1"
    local link_path="$2"
    local rel_source="$3"
    local pkg_dir="$4"
    local target_dir="$5"

    # Fast path: the link content matches exactly what stow creates (the
    # common case on a repeated stow) — no canonicalization forks needed.
    stow_sh::__readlink_cached "$link_path"
    local existing_raw="$_stow_sh_readlink"
    if [[ "$existing_raw" == "$rel_source" ]]; then
        stow_sh::__log_already_stowed "'$link_path'"
        return 2
    fi

    # Slow path: canonical comparison catches equivalent links written
    # differently (e.g. absolute, or via a different relative route).
    local existing
    stow_sh::__canonical_path "$link_path"
    existing="$_stow_sh_canonical"
    stow_sh::__canonical_path "$source_path"
    if [[ "$existing" == "$_stow_sh_canonical" ]]; then
        stow_sh::__log_already_stowed "'$link_path'"
        return 2
    fi

    if [[ -d "$source_path" && -d "$link_path" ]] \
        && ! stow_sh::__is_within "$existing" "$pkg_dir" \
        && stow_sh::__find_fold_package "$existing" "$link_path" "$target_dir"; then
        _stow_sh_shared_fold="$link_path"
        return 3
    fi

    if stow_sh::__precedence "$source_path" "$link_path" "$existing" "$pkg_dir" "$target_dir"; then
        if [[ "$_stow_sh_precedence" == defer ]]; then
            stow_sh::__release_claim "$link_path" "$target_dir"
            stow_sh::__report_deferred "$link_path" "$_stow_sh_owner_label"
            return 2
        fi
        # The package removes the link at this place itself on an unstow, so the
        # guards of __check_force do not apply. A dry-run goes on, and announces
        # the link too.
        local rc=0
        stow_sh::__override_link "$link_path" "$_stow_sh_owner_label" "$target_dir" || rc=$?
        [[ $rc -ne 1 ]]
        return
    fi

    if ! stow_sh::is_force; then
        if stow_sh::__is_link_of_other "$source_path" "$link_path" "$existing" "$pkg_dir" "$target_dir"; then
            stow_sh::log error "Conflict: '$link_path' is a link of package $_stow_sh_owner_label (-> '$existing_raw'); --defer keeps it, --override or --force replaces it"
        else
            stow_sh::log error "Conflict: '$link_path' is a symlink to '$existing_raw' (use --force to replace it)"
        fi
        return 1
    fi

    stow_sh::__check_force "$link_path" "$target_dir" || return 1
    stow_sh::__replace_link force "$link_path" "" " (was -> $existing_raw)" "$target_dir"
}

# Delete a symlink that occupies the link path of a target, and report it. The
# caller decides that the symlink may go.
#
# Usage: stow_sh::__replace_link verb link_path dry_detail detail target_dir
#   verb — first word of the report line
#   dry_detail, detail — text after the link path in the report line of a
#                        dry-run and of a real run
# Returns: 0 if the link path is free, 1 if the deletion failed or would fail,
#          2 on a dry-run
stow_sh::__replace_link() {
    local verb="$1" link_path="$2" dry_detail="$3" detail="$4" target_dir="$5"

    stow_sh::__parent_of "$link_path"
    stow_sh::__check_writable "$_stow_sh_parent" "$target_dir" || return 1
    # A link that exists only as a claim of a dry-run has no cached content.
    local content=""
    if [[ -n "${_stow_sh_readlink_cache[$link_path]+set}" ]]; then
        content=" -> '${_stow_sh_readlink_cache[$link_path]}'"
    fi
    stow_sh::__run_op \
        "remove conflicting symlink: '$link_path'$content" \
        "$verb $link_path$dry_detail" \
        "Removing conflicting symlink: '$link_path'" \
        "+" "$verb $link_path$detail" \
        stow_sh::__delete_link "$link_path"
}

# Delete the link of another package under --override, and report it.
#
# A fold point can serve files that an application wrote through it. They stay in
# the package, so a warning names the place. A link that this pass made serves no
# such file.
#
# Usage: stow_sh::__override_link link_path label target_dir
# Returns: as __replace_link
stow_sh::__override_link() {
    local detail=" (link of package $2)" served="" rc=0
    if [[ -d "$1" && -z "${_stow_sh_made_links[$1]+set}" ]]; then
        stow_sh::__canonical_path "$1"
        # shellcheck disable=SC2154  # set by __canonical_path (path.sh)
        served="$_stow_sh_canonical"
    fi
    stow_sh::__replace_link override "$1" "$detail" "$detail" "$3" || rc=$?
    if [[ -n "$served" && $rc -ne 1 ]] && ! stow_sh::is_preflight; then
        stow_sh::log warn "'$1' served a directory of package $2. Its files stay in the package at '$served'."
    fi
    return "$rc"
}

# Decide whether --force may delete a path. Refuses, with an error, in two
# cases:
#
#   1. The path resolves outside the target directory. link_path is built from
#      target_dir by construction, so this only trips on a symlinked ancestor,
#      a bug, or a crafted package — exactly when a deletion is least wanted.
#   2. The path is a real directory. Auto-unfold handles a directory source
#      over a real directory, so here a file would replace a populated
#      directory. That is a genuine conflict, not something --force should
#      silently wipe.
#
# The caller must run this check before it announces the operation. A conflict
# that --force cannot resolve then fails the pre-flight, and the whole run
# aborts with zero changes.
#
# Both directories are canonicalized here, so a symlinked ancestor of link_path
# cannot lead the deletion outside the target.
#
# Usage: stow_sh::__check_force link_path target_dir
# Returns: 0 if the deletion is safe, 1 otherwise
stow_sh::__check_force() {
    local link_path="$1"
    local target_dir="$2"

    local canonical_target
    stow_sh::__canonical_path "$target_dir"
    canonical_target="$_stow_sh_canonical"
    stow_sh::__parent_of "$link_path"
    stow_sh::__canonical_path "$_stow_sh_parent"
    if ! stow_sh::__is_within "$_stow_sh_canonical" "$canonical_target"; then
        stow_sh::log error "Refusing to force-remove '$link_path': resolves outside target '$target_dir'"
        return 1
    fi
    if [[ -d "$link_path" && ! -L "$link_path" ]]; then
        stow_sh::log error "Refusing to force-remove real directory: '$link_path' (remove it manually if intended)"
        return 1
    fi
    return 0
}

# Handle a real file or directory that occupies the link path: move it into
# the package under --adopt, or delete it under --force.
#
# Usage: stow_sh::__clear_real_path source_path link_path target_dir
# Returns: 0 if the link path is free, 1 on a conflict or a failed command, 2 if a dry-run
#          announced the operation and nothing is left to do
stow_sh::__clear_real_path() {
    local source_path="$1"
    local link_path="$2"
    local target_dir="$3"

    if stow_sh::is_adopt; then
        # A move over the other type fails or nests one path in the other.
        # Two directories never get here, because they auto-unfold.
        if [[ -d "$source_path" || -d "$link_path" ]]; then
            stow_sh::log error "Conflict: cannot adopt '$link_path': only one of it and '$source_path' is a directory"
            return 1
        fi
        stow_sh::__parent_of "$link_path"
        stow_sh::__check_writable "$_stow_sh_parent" "$target_dir" || return 1
        stow_sh::__parent_of "$source_path"
        stow_sh::__check_writable "$_stow_sh_parent" "$target_dir" || return 1
        local rc=0
        stow_sh::__run_op \
            "adopt: '$link_path' -> '$source_path'" \
            "adopt $link_path" \
            "Adopting: '$link_path' -> '$source_path'" \
            "+" "adopt $link_path -> $source_path" \
            stow_sh::__move "$link_path" "$source_path" || rc=$?
        # A move that fails halfway can change the package too.
        [[ $rc -ne 2 ]] && _stow_sh_pkg_mutated=true
        return "$rc"
    elif stow_sh::is_force; then
        stow_sh::__check_force "$link_path" "$target_dir" || return 1
        stow_sh::__parent_of "$link_path"
        stow_sh::__check_writable "$_stow_sh_parent" "$target_dir" || return 1
        stow_sh::__run_op \
            "remove conflicting path: '$link_path'" \
            "force $link_path" \
            "Removing conflicting path: '$link_path'" \
            "+" "force $link_path" \
            rm -f "$link_path"
    else
        stow_sh::log error "Conflict: '$link_path' already exists (use --adopt or --force)"
        return 1
    fi
}

# Create a single symlink, handling conflicts.
#
# The link path can be free (create), hold the correct symlink (skip), hold
# another symlink (--force removes it), hold a real file (--adopt moves it
# into the package, --force removes it), or hold a real directory where the
# source is a directory too (auto-unfold: link each child). Where the path has the
# link of another package, on disk or as a claim of this pass, --defer skips the
# path and --override replaces the link.
#
# The symlink content is always relative, from the canonical parent of the link.
#
# Usage: stow_sh::__create_link source_path link_path pkg_dir target_dir
# Returns: 0 on success, 1 on unresolvable conflict or a failed command
stow_sh::__create_link() {
    local source_path="$1"
    local link_path="$2"
    local pkg_dir="$3"
    local target_dir="$4"

    if [[ ! -e "$source_path" ]]; then
        stow_sh::log error "Source does not exist: '$source_path'"
        return 1
    fi

    # A directory without a regular file is no target of its package. The
    # auto-unfold links it where the path is free, and it yields to a claim, and
    # to a fold point of another package below.
    if [[ -d "$source_path" && "${_stow_sh_claims[$link_path]:-$source_path}" != "$source_path" ]] \
        && ! stow_sh::__dir_has_files "$source_path"; then
        stow_sh::log debug 1 "Skipping '$source_path' — no files, and '$link_path' has another source"
        return 0
    fi

    # A claim of another package gives way under --override.
    local take=false taken_label="" rc=0
    stow_sh::__check_claims "$source_path" "$link_path" "$target_dir" "$pkg_dir" "$link_path" || rc=$?
    case $rc in
        0) ;;
        2) return 0 ;;
        3)
            take=true
            taken_label="$_stow_sh_owner_label"
            ;;
        *) return 1 ;;
    esac

    # The steps below return 0 to go on, 1 on a conflict, 2 when nothing is
    # left to do for this link, and 3 when a fold point of another package must
    # split first. The link then starts again from the top.
    rc=0
    stow_sh::__check_ancestors "$link_path" "$pkg_dir" "$target_dir" || rc=$?
    case $rc in
        0) ;;
        2) return 0 ;;
        3)
            stow_sh::__split_and_link "$@"
            return
            ;;
        *) return 1 ;;
    esac

    # Two link paths can name one place through a foreign symlink, so the
    # claim uses the canonical path there.
    local claim_path="$link_path"
    if [[ "$_stow_sh_ancestor_foreign" == true ]]; then
        claim_path="$_stow_sh_ancestor_canonical"
        stow_sh::__check_claims "$source_path" "$claim_path" "$target_dir" "$pkg_dir" "$link_path" || rc=$?
        case $rc in
            0) ;;
            2) return 0 ;;
            3)
                take=true
                taken_label="$_stow_sh_owner_label"
                ;;
            *) return 1 ;;
        esac
        rc=0
    fi
    if [[ "$take" == true ]]; then
        # In a dry-run, the disk does not show the link that this pass made for
        # the other package. In a real pass, that link can have another name
        # through a symlink of the user, so the cached content is not valid.
        stow_sh::is_dry_run && _stow_sh_link_void=true
        unset '_stow_sh_readlink_cache[$link_path]'
    fi
    stow_sh::__check_outside_source "$claim_path" "$pkg_dir" "$target_dir" || return 1

    # A directory that meets a real directory gets a link for each child. A
    # child directory that does not exist at the target becomes a directory
    # symlink (fold). One that does exist unfolds in turn. A dry-run does not
    # see a directory that this pass creates, but the claims hold it.
    if [[ -d "$source_path" ]] && { [[ -n "${_stow_sh_claimed_under[$claim_path]+set}" ]] \
        || [[ "$_stow_sh_link_void" == false && -d "$link_path" && ! -L "$link_path" ]]; }; then
        stow_sh::log debug 1 "Auto-unfolding: '$link_path' is a real directory, linking children"
        stow_sh::__each_child stow_sh::__create_link "$source_path" "$link_path" "$pkg_dir" "$target_dir"
        return
    fi

    # In a dry-run, only the claim shows a link that this pass made before.
    if stow_sh::is_dry_run && [[ "${_stow_sh_claims[$claim_path]:-}" == "$source_path" ]]; then
        stow_sh::__log_already_stowed "'$link_path'"
        return 0
    fi

    stow_sh::__claim "$source_path" "$link_path" "$claim_path" "$target_dir"

    stow_sh::__parent_of "$link_path"
    local link_dir="$_stow_sh_parent"

    local rel_source
    stow_sh::__parent_of "$claim_path"
    stow_sh::__relpath "$_stow_sh_parent" "$source_path"
    rel_source="$_stow_sh_rel"

    # A real pass finds the link on disk, and __clear_symlink replaces it.
    if [[ "$take" == true ]] && stow_sh::is_dry_run; then
        stow_sh::__override_link "$link_path" "$taken_label" "$target_dir" || rc=$?
        [[ $rc -eq 1 ]] && return 1
        rc=0
    fi

    if [[ "$_stow_sh_link_void" == true ]]; then
        # What a check finds through an unfolded fold point is the content of
        # the package, not a conflict. A real unfold empties that view. A
        # dry-run pass keeps the symlink and still reads through it. The same
        # holds for a link that the pass would delete. A false conflict there
        # stops the pre-flight of a clean run.
        stow_sh::log debug 2 "Ignoring state at '$link_path' — gone at this point of the run"
    elif [[ -L "$link_path" ]]; then
        stow_sh::__clear_symlink "$source_path" "$link_path" "$rel_source" "$pkg_dir" "$target_dir" || rc=$?
    elif [[ -e "$link_path" ]]; then
        stow_sh::__clear_real_path "$source_path" "$link_path" "$target_dir" || rc=$?
    fi
    case $rc in
        0) ;;
        2) return 0 ;;
        3)
            # The links of the other package go below this path.
            stow_sh::__release_claim "$link_path" "$target_dir"
            if ! stow_sh::__dir_has_files "$source_path"; then
                stow_sh::log debug 1 "Skipping '$source_path' — no files, and '$link_path' has another source"
                return 0
            fi
            stow_sh::__split_and_link "$@"
            return
            ;;
        *) return 1 ;;
    esac

    stow_sh::__check_writable "$link_dir" "$target_dir" || return 1
    if [[ ! -d "$link_dir" ]]; then
        if stow_sh::is_dry_run; then
            stow_sh::log debug 1 "WOULD mkdir -p '$link_dir'"
        else
            stow_sh::log debug 2 "Creating directory: '$link_dir'"
            if ! mkdir -p "$link_dir"; then
                stow_sh::log error "Cannot create directory: '$link_dir'"
                return 1
            fi
        fi
    fi

    stow_sh::__run_op \
        "link: '$link_path' -> '$rel_source'" \
        "link $link_path -> $rel_source" \
        "Linking: '$link_path' -> '$rel_source'" \
        "+" "$link_path -> $rel_source" \
        stow_sh::__make_link "$rel_source" "$link_path" || rc=$?
    [[ $rc -eq 1 ]] && return 1
    [[ $rc -eq 0 ]] && unset '_stow_sh_readlink_cache[$link_path]'
    return 0
}

# Check if a link belongs to the package under its own path: it points to a
# path in the package that maps to this link path. That holds for each variant
# of a file (.rc##os.linux, .rc##os.darwin), whichever one the link points to.
#
# Usage: stow_sh::__is_own_link link_target link_path pkg_dir target_dir
#   link_target — canonical path that the link points to
# Returns: 0 if the link belongs to the package, 1 otherwise
stow_sh::__is_own_link() {
    local pkg_dir="$3"
    [[ "$1" != "$pkg_dir" ]] && stow_sh::__is_within "$1" "$pkg_dir" || return 1
    stow_sh::__link_rel "${1#"$pkg_dir"/}"
    [[ "$2" == "${4%/}/$_stow_sh_link_rel" ]]
}

# Report a link path where the package holds no link. An unstow leaves it as it
# is, without an error: a file or a directory of the user, or a link of the user
# or of another package. Variants of a file share a link path, so the set
# _stow_sh_skipped_links keeps the report to one line.
#
# Usage: stow_sh::__skip_unowned link_path pkg_dir
stow_sh::__skip_unowned() {
    [[ -z "${_stow_sh_skipped_links[$1]+set}" ]] || return 0
    _stow_sh_skipped_links["$1"]=1
    local package="${_stow_sh_package_name:-${2##*/}}"
    stow_sh::log debug 1 "Skipping '$1' — not a link of '$package'"
    stow_sh::report "~" "skip $1 (not a link of $package)"
}

# Remove the fold point that covers a link path, if an ancestor directory is
# one. The ancestor symlink covers each file below it, so the first file
# removes it, and the later files find it in _stow_sh_handled_ancestors.
#
# Usage: stow_sh::__remove_covering_fold source_path link_path pkg_dir target_dir
# Returns: 0 on success, or if no ancestor covers link_path, 1 if the removal
#          fails
stow_sh::__remove_covering_fold() {
    local source_path="$1"
    local link_path="$2"
    local pkg_dir="$3"
    local target_dir="$4"

    local dir ancestor_target
    stow_sh::__parent_of "$link_path"
    dir="$_stow_sh_parent"
    while [[ "$dir" != "$target_dir" && "$dir" != "/" ]]; do
        if [[ -n "${_stow_sh_handled_ancestors[$dir]+set}" ]]; then
            stow_sh::log debug 1 "Already handled ancestor fold point: '$dir' (covers '$link_path')"
            return 0
        fi
        if [[ -L "$dir" ]]; then
            # The sweep of a restow took it apart. Only a dry-run still sees it.
            case "${_stow_sh_unfolded_folds[$dir]:-}" in
                unfolded | dropped) return 0 ;;
            esac
            stow_sh::__canonical_path "$dir"
            ancestor_target="$_stow_sh_canonical"
            # The ancestor covers this file if it is a fold point of the
            # package: it leads to the directory of the package that maps to
            # its own link path, in any variant. A link of the user to another
            # path of the package is not a fold point and stays.
            if stow_sh::__is_own_link "$ancestor_target" "$dir" "$pkg_dir" "$target_dir"; then
                _stow_sh_handled_ancestors["$dir"]=1
                # The sweep of a restow keeps this fold point.
                [[ -n "${_stow_sh_unfolded_folds[$dir]+set}" ]] && return 0
                stow_sh::log debug 1 "Removing ancestor fold point: '$dir' (covers '$link_path')"
                stow_sh::__remove_link "$ancestor_target" "$dir" "$pkg_dir" "$target_dir"
                return
            fi
        fi
        stow_sh::__parent_of "$dir"
        dir="$_stow_sh_parent"
    done
    stow_sh::__skip_unowned "$link_path" "$pkg_dir"
}

# Remove a single symlink if it points to the expected source, or to another
# variant of it in the package.
#
# After removal, cleans up empty parent directories up to (but not
# including) target_dir. A real directory where the source is a directory too
# is an auto-unfolded fold point: each child is removed on its own. A link path
# that holds no link of the package stays, without an error (__skip_unowned).
#
# Usage: stow_sh::__remove_link expected_source link_path pkg_dir target_dir
# Returns: 0 on success, 1 if a command failed
stow_sh::__remove_link() {
    local expected_source="$1"
    local link_path="$2"
    local pkg_dir="$3"
    local target_dir="$4"

    # A link that this run made for another package is not a link to unstow.
    if stow_sh::__is_claimed_by_other "$expected_source" "$link_path" "$pkg_dir" "$target_dir"; then
        stow_sh::log debug 1 "Already unstowed: '$link_path' belongs to another package in this run"
        return 0
    fi

    # In a dry-run, the disk does not show a link that this pass made before,
    # so the claim stands for the link.
    if stow_sh::is_dry_run && stow_sh::__find_own_claim "$link_path" "$pkg_dir" "$target_dir"; then
        stow_sh::__unlink "$_stow_sh_claim_link" "$target_dir"
        return
    fi

    if stow_sh::__is_vacated "$link_path" "$target_dir"; then
        stow_sh::log debug 1 "Already unstowed (does not exist): '$link_path'"
        return 0
    fi

    if [[ ! -L "$link_path" ]]; then
        if [[ ! -e "$link_path" ]]; then
            stow_sh::log debug 1 "Already unstowed (does not exist): '$link_path'"
            return 0
        fi
        if [[ -d "$expected_source" && -d "$link_path" ]]; then
            stow_sh::log debug 1 "Auto-unfolding unstow: '$link_path' is a real directory, removing children"
            stow_sh::__each_child stow_sh::__remove_link "$expected_source" "$link_path" "$pkg_dir" "$target_dir"
            return
        fi
        stow_sh::__remove_covering_fold "$expected_source" "$link_path" "$pkg_dir" "$target_dir"
        return
    fi

    # Verify symlink points to the expected source. Fast path: the link
    # content matches exactly what stow creates (relative link from the
    # link's parent) — no canonicalization forks needed.
    stow_sh::__readlink_cached "$link_path"
    stow_sh::__parent_of "$link_path"
    stow_sh::__relpath "$_stow_sh_parent" "$expected_source"
    if [[ "$_stow_sh_readlink" != "$_stow_sh_rel" ]]; then
        # Slow path: canonical comparison catches equivalent links written
        # differently (e.g. absolute, or through symlinked parents).
        local actual_target
        stow_sh::__canonical_path "$link_path"
        actual_target="$_stow_sh_canonical"
        stow_sh::__canonical_path "$expected_source"
        if [[ "$actual_target" != "$_stow_sh_canonical" ]] \
            && ! stow_sh::__is_own_link "$actual_target" "$link_path" "$pkg_dir" "$target_dir"; then
            stow_sh::__skip_unowned "$link_path" "$pkg_dir"
            return
        fi
    fi

    stow_sh::__unlink "$link_path" "$target_dir"
}

# Delete a link of the package, give up its claim, and remove the parent
# directories that are empty then.
#
# Usage: stow_sh::__unlink link_path target_dir
# Returns: 0 on success, 1 if a command failed or would fail
stow_sh::__unlink() {
    local link_path="$1"
    local target_dir="$2"

    local rc=0
    stow_sh::__run_op \
        "unlink: '$link_path'" \
        "unlink $link_path" \
        "Unlinking: '$link_path'" \
        "-" "$link_path" \
        stow_sh::__delete_link "$link_path" || rc=$?
    [[ $rc -eq 1 ]] && return 1
    stow_sh::__release_claim "$link_path" "$target_dir"
    if [[ $rc -eq 2 ]]; then
        stow_sh::__vacate "$link_path" "$target_dir"
        return
    fi

    # Clean up empty parent directories. link_path is "$target_dir/...", so
    # the textual walk always meets target_dir. A symlink among the parents
    # belongs to the user and stays, with everything above it.
    stow_sh::__parent_of "$link_path"
    local dir="$_stow_sh_parent"
    while [[ "$dir" != "$target_dir" && "$dir" != "/" && ! -L "$dir" ]] && stow_sh::__is_dir_empty "$dir"; do
        stow_sh::log debug 2 "Removing empty directory: '$dir'"
        if ! rmdir "$dir"; then
            stow_sh::log error "Cannot remove empty directory: '$dir'"
            return 1
        fi
        stow_sh::__parent_of "$dir"
        dir="$_stow_sh_parent"
    done
    return 0
}
