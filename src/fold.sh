# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# fold.sh — directory folding logic
#
# Determines which directories can be symlinked as a whole instead of
# creating individual file symlinks. Returns the resolved target list:
# fold points for foldable directories, individual files for everything else.
#
# A directory can be folded when:
#   1. Every entry on disk under it is accounted for in the candidate list
#   2. No descendant below it has a ## annotation in its own name
#   3. The directory is not a fold barrier (e.g. an XDG directory)
#
# Completeness is verified by reading the actual filesystem (bash glob)
# at each potential fold point, comparing disk contents against the
# candidate list. The check needs one list only: the disk shows what the
# filter dropped.
#
# Annotation-aware folding: an annotated directory (e.g. dir##cond/) CAN
# be a fold point if all children inside it are clean (no ## in their own
# names). The condition is evaluated at stow time; the symlink target uses
# the annotated name while the link name is sanitized. Only ancestors
# ABOVE the annotated directory are tainted (they would expose the raw
# ## name if folded).
#
# Fold barriers prevent a directory from being symlinked as a whole.
# Children inside a barrier can still be folded normally. Ancestors of
# a barrier are also protected — if .local/share is a barrier, .local
# cannot be folded either (it must remain a real directory).
#
# Depends on: log.sh, path.sh (parent, ancestor walks, directory listing),
#             args.sh (for stow_sh::is_dotfiles)

# Check if a directory contains any regular files (recursively).
#
# Walks entries via bash glob and recurses into subdirectories. Returns
# as soon as any regular file is found. Symlinks are not counted (they
# are not scanned by find -type f).
#
# Used by __dir_complete to skip directories that are invisible to the
# scan pipeline (e.g. systemd *.target.wants dirs that contain only
# symlinks to system-installed services).
#
# Usage: stow_sh::__dir_has_files /absolute/path/to/dir
# Returns: 0 if at least one regular file exists, 1 otherwise
stow_sh::__dir_has_files() {
    local dir="$1"
    local entry
    stow_sh::__list_dir "$dir"
    # shellcheck disable=SC2154  # set by __list_dir (path.sh)
    for entry in "${_stow_sh_entries[@]}"; do
        [[ -L "$entry" ]] && continue
        # Found a regular file — return immediately
        [[ -f "$entry" ]] && return 0
        # Recurse into subdirectories
        if [[ -d "$entry" ]]; then
            stow_sh::__dir_has_files "$entry" && return 0
        fi
    done
    return 1
}

# Check if a directory on disk is fully covered by the candidate set.
#
# Lists all entries (files and dirs) inside pkg_root/dir via bash glob
# and checks that every entry is either: (a) a file present in the
# candidate set, (b) a subdirectory whose complete subtree is covered
# (represented as a fold point in covered_dirs), or (c) a subdirectory
# that contains no regular files (only symlinks or empty).
#
# Case (c) handles directories like systemd's *.target.wants that
# contain only symlinks created by the system. These directories are
# invisible to scan_package (find -type f) and should not block folding.
#
# Uses bash glob (single readdir syscall, no fork) for each directory.
#
# Usage: stow_sh::__dir_complete dir pkg_root candidate_children_name covered_dirs_name
#   dir — relative path of the directory to check
#   pkg_root — absolute path to the package root
#   candidate_children_name — name of assoc array mapping dir → child count in candidates
#   covered_dirs_name — name of assoc array of dirs known to be fully covered
# Returns: 0 if complete, 1 if any entry on disk is missing from candidates
stow_sh::__dir_complete() {
    local dir="$1"
    local pkg_root="$2"
    local -n _cand_children="$3"
    local -n _covered="$4"

    # Compare two counts. disk_count is what the directory holds. cand_count
    # is what the candidates account for: the direct child files, plus each
    # subdirectory that is covered as a whole.
    #
    # Two kinds of entries stay out of both counts, because scan_package
    # (find -type f) never emits them: symlinks, and subdirectories without a
    # regular file at any depth (systemd's *.target.wants, for example).
    local -i disk_count=0
    local -i cand_count="${_cand_children[$dir]:-0}"
    local entry child_rel
    stow_sh::__list_dir "$pkg_root/$dir"
    for entry in "${_stow_sh_entries[@]}"; do
        [[ -L "$entry" ]] && continue
        if [[ -d "$entry" ]]; then
            child_rel="$dir/${entry##*/}"
            if [[ -n "${_covered[$child_rel]+set}" ]]; then
                cand_count+=1
            elif ! stow_sh::__dir_has_files "$entry"; then
                stow_sh::log debug 3 "Dir '$child_rel' has no regular files — skipping in completeness check"
                continue
            fi
        fi
        disk_count+=1
    done

    if [[ $disk_count -eq $cand_count ]]; then
        return 0
    else
        stow_sh::log debug 3 "Dir '$dir' incomplete: $disk_count on disk, $cand_count accounted for"
        return 1
    fi
}

