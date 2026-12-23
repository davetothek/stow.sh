# AGENTS.md — stow.sh

<!--toc:start-->
- [AGENTS.md — stow.sh](#agentsmd-stowsh)
  - [Project Overview](#project-overview)
    - [Key features beyond GNU Stow](#key-features-beyond-gnu-stow)
  - [Directory Structure](#directory-structure)
  - [Architecture](#architecture)
    - [Execution Flow](#execution-flow)
    - [Command Line](#command-line)
    - [Atomic conflict pre-flight](#atomic-conflict-pre-flight)
    - [XDG-Aware Folding](#xdg-aware-folding)
    - [Condition + Fold Interaction](#condition-fold-interaction)
    - [Fold Resolution](#fold-resolution)
    - [Auto-Unfold](#auto-unfold)
    - [Stale Fold Points](#stale-fold-points)
    - [Shared Directories](#shared-directories)
    - [Module Dependency Graph](#module-dependency-graph)
    - [Naming Conventions](#naming-conventions)
  - [Known Issues](#known-issues)
    - [Low](#low)
  - [Development Guidelines](#development-guidelines)
    - [Commit Convention](#commit-convention)
    - [Shell Style](#shell-style)
    - [Testing](#testing)
    - [When Making Changes](#when-making-changes)
    - [Releasing / Version Bumps](#releasing-version-bumps)
<!--toc:end-->

## Project Overview

**stow.sh** is a pure-Bash reimplementation of GNU Stow — a symlink farm manager for dotfiles.
License: MIT | Author: David Kristiansen

### Key features beyond GNU Stow

- **Conditional dotfiles** via `##` annotations (e.g. `file##os.linux,shell.bash`)
- **Git-aware filtering** using `.gitignore` rules (including negation patterns)
- **`.stowignore` file**: per-package glob patterns to permanently exclude files and directories (e.g. `Makefile`, `*.baseline`, `.github`)
- **Quad-layer filtering**: stowignore, git-aware, regex (`-i`), glob (`-I`)
- **User-facing reports**: clean stdout output showing what was stowed/unstowed (`+`/`-`/`~`/`?` symbols)
- **Directory folding**: symlink whole directories when possible
- **XDG-aware folding**: fold barriers derived from `XDG_*` environment variables
- **Auto-unfold**: when a fold point conflicts with an existing real directory at the target, automatically falls back to creating individual file symlinks inside it
- **Stale fold points**: a fold that a later filtered file makes unsafe is unfolded on the next stow or restow, and the filtered file moves out of the package to the target

## Directory Structure

```
stow.sh/
├── bin/
│   └── stow.sh              # CLI entrypoint — sets STOW_ROOT, execs src/main.sh
├── src/
│   ├── main.sh              # Orchestrator — pipeline: parse → scan → filter → fold → stow/unstow
│   ├── args.sh              # CLI argument parsing, path setup, getter functions
│   ├── log.sh               # Logging framework (color, verbosity level, stderr output, user reports)
│   ├── path.sh              # Path and directory helpers, fork-free except for readlink
│   ├── filter.sh            # Path filtering engine (stowignore / git / regex / glob)
│   ├── scan.sh              # Package directory scanner (find -type f)
│   ├── fold.sh              # Directory folding + target resolution (annotation + barrier + exclusion aware)
│   ├── resolve.sh           # Package resolution: scan → filter → fold, with a cache for each run
│   ├── stow.sh              # Stow/unstow operations (symlink creation/removal, conflict handling, auto-unfold, stale fold points)
│   ├── xdg.sh               # XDG fold barrier detection from environment variables
│   ├── dotfiles.sh          # --dotfiles name translation (dot- ↔ . per path component)
│   ├── conditions.sh        # Annotation parsing, condition evaluation, plugin loader
│   └── version.sh           # Version constant (managed by `make release`)
├── conditions.d/            # Built-in condition predicates (loaded as plugins)
│   ├── docker.sh            #   docker — /.dockerenv check
│   ├── container.sh         #   container — Docker/Podman/nspawn/LXC detection
│   ├── desktop.sh           #   desktop — inverse of laptop (no battery)
│   ├── exe.sh               #   exe.<name> — executable in $PATH
│   ├── extension.sh         #   extension — always true (preserve file extensions)
│   ├── laptop.sh            #   laptop — has battery (portable machine)
│   ├── no.sh                #   no — always false (never deploy)
│   ├── os.sh                #   os.<name> — os-release ID, NAME or `uname -s`
│   ├── os-like.sh           #   os-like.<name> — os-release ID or ID_LIKE
│   ├── shell.sh             #   shell.<name> — $SHELL basename match
│   ├── wm.sh                #   wm.<name> — alias for exe
│   └── wsl.sh               #   wsl — /proc/version check
├── hooks/
│   ├── commit-msg           # Git hook — validates conventional commit format (install via: make hooks)
│   └── pre-commit           # Git hook — runs `make lint` and `make test` before each commit
├── test/
│   ├── args.bats            # Tests for args.sh (80 tests)
│   ├── conditions.bats      # Tests for conditions, annotations, sanitization, plugins (57 tests)
│   ├── dotfiles.bats        # Tests for dotfiles.sh: dot- ↔ . translation (13 tests)
│   ├── filter.bats          # Tests for filter.sh (45 tests)
│   ├── fold.bats            # Tests for fold.sh: folding, barriers, exclusions (40 tests)
│   ├── integration.bats     # End-to-end tests via bin/stow.sh, incl. atomicity + dotfiles (215 tests)
│   ├── path.bats            # Tests for path.sh: path and directory helpers (19 tests)
│   ├── scan.bats            # Tests for scan.sh (9 tests)
│   ├── stow.bats            # Tests for stow.sh: stow/unstow operations (83 tests)
│   ├── xdg.bats             # Tests for xdg.sh: XDG barrier computation (12 tests)
│   ├── helpers.bash         # Helpers for the NUL-delimited output of src/ functions
│   └── fixtures/
│       └── paths.bats       # Fixture: realistic dotfile path list (unused)
├── scripts/
│   ├── bundle.sh            # Assembles the single-file release executable (make bundle)
│   └── update_toc.sh        # Regenerates the README table of contents (make toc)
├── docs/                    # User guide, linked from README.md
│   ├── README.md            #   Index of the pages
│   ├── usage.md             #   Options, packages and actions, reports, conflicts
│   ├── ignoring.md          #   .stowignore, git-aware filtering, -i and -I
│   ├── conditions.md        #   ## annotations, built-in and custom conditions
│   ├── dotfiles.md          #   --dotfiles name translation
│   ├── folding.md           #   Folding, XDG barriers, auto-unfold, shared directories, stale fold points
│   └── gnu-stow.md          #   Comparison with GNU Stow
├── assets/
│   └── logo.png             # Project logo (transparent PNG)
├── .github/
│   ├── actions/
│   │   └── setup-tools/
│   │       └── action.yml   # Installs the pinned bats, shellcheck and shfmt for the workflows
│   └── workflows/
│       ├── ci.yml           # CI: lint + tests on pull requests and pushes to main
│       └── release.yml      # CI: lint + test + artifacts (bundle, tarball, checksums) on tag push
├── Makefile                 # install / uninstall / hooks / lint / fmt / test / bundle / toc / release
├── README.md                # Front page: what it does, install, quick start, links to docs/
├── CONTRIBUTING.md          # Development setup, architecture, commit conventions
├── CHANGELOG.md             # Generated by commitizen at release
├── .cz.toml                 # Commitizen: version, tag format, changelog
├── mise.toml                # Development tools: bats, shellcheck, shfmt
├── LICENSE                  # MIT
├── .editorconfig            # shfmt formatting rules (4-space indent)
└── .gitignore               # Ignores build artifacts (/dist/)
```

## Architecture

### Execution Flow

```
bin/stow.sh  →  sets STOW_ROOT  →  exec src/main.sh "$@"
                                          │
                  sources: version.sh, log.sh, path.sh, args.sh, conditions.sh,
                           filter.sh, scan.sh, fold.sh, xdg.sh, dotfiles.sh,
                           resolve.sh, stow.sh
                  loads condition plugins (conditions.d/*.sh + user overrides)
                                          │
                                       main()
                                          │
              parse_args → log_setup → setup_paths → compute_xdg_barriers
                                          │
                  __apply_operations  (pre-flight pass, then apply pass)
                                          │
                  begin_pass, then for each operation, in run order:
                  for each package: __apply_package()
                                          │
                  __candidates_into → resolve_candidates()
                      load_stowignore     (.stowignore glob patterns)
                      scan_package        (find -type f)
                      filter_candidates   (stowignore + git + regex + glob)
                  __targets_into, for a stow or restow
                      fold_targets        (fold points + individual files;
                                           not with --no-folding)
                                          │
                  stow_package() / unstow_package() / restow_package()
                  (evaluate conditions, strip ## annotations,
                   create/remove symlinks, handle conflicts)
```

The source block of `src/main.sh` is the module load order. `scripts/bundle.sh`
reads its module list from that block.

The default source directory is the physical current directory (`pwd -P`), so
the source and the default target are canonical paths. `setup_paths` rejects a
target that is, or lies inside, the source directory or a package of the run.
It resolves each package to its canonical path, and records the name as typed in
`_stow_sh_package_names` for the reports.

### Command Line

- An action flag (`-S`/`-D`/`-R`) applies to the packages after it. Packages
  before the first flag are stowed.
- Packages are discovered only when the command line names none. The last action
  (default stow) then covers them. An action flag without a package, beside a
  named package, is an error.
- The run order does not follow the command line: first the unstow of each
  package that is named only under `-D`, then the restows, then the unstow of
  each package that the run also restows or stows, then the stows. `-D a -R b`
  therefore frees the paths of `a` for `b`, and `-R p -D p` leaves `p` unstowed.
- `-i` and `-I` take one pattern each. A regex that bash cannot compile is an
  error.
- A short option takes its value as the next word or attached (`-t/path`).
- `-v`/`--verbose` raise the level by one; `--verbose=N` sets it.

### Atomic conflict pre-flight

`main()` is all-or-nothing, like GNU Stow. The operation loops live in
`__apply_operations()`, which `main()` runs **twice**:

1. **Pre-flight** — with `_stow_sh_preflight=true` and `_stow_sh_dry_run=true`,
   so nothing on disk changes and `stow_sh::report` stays silent, but errors
   still return non-zero. On any error, `main()` exits with **zero changes
   made**.
2. **Apply** — only reached if the pre-flight was clean.

A user-supplied `--dry-run` runs one reporting pass and never applies.

A pre-flight changes nothing on disk, so records in `src/stow.sh` hold what the
pass did up to now. `stow_sh::begin_pass` clears them at the start of each pass:

- `_stow_sh_claims` maps each claimed link path to its source, and
  `_stow_sh_claim_keys` maps the link path to the claim key: its real path, with
  the symlinks of the user above it resolved (`__real_path`).
- `_stow_sh_claimed_under` holds the ancestor directories of the claimed links,
  as real paths, each with its number of claims.
- `_stow_sh_vacated` holds the paths that the pass would delete, and
  `_stow_sh_vacate_left` counts what stays in their directories. `-D a -S b`
  and `-D a -R b` can therefore replace a path of `a`, because the unstow of `a`
  comes first (see Command Line for the run order).
- `_stow_sh_unfolded_folds` maps each fold point that the pass took apart, or
  tried to, to its outcome. `_stow_sh_unfold_names` maps the real path of the fold
  point to that key, because a symlink of the user can give it two link paths.

The pre-flight reports these errors. `--force` and `--adopt` resolve only the
file and symlink conflicts of the last two entries.

- **Duplicate claims** (`__check_claims`): a second source for one link path
  (two true variants of a file, or two packages), a link below a claimed link,
  or a file over a directory that holds claimed links. The same source is not a
  conflict, so `-R x -S x` works. A directory source over claimed links
  auto-unfolds.
- **Ancestors** (`__check_ancestors`): an ancestor that is not a directory, or a
  symlink of the user into another package of the source directory. A fold point
  of that package splits (see Shared Directories). A package can itself be a symlink out of the source
  directory; `__load_outer_packages` resolves those one time for each run. A
  user symlink that leads into no package is not a conflict, and the link goes
  through it.
- **Source directory** (`__check_outside_source`): a link path inside the source
  directory or a package.
- **Permissions** (`__check_writable`): a directory in which the run has to
  create, move, or delete an entry, without write and search permission.
- **Existing symlink** (`__clear_symlink`): one that does not lead to the source,
  without `--force`. A fold point of another package splits when the source is a
  directory too.
- **Existing file or directory** (`__clear_real_path`): one without `--adopt` or
  `--force`, and under `--adopt` a file/directory type mismatch.

`__check_force` guards each `--force` deletion: it refuses a path that resolves
outside the target, and a real directory. It runs in the pre-flight too.

Stale fold points that cannot come apart and missing sources are errors of the
same pass.

An unstow removes only links of the package. A link path that holds none (a real
file or directory, or a link of the user or of another package) stays, without
an error, and gets a `~ skip` report line (`__skip_unowned`). `-D a b` therefore
does not depend on the order. `__remove_link` also leaves a link that this run
made for another package. A skipped path is not vacated, so the stow phase of a
restow meets it and reports its conflict.

The operations run under `||`, where `set -e` has no effect. `rm`, `ln` and `mv`
operations go through `__run_op`, which returns non-zero on failure and prints
the report line only after the command succeeds. `mkdir` and `rmdir` calls check
their status too.

### XDG-Aware Folding

XDG directories (derived from set `XDG_*` environment variables) act as fold barriers:

- **No hardcoded paths** — barriers are computed purely from environment variables
- **Fold stops at the barrier** — the XDG directory itself cannot be a symlink
- **Children can still fold** — e.g. `.config/nvim/` can be symlinked as a whole
- **Ancestors are protected** — if `.local/share` is a barrier, `.local` also cannot fold
- **A symlink of the user stays** — `~/.config → /elsewhere` is a barrier under
  the path as written, and links go through it. The canonical path is a barrier
  too, if it lies below the target
- **On by default** — disable with `--no-xdg`

Checked variables: `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_STATE_HOME`,
`XDG_CACHE_HOME`, `XDG_BIN_HOME`, `XDG_RUNTIME_DIR`

Example with `XDG_CONFIG_HOME=/home/user/.config` and target `/home/user`:
- Barrier: `.config`
- `.config/nvim/` → can be a single symlink (child of barrier)
- `.config/` → must be a real directory (barrier itself)

### Condition + Fold Interaction

Annotations (`##`) affect the pipeline at two points:

1. **Fold phase**: an annotated directory (e.g. `dir##cond/`) CAN be a fold point
   if all children inside it are clean (no `##` in their own names). Only ancestors
   ABOVE the deepest annotated segment are tainted — they would expose the raw `##`
   name if folded. A directory with a `##`-annotated child file cannot be folded.
2. **Stow phase**: each annotated path has its conditions evaluated. Conditions on
   **directory segments propagate** to all files underneath — if a directory has
   `##no`, every file inside is skipped. If conditions pass, the symlink target
   uses the annotated name while the link name is sanitized (annotations stripped).
   If conditions fail, the file/directory is skipped entirely.

Example: `.config/mise/conf.d/20-desktop.toml##!docker`
- Fold: `conf.d/` cannot be folded (has annotated child)
- Stow: if not in Docker, symlink as `20-desktop.toml`; if in Docker, skip

Example: `.local/lib/stow.sh##no/src/main.sh`
- Fold: `stow.sh##no/` CAN fold (clean children, annotation is on directory itself)
- Stow: `##no` condition fails → entire directory fold point is skipped as one unit

Example: `.config/zsh##shell.zsh/.zshrc`
- Fold: `zsh##shell.zsh/` CAN fold (clean children); `.config` is tainted (ancestor)
- Stow: if shell is zsh, symlink `~/.config/zsh → .../zsh##shell.zsh`; otherwise skip

### Fold Resolution

`fold_targets` receives a single candidate list (post-filter) and the package
root path. It returns the final resolved target list:

- **Fold points**: directories that can be symlinked as a whole (shallowest/maximal)
- **Individual files**: files not covered by any fold point

A directory is foldable only if:
1. All entries on disk under it are accounted for in the candidate list
   (`__dir_complete` lists the actual filesystem through `__list_dir` — no
   fork). Symlinks, and subdirectories without a regular file, do not count
2. No descendant has a `##` annotation in its own name (or, under
   `--dotfiles`, a `dot-` prefix)
3. It is not a fold barrier or ancestor of a barrier

Completeness is checked bottom-up: child directories are resolved before
parents. The scan finds regular files only (`find -type f`).

A path can hold every byte except NUL, also a newline. Where a list of paths
crosses a process boundary, each path ends with NUL (`scan_package`,
`filter_candidates`, `fold_targets`, `resolve_candidates`,
`compute_xdg_barriers`). Inside the shell a list is an array: the resolution
cache maps each key to the name of a global array. A command substitution drops
a newline at the end of a path, so `src/` reads the output of `readlink` and
`realpath` with `read -d ''` (`__canonical_path`).

```
Usage: stow_sh::fold_targets [--barrier=PATH ...] pkg_root -- cand1 cand2 ...
```

Example output with `--barrier=.config`:
```
Input candidates:
  .config/nvim/init.lua
  .config/nvim/lua/plugins.lua
  .config/mise/conf.d/00-core.toml
  .config/mise/conf.d/20-desktop.toml##!docker
  .config/mise/config.toml
  .bashrc

Output:
  .bashrc                                      (flat file)
  .config/mise/conf.d/00-core.toml             (individual — tainted subtree)
  .config/mise/conf.d/20-desktop.toml##!docker (individual — annotated)
  .config/mise/config.toml                     (individual — tainted parent)
  .config/nvim                                 (fold point — clean subtree)
```

### Auto-Unfold

When a fold point (directory) conflicts with an existing real directory at the
target, stow automatically falls back to creating individual file symlinks
inside the existing directory. This handles common real-world scenarios:

- **`.gnupg/`**: only `gpg-agent.conf` in dotfiles, but `~/.gnupg` has private keys, keyrings
- **`.config/opencode/`**: dotfiles have config files, but target has app-generated `node_modules/`, `bun.lock`
- **`.config/teams-for-linux/`**: only `config.json` in dotfiles, but target has Electron app data

**Stow behavior**: `__create_link` detects that `source_path` is a directory and
that `link_path` is a real directory (not a symlink), or holds links that this
pass claims. `__each_child` then calls `__create_link` for each **immediate
child** of the source directory. A child directory that does not exist at the
target becomes a directory symlink (folded); one that does recurses. This
minimizes the number of symlinks.

**Unstow behavior**: an unstow works on the candidates, without folding, so an
unfolded tree comes down file by file. `__remove_covering_fold` removes a
fold point of the package that lies above a link path, one time: a directory
symlink to the directory of the package that maps to it (`__is_own_link`). A link
of the user to another path of the package stays. A
sweep then removes the links that no target covers (see Stale Fold Points).
`__remove_link` also handles a directory source over a real directory, through
`__each_child`. The parent cleanup of `__unlink` removes empty directories and
stops at a symlink. A link path that holds no link of the package stays (see
Atomic conflict pre-flight).

Example with `.config/opencode` (target has `bun.lock`, `node_modules/`):
```
~/.config/opencode/           (real dir — auto-unfolded)
  agents/ → pkg/agents/       (directory symlink — didn't exist at target)
  themes/ → pkg/themes/       (directory symlink — didn't exist at target)
  opencode.json → pkg/...     (file symlink)
  bun.lock                    (untouched app file)
  node_modules/               (untouched app directory)
```

### Stale Fold Points

A fold point stays correct only while every file in the folded directory
belongs at the target. A file that the filter removes — a new gitignored file,
or a new `.stowignore` pattern — makes the fold point stale. `fold_targets`
drops such a directory and resolves individual files instead.

`__plan_and_sweep` records the plan of the run for one package before it creates
a link: `_stow_sh_planned_links` (link paths), `_stow_sh_planned_sources`
(package paths of the targets) and `_stow_sh_planned_source_dirs` (their
ancestors in the package). The plan includes targets whose conditions fail, so
an annotated entry is package content and never moves.

The ancestor walk in `__check_ancestors` reads the plan:

- The ancestor symlink is in `_stow_sh_planned_links` — the run keeps the fold
  point, and each file below it is already stowed.
- The ancestor symlink is not in the plan — the fold point is stale.
  `__unfold_stale` replaces it with a real directory. `__unfold_stale_walk`
  then moves each entry that the plan does not hold out of the package and
  into the target.

The move (`evict` in the report) is the purpose of the operation. The stale
fold pointed the write of an application at the package, so the file sits in
the repository, where `git clean -xdf` removes it. The move puts the file at
the target, where the application reads it, and leaves the repository clean.

A fold point that serves only planned files (`__has_unplanned` finds nothing,
for example under `--no-folding`) comes apart without a move. Else, eviction is
on by default and gated:

- **Only untracked files move.** `__unfold_stale` records the tracked files
  below the fold point (`git ls-files`) in `_stow_sh_evict_tracked`, and the
  walk refuses a tracked entry with an error. A tracked file that drops out
  of the plan points at a transient filter (a one-off `-I`/`-i` flag, a new
  `.stowignore` pattern), and a move would pull repository content out of
  the repository. The pre-flight turns the error into an atomic abort.
- **A failing `git ls-files` is an error**, and the fold point stays.
- **`--no-evict` keeps the fold point** and warns. `--evict`/`--no-evict`
  parse like `-g`/`-G` and are mutually exclusive when both are explicit.
- **A package outside a git work tree keeps the fold point** and warns —
  without git, package content and application state look the same.

An unfold can end without an entry, when the conditions of every file below the
fold point fail. `__drop_empty_unfolds` then removes the directory that the
unfold made, and leaves its parents.

A tracked symlink in the folded directory is the exception to the move. The
scan emits regular files only, so no plan holds the symlink. The walk keeps it
in the package and links to it from the target.

A kept fold point sets `_stow_sh_fold_kept`, and `__check_ancestors` then treats
the files below it as already stowed (they stay visible through the symlink).

Two details keep the operation safe:

- `_stow_sh_unfolded_folds` records the outcome for each fold point, so one
  unfold is reported. A dry-run pass does not remove the symlink, so every file
  below it detects the same stale fold point.
- A stale fold point suppresses the conflict checks for paths below it. A
  dry-run pass still reads through the symlink, and the package content that
  shows through is not a conflict.

`_stow_sh_pkg_mutated` marks a package whose directory the run changed, which
also covers `--adopt`. `__apply_package` drops the cached resolution of that
package.

**The sweep**: the per-file detection needs a planned link below the fold
point, and a fold point whose whole subtree the filter removed has none.
`__sweep` closes that gap: before the link loop, it walks the package's
directories, computes each one's link path, and hands any package-pointing
symlink that the plan does not hold to `__unfold_stale`. It
prunes at planned fold points and paths absent from the target, so it costs a
few lstat calls per run. It descends through a symlink of the user to a directory
(`~/.config → /elsewhere`), as a stow links through it, but never into the source
directory or a package. `restow_package` runs the sweep
before its unstow phase, because the unstow deletes a fold point without a look
at the files that it serves.

A bare `-D` runs the same walk after its unlink loop, with an empty plan, and
deletes the links of the package that are still there:

- `__unlink_swept_fold` — a fold point that belongs to the package under its own
  path. An unstow moves no file: what the fold point served, also untracked
  application state, stays in the package directory, and a warning names that
  directory.
- `__unlink_swept_link` — the link to a filtered file, or to a symlink of the
  package that an auto-unfold linked. The link content must equal what stow
  writes for that entry, so a link of the user or of another package stays.

The filters of an unstow therefore do not protect a link: `-D pkg -I PATTERN`
removes the matching links too. A stow or a restow leaves the link of a file that
became filtered.

### Shared Directories

Two packages can link into one directory. No package may fold it then.

**In one run**: `__load_dir_owners` (`resolve.sh`) maps each link directory that
the stowed and restowed packages need to its package, or to `*` for several. A
file whose conditions fail needs no directory. The key is the real path of the
directory, so `~/.config/d` and `~/cfg/d` are one directory if `~/.config` leads to
`~/cfg`. `__targets_into` passes each directory that another package needs to
`fold_targets` as a barrier, so the order of the packages does not matter.

**From an earlier run**: a directory symlink into another package is a fold
point of that package if it maps to its own link path (`__find_fold_package`).
The package can lie at any depth of the source directory (`-S sub/a`): each
directory between the source directory and the link target is a candidate, and the
shortest one that maps wins. A directory below a package of the run is content of
that package. A symlink of the user that maps exactly, such as
`~/nvim → a/.config/nvim`, has the form of a link of the package `a/.config`, and
counts as one: a split replaces it with a directory that serves the same files.
With `~/.config → ~/cfg`, a fold point has two link paths, and the
split uses the one that the package gives to it.

`__check_ancestors` finds one above a link path, and `__clear_symlink` one at the
link path of a directory. `__create_link` then calls `__split_fold` and starts
again. The split:

1. resolves the other package through `__targets_into`, so its filters and its
   conditions apply, and it folds nothing that the run needs as a directory
2. hides the plan of the current package behind local variables of the same
   names, and records the plan of the other package for the directory
3. replaces the fold point through `__unfold_stale`, and links the targets of the
   other package through `__link_targets`

The current package can hold a directory without a regular file where the other
package has one with files, or its fold point. `__create_link` skips it, as the
scan does.

All links of a split are claims, so the pre-flight predicts them and finds a name
clash between the packages. `--force` and `--adopt` do not change a split.

These cases stay a conflict:

- The run does not stow the other package, and the split would change what that
  package serves (`__is_split_neutral`): the folded directory holds an entry that
  is not a target of it (a filtered file, or a symlink), the conditions of a
  target fail in this run, or the annotations or the `--dotfiles` flag of this run
  give an entry another name than the fold point serves. The error names the remedy: stow both packages in one
  run. The eviction rules then decide, in each order of the packages. If they keep
  the fold point (`--no-evict`, no git work tree), that is a conflict too, and an
  earlier unstow of the other package resolves it.
- The fold point lies in the source directory itself, seen through a symlink. It
  is package content then.
- The source is a file. `--force` replaces the fold point then, as it replaces a
  file link of another package.

A fold point below a symlink of the user (`~/.config → /elsewhere`) splits under
the same rules. The links there are relative to the real directory.

### Module Dependency Graph

```
main.sh
  ├── version.sh    (version constant — no deps)
  ├── log.sh        (logging and the verbosity level — no deps)
  ├── path.sh       (path and directory helpers — no deps)
  ├── args.sh       (arg parsing and path setup — calls log.sh, path.sh)
  ├── conditions.sh (## annotations, condition evaluation, plugin loader — calls log.sh)
  │     └── loads: conditions.d/*.sh (built-ins), then $XDG_CONFIG_HOME/stow.sh/conditions/*.sh (user)
  ├── filter.sh     (filtering — calls log.sh, reads args.sh state)
  ├── scan.sh       (scanning — calls log.sh)
  ├── fold.sh       (folding — calls log.sh, path.sh, args.sh)
  ├── xdg.sh        (XDG barriers — calls log.sh, reads XDG_* env vars)
  ├── dotfiles.sh   (--dotfiles name translation — calls args.sh)
  ├── resolve.sh    (scan → filter → fold, shared directories — calls log.sh, path.sh, args.sh, filter.sh, scan.sh, fold.sh, conditions.sh, dotfiles.sh, and stow.sh for __real_path)
  └── stow.sh       (stow/unstow ops — calls log.sh, args.sh, path.sh, conditions.sh, dotfiles.sh, fold.sh, resolve.sh)
```

### Naming Conventions

All functions except `main` use the `stow_sh::` namespace prefix.
Condition predicates use `stow_sh::condition::<type>` namespace (e.g. `stow_sh::condition::os`).
State variables use the `_stow_sh_` prefix. Code in `src/` reads them without a
fork: a flag through its predicate (`stow_sh::is_force`), another value directly
from its variable (`"$_stow_sh_source"`), a package list through a nameref
(`__op_array`). The getters of `args.sh` (`stow_sh::get_source`) print to stdout
for callers outside `src/`, such as the tests. Do not call one in `src/`, because
a command substitution forks.

## Known Issues

### Low

1. **A package below the first level that is itself a symlink out of the source
   directory** (`sub/a → /elsewhere/a`) is recognised only in a run that names it.
   A later `-S b` takes its fold point for a symlink of the user to a foreign
   directory, and can link through it, into the package. Name both packages in one
   run. A search for such symlinks is no solution: a symlink that is package
   content looks the same, and its directory can be one that the user links to.

## Development Guidelines

### Commit Convention

This project enforces [Conventional Commits](https://www.conventionalcommits.org/).
A `commit-msg` git hook validates the format. Install via `make hooks`.

**Format**: `<type>[(<scope>)][!]: <description>`

**Allowed types**: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, `revert`

**Scopes** (optional, common ones): `stow`, `fold`, `filter`, `scan`, `args`, `log`, `xdg`, `conditions`

**Examples**:
```
feat(fold): add XDG barrier support
fix: handle symlink-only subdirectories in completeness check
refactor(stow)!: rename internal link function
docs: update AGENTS.md with auto-unfold architecture
test(integration): add auto-unfold end-to-end tests
chore: bump version to 0.9.0
```

**Rules**:
- Subject line max 72 characters (soft warning)
- Description starts with lowercase (soft warning)
- Merge and revert commits (generated by git) are allowed as-is
- Breaking changes: append `!` before `:` and/or add `BREAKING CHANGE:` footer

### Shell Style

- **Linter**: shellcheck, pinned to 0.11.0 in `mise.toml` and CI
- **Formatter**: shfmt (configured in `.editorconfig`), pinned to 3.15.0 in
  `mise.toml` and CI; `make fmt` applies it
- **Indentation**: 4 spaces
- **Error mode**: `set -euo pipefail` in all entrypoints
- **Namespace**: all new functions must use `stow_sh::` prefix
- **Condition predicates**: `stow_sh::condition::<type>` prefix
- **State variables**: `_stow_sh_` prefix; read them without a fork (see
  Naming Conventions)
- **Lint and test**: `make lint` (shellcheck and a shfmt diff, both required)
  and `make test` are the single definition; the pre-commit hook and both
  workflows call them
- **Output**: user-facing output to stdout, log/debug to stderr
- **Quoting**: always quote variables, especially in `$()` and parameter expansions

### Testing

- **Framework**: [bats-core](https://github.com/bats-core/bats-core)
- **Run tests**: `make test` or `bats --verbose-run test/`
- **Test location**: `test/*.bats`, fixtures in `test/fixtures/`
- **Current coverage** (573 tests, all passing):
  - `args.bats` — CLI argument parsing, short-flag expansion, path setup, getters, action flags, `-S`/`-D`/`-R` auto-discovery, option values, `--dry-run` alias, mutual exclusion checks, target overlap, evict flags (80)
  - `conditions.bats` — annotation parsing, path sanitization, condition evaluation, os and os-like names, plugins, directory propagation (57)
  - `dotfiles.bats` — `dot-` name translation in both directions (13)
  - `filter.bats` — git-aware (incl. names git quotes), regex, glob filtering, stowignore matching (45)
  - `fold.bats` — directory folding with annotation taint, XDG barriers, filesystem completeness, exclusion awareness, empty candidate list (40)
  - `integration.bats` — end-to-end via `bin/stow.sh`: stow, unstow, restow, folding, XDG barriers, annotations, force, adopt, dry-run, ignore patterns, error cases, idempotency, self-stow, symlinked cwd, directory condition propagation, auto-unfold, stale fold points, `.stowignore`, report output, `-S`/`-D`/`-R` auto-discovery, ancestor fold point detection, packages with no surviving candidate, the tracked-file evict guard, --no-evict, fully ignored fold sweep, mutual exclusion checks, claims and cross-package conflicts, symlinked packages, source-directory and split conflicts, permission refusals, unstow of paths the package does not hold (215)
  - `path.bats` — parent, relative path, containment, ancestor sets, directory listing and emptiness (19)
  - `scan.bats` — recursive scanning, dotfiles, annotated filenames, spaces, newlines (9)
  - `stow.bats` — stow/unstow operations: symlinks, annotations, conflicts, force, adopt, dry-run, auto-unfold, ancestor fold point detection, stale fold points and eviction, the sweep for fully filtered folds, the tracked-file evict guard, --no-evict, non-git packages, failed commands (83)
  - `xdg.bats` — XDG barrier computation from environment variables (12)

### When Making Changes

1. Always run `make test` after changes and fix any regressions.
2. When adding/renaming/removing files, update the directory structure in this file.
3. When fixing known issues, remove them from the known issues list above.
4. When introducing new known issues, add them here.
5. Keep this file stateless — it should describe the **current** state of the project, not history.

### Releasing / Version Bumps

**Always use `make release`** to bump versions. Never manually edit `src/version.sh` or `.cz.toml`, and never manually create version tags.

`make release` runs the full pipeline:
1. Checks for a clean working tree
2. Installs git hooks
3. Runs lint and the test suite
4. Calls `cz bump`, which updates `src/version.sh` and `.cz.toml`, writes
   `CHANGELOG.md` (`update_changelog_on_bump`), creates the bump commit, and
   tags it with the `v` prefix (`v0.10.3`, etc.)

After `make release` completes, push with: `git push && git push --tags`