# Resolve a list of candidates into fold points and individual files.
#
# Takes a single candidate list (post-filter). A directory is a fold
# point if ALL its entries on disk are accounted for in the candidate
# list, none of its descendants have ## annotations, and it is not
# a barrier (or ancestor of a barrier).
#
# Completeness is verified by reading the filesystem at each potential
# fold point (bash glob), comparing disk contents against candidates.
#
# Usage: stow_sh::fold_targets [--barrier=PATH ...] pkg_root -- candidate1 candidate2 ...
# Output: one resolved target per line (fold points + individual files), sorted
stow_sh::fold_targets() {
    # Parse --barrier flags
    local -A barrier_dirs
    local has_barriers=false
    while [[ $# -gt 0 && "$1" == --barrier=* ]]; do
        local barrier="${1#--barrier=}"
        has_barriers=true
        stow_sh::log debug 2 "Fold barrier: '$barrier'"
        # Mark the barrier and all its ancestors as protected
        barrier_dirs["$barrier"]=1
        stow_sh::__mark_ancestors "$barrier" barrier_dirs
        shift
    done

    local pkg_root="$1"
    shift

    # Parse candidate list after "--"
    if [[ "$1" != "--" ]]; then
        stow_sh::log error "fold_targets: expected '--' separator after pkg_root, got '$1'"
        return 1
    fi
    shift

    local -a candidates=("$@")

    stow_sh::log debug 3 "Resolving fold targets: ${#candidates[@]} candidates"
    if [[ "$has_barriers" == true ]]; then
        stow_sh::log debug 3 "Active fold barriers: ${!barrier_dirs[*]}"
    fi

    # Build direct-children-per-dir count: for each candidate file,
    # count it as a direct child of its immediate parent directory.
    local -A dir_child_count
    local candidate dir
    for candidate in "${candidates[@]}"; do
        stow_sh::__parent_of "$candidate"
        # shellcheck disable=SC2154  # set by __parent_of (path.sh)
        dir="$_stow_sh_parent"
        if [[ "$dir" != "." ]]; then
            dir_child_count["$dir"]=$(( ${dir_child_count[$dir]:-0} + 1 ))
        fi
    done

    # --- Taint pass: mark dirs whose contents must not be exposed raw ---
    #
    # Folding a directory makes one symlink to it, so its contents are served
    # with their literal package names. A segment is "fold-opaque" if those
    # raw names would be wrong in the target:
    #   * a ## annotation (sanitized + condition-gated at stow time), or
    #   * (under --dotfiles) a dot- prefix (translated to "." at stow time).
    # Such a segment CAN itself be a fold point (the link name is fixed up),
    # but ancestors ABOVE the deepest opaque segment must not fold — folding
    # them would expose the raw ## / dot- name.
    #
    # Algorithm: for each candidate, find the deepest fold-opaque segment and
    # taint from its parent upward.
    local _dotfiles_fold=false
    stow_sh::is_dotfiles && _dotfiles_fold=true

    local -A tainted_dirs
    for candidate in "${candidates[@]}"; do
        if [[ "$candidate" == *"##"* ]] || { [[ "$_dotfiles_fold" == true ]] && [[ "$candidate" == *dot-* ]]; }; then
            # Find the deepest fold-opaque segment (right-to-left).
            local -a segs
            IFS='/' read -r -a segs <<< "$candidate"
            local deepest_idx=-1
            local i
            for (( i = ${#segs[@]} - 1; i >= 0; i-- )); do
                if [[ "${segs[i]}" == *"##"* ]] || { [[ "$_dotfiles_fold" == true ]] && [[ "${segs[i]}" == dot-* ]]; }; then
                    deepest_idx=$i
                    break
                fi
            done

            if [[ $deepest_idx -ge 0 ]]; then
                # Reconstruct path up to the deepest annotated segment
                local annotated_path=""
                for (( i = 0; i <= deepest_idx; i++ )); do
                    if [[ -n "$annotated_path" ]]; then
                        annotated_path+="/${segs[i]}"
                    else
                        annotated_path="${segs[i]}"
                    fi
                done

                stow_sh::log debug 3 "Fold-opaque segment in '$candidate' (deepest: '${segs[deepest_idx]}') — tainting above '$annotated_path'"

                # Taint from the PARENT of the opaque segment upward.
                # The opaque segment itself is a valid fold candidate.
                stow_sh::__mark_ancestors "$annotated_path" tainted_dirs
            fi
        fi
    done

    # --- Build ancestor map: for each candidate, record all ancestor dirs ---
    local -A ancestor_dirs
    for candidate in "${candidates[@]}"; do
        stow_sh::__mark_ancestors "$candidate" ancestor_dirs
    done

    # --- Determine foldable directories (bottom-up with filesystem check) ---
    #
    # Sort ancestor dirs by depth (deepest first) so children are resolved
    # before parents. A directory is foldable if:
    #   - It has candidate descendants (is in ancestor_dirs)
    #   - It is not tainted by annotations
    #   - It is not a barrier
    #   - All entries on disk under it are accounted for (completeness check)
    local -a sorted_dirs
    local d
    # Sort by number of slashes (depth), deepest first
    while IFS= read -r d; do
        sorted_dirs+=("$d")
    done < <(for d in "${!ancestor_dirs[@]}"; do
        local slashes="${d//[^\/]/}"
        printf '%d\t%s\n' "${#slashes}" "$d"
    done | sort -t$'\t' -k1,1rn | cut -f2)

    local -A foldable_dirs
    local -A covered_dirs  # dirs whose entire subtree is accounted for
    for dir in "${sorted_dirs[@]}"; do
        if [[ -n "${tainted_dirs[$dir]+set}" ]]; then
            stow_sh::log debug 3 "Dir '$dir' is tainted — not foldable"
            continue
        fi
        if [[ -n "${barrier_dirs[$dir]+set}" ]]; then
            stow_sh::log debug 3 "Dir '$dir' is a barrier — not foldable"
            continue
        fi
        # Filesystem completeness check
        if stow_sh::__dir_complete "$dir" "$pkg_root" dir_child_count covered_dirs; then
            stow_sh::log debug 3 "Dir '$dir' is foldable (filesystem complete)"
            foldable_dirs["$dir"]=1
            # covered_dirs feeds the next iteration's __dir_complete via
            # nameref, which shellcheck's per-scope analysis can't see.
            # shellcheck disable=SC2034
            covered_dirs["$dir"]=1
        fi
    done

    # --- Find maximal (shallowest) fold points ---
    # A foldable dir is a maximal fold point if none of its ancestors are foldable.
    # This gives us the shallowest fold points that absorb the most files.
    local -A fold_points
    for dir in "${!foldable_dirs[@]}"; do
        if ! stow_sh::__has_ancestor_in "$dir" foldable_dirs; then
            stow_sh::log debug 3 "Maximal fold point: $dir"
            fold_points["$dir"]=1
        fi
    done

    # --- Collect results: fold points + uncovered individual files ---
    local -a results=()

    # Add fold points
    for dir in "${!fold_points[@]}"; do
        results+=("$dir")
    done

    # For each candidate, check if it's covered by a fold point
    for candidate in "${candidates[@]}"; do
        if ! stow_sh::__has_ancestor_in "$candidate" fold_points; then
            stow_sh::log debug 3 "Individual file (not covered by fold): $candidate"
            results+=("$candidate")
        fi
    done

    # Output sorted results. printf writes one empty line for an empty array,
    # and a caller reads that line as a target with an empty name.
    if [[ ${#results[@]} -eq 0 ]]; then
        return 0
    fi
    printf "%s\n" "${results[@]}" | sort
}
