# AGENTS.md — stow.sh

<!--toc:start-->
- [AGENTS.md — stow.sh](#agentsmd-stowsh)
  - [Project Overview](#project-overview)
    - [Key features beyond GNU Stow](#key-features-beyond-gnu-stow)
  - [Directory Structure](#directory-structure)
  - [Architecture](#architecture)
    - [Execution Flow](#execution-flow)
    - [XDG-Aware Folding](#xdg-aware-folding)
    - [Condition + Fold Interaction](#condition-fold-interaction)
    - [Fold Resolution](#fold-resolution)
    - [Auto-Unfold](#auto-unfold)
    - [Stale Fold Points](#stale-fold-points)
    - [Module Dependency Graph](#module-dependency-graph)
    - [Naming Conventions](#naming-conventions)
  - [Known Issues](#known-issues)
    - [Medium](#medium)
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
- **Stale fold points**: a fold that a later filtered file makes unsafe is unfolded on the next run, and the filtered file moves out of the package to the target

## Directory Structure

```
stow.sh/
├── bin/
│   └── stow.sh              # CLI entrypoint — sets STOW_ROOT, execs src/main.sh
├── src/
│   ├── main.sh              # Orchestrator — pipeline: parse → scan → filter → fold → stow/unstow
│   ├── args.sh              # CLI argument parsing, path setup, getter functions
│   ├── log.sh               # Logging framework (color, verbosity level, stderr output, user reports)
│   ├── path.sh              # Fork-free path and directory helpers
│   ├── filter.sh            # Path filtering engine (stowignore / git / regex / glob)
│   ├── scan.sh              # Package directory scanner (find -type f)
│   ├── fold.sh              # Directory folding + target resolution (annotation + barrier + exclusion aware)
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
│   ├── args.bats            # Tests for args.sh (59 tests)
│   ├── conditions.bats      # Tests for conditions, annotations, sanitization, plugins (53 tests)
│   ├── dotfiles.bats        # Tests for dotfiles.sh: dot- ↔ . translation (12 tests)
│   ├── filter.bats          # Tests for filter.sh (43 tests)
│   ├── fold.bats            # Tests for fold.sh: folding, barriers, exclusions (38 tests)
│   ├── integration.bats     # End-to-end tests via bin/stow.sh, incl. atomicity + dotfiles (99 tests)
│   ├── path.bats            # Tests for path.sh: path and directory helpers (15 tests)
│   ├── scan.bats            # Tests for scan.sh (8 tests)
│   ├── stow.bats            # Tests for stow.sh: stow/unstow operations (71 tests)
│   ├── xdg.bats             # Tests for xdg.sh: XDG barrier computation (10 tests)
│   └── fixtures/
│       └── paths.bats       # Fixture: realistic dotfile path list (unused)
├── scripts/
│   ├── bundle.sh            # Assembles the single-file release executable (make bundle)
│   └── update_toc.sh        # Regenerates the README table of contents (make toc)
├── assets/
│   └── logo.png             # Project logo (transparent PNG)
├── .github/
│   ├── actions/
│   │   └── setup-tools/
│   │       └── action.yml   # Installs the pinned bats and shfmt for the workflows
│   └── workflows/
│       ├── ci.yml           # CI: lint + tests on pull requests and pushes to main
│       └── release.yml      # CI: lint + test + artifacts (bundle, tarball, checksums) on tag push
├── Makefile                 # install / uninstall / hooks / lint / fmt / test / bundle / toc / release
├── README.md                # User documentation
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
                           stow.sh
                  loads condition plugins (conditions.d/*.sh + user overrides)
                                          │
                                       main()
                                          │
                    ┌─────────────────────┼─────────────────────┐
                    │                     │                     │
             parse_args()          setup_paths()      compute_xdg_barriers()
             (CLI flags)        (source/target dirs)  (XDG_* → fold barriers)
                                                               │
                    for each operation and package: __apply_package()
                                                               │
                                                      resolve_package()
                                                      (cached per package)
                                                               │
                                                     load_stowignore()
                                                     (.stowignore glob patterns)
                                                               │
                                                        scan_package()
                                                        (find -type f)
                                                               │
                                                     filter_candidates()
                                                     (stowignore + git + regex + glob)
                                                               │
                                                     fold_targets()
                                                     (resolve: fold points + individual files;
                                                      stow only, not unstow)
                                                               │
                                              stow_package() / unstow_package()
                                              (evaluate conditions, strip ## annotations,
                                               create/remove symlinks, handle conflicts)
```

The source block of `src/main.sh` is the module load order. `scripts/bundle.sh`
reads its module list from that block.

The default source directory is the physical current directory (`pwd -P`), so
the source and the default target are canonical paths.

### Atomic conflict pre-flight

`main()` is all-or-nothing, like GNU Stow. The operation loops live in
`__apply_operations()`, which `main()` runs **twice**:

1. **Pre-flight** — with `_stow_sh_preflight=true` and `_stow_sh_dry_run=true`,
   so `__create_link` / `__remove_link` mutate nothing and `stow_sh::report`
   stays silent, but unresolved conflicts still return non-zero. If any
   conflict is found, `main()` prints it and exits with **zero changes made**.
2. **Apply** — only reached if pre-flight was clean; runs for real.

A pre-flight changes nothing on disk, so three records in `src/stow.sh` hold
what the pass did up to now. `begin_pass()` clears them at the start of each
pass:

- `_stow_sh_claims` maps each link path to its source. `__check_claims`
  reports a conflict when a second source maps to the path (two true variants
  of one file, or two packages), or when a link lies below a claimed path. The
  same source is not a conflict, so `-R x -S x` works.
- `_stow_sh_claimed_under` holds the ancestor directories of the claimed
  links. A fold point over such a directory auto-unfolds. A file over it is a
  conflict.
- `_stow_sh_vacated` holds the paths that a dry-run pass would delete, so
  `-D a -S b` can replace a path of `a`. The order is restow, unstow, stow.

`__check_ancestors` reports two more conflicts, which `--force` and `--adopt`
do not resolve: an ancestor that is not a directory, and an ancestor symlink
into another package of the source directory. A link below the second one would
land inside that package. A package can itself be a symlink out of the source
directory, so `__load_outer_packages` resolves those packages one time for each
run. A user symlink that leads into no package is not a conflict, and the link
goes through it.

The operations run under `||`, where `set -e` has no effect. `__run_op` and the
`mkdir`/`rmdir` calls therefore check each command, log an error, and return
non-zero. `__run_op` prints the report line only after the command succeeds.

The two `--force` safety guards in `__check_force` (refuse to delete outside
the target dir, and refuse to recursively delete a real directory) run *before*
`__run_op` returns on a dry-run, so a `--force` conflict that cannot be resolved is
also caught during pre-flight rather than half-applied. A user-supplied
`--dry-run` skips the apply pass entirely.

### XDG-Aware Folding

XDG directories (derived from set `XDG_*` environment variables) act as fold barriers:

- **No hardcoded paths** — barriers are computed purely from environment variables
- **Fold stops at the barrier** — the XDG directory itself cannot be a symlink
- **Children can still fold** — e.g. `.config/nvim/` can be symlinked as a whole
- **Ancestors are protected** — if `.local/share` is a barrier, `.local` also cannot fold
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
   (verified via bash glob on the actual filesystem — no fork)
2. No descendant has a `##` annotation in its own name (or, under
   `--dotfiles`, a `dot-` prefix)
3. It is not a fold barrier or ancestor of a barrier

Completeness is checked bottom-up: child directories are resolved before
parents. Symlinks inside the package directory are ignored (scan only finds
regular files via `find -type f`).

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

**Stow behavior**: `__create_link` detects `source_path` is a directory AND
`link_path` is an existing real directory (not a symlink). Instead of erroring,
`__each_child` calls `__create_link` for each **immediate child** of the source
directory. Child directories that don't exist at the target
become directory symlinks (folded); those that do exist as real directories
trigger recursive auto-unfold. This minimizes the number of symlinks created.

**Unstow behavior**: `__remove_link` detects `expected_source` is a directory AND
`link_path` is a real directory (not a symlink). `__each_child` calls
`__remove_link` for each immediate child of the source directory. Directory
symlinks are removed directly; real directories recurse. Empty directories are
cleaned up by the parent-directory cleanup. When the link path lies below a
directory symlink into the package, `__remove_covering_fold` removes that
symlink one time. A user's file or symlink at the link path is an error, unless
the conditions of the source fail (`__is_inactive`): stow made no link there.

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
already drops such a directory and resolves individual files instead, so the
detection happens in `__create_link`, through `__check_ancestors`.

`__plan_and_sweep` records the plan of the run in `_stow_sh_planned_links` (link
paths) and `_stow_sh_planned_under` (their ancestor directories) before it
creates a link. The ancestor walk in `__check_ancestors` then reads the plan:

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

A fold point that serves only planned files (for example under `--no-folding`)
comes apart without a move. Else, eviction is on by default and gated three
ways:

- **Only untracked files move.** `__unfold_stale` records the tracked files
  below the fold point (`git ls-files`) in `_stow_sh_evict_tracked`, and the
  walk refuses a tracked entry with an error. A tracked file that drops out
  of the plan points at a transient filter (a one-off `-I`/`-i` flag, a new
  `.stowignore` pattern), and a move would pull repository content out of
  the repository. The pre-flight turns the error into an atomic abort.
- **`--no-evict` keeps the fold point** and warns. `--evict`/`--no-evict`
  parse like `-g`/`-G` and are mutually exclusive when both are explicit.
- **A package outside a git work tree keeps the fold point** and warns —
  without git, package content and application state look the same.

A tracked symlink in the folded directory is the exception to the move. The
scan emits regular files only, so no plan holds the symlink. The walk keeps it
in the package and links to it from the target.

A kept fold point sets `_stow_sh_fold_kept`, and `__check_ancestors` then treats
the files below it as already stowed (they stay visible through the symlink).

Two details keep the operation safe:

- `_stow_sh_unfolded_folds` reports one unfold for each fold point. A dry-run
  pass does not remove the symlink, so every file below it detects the same
  stale fold point.
- A stale fold point suppresses the conflict checks for paths below it. A
  dry-run pass still reads through the symlink, and the package content that
  shows through is not a conflict. Without the guard, the pre-flight of a
  clean run aborts.

`_stow_sh_pkg_mutated` marks a package whose directory the run changed, which
also covers `--adopt`. `__apply_package` drops the cached resolution of that
package.

**The sweep**: the per-file detection needs a planned link below the fold
point, and a fold point whose whole subtree the filter removed has none (#5).
`__sweep_stale_folds` closes that gap: before the link loop, it walks the
package's directories, computes each one's link path, and hands any
package-pointing symlink that the plan does not hold to `__unfold_stale`. It
prunes at planned fold points, foreign symlinks, and paths absent from the
target, so it costs a few lstat calls per run. `restow_package` runs the sweep
before its unstow phase, because the unstow deletes a fold point without a look
at the files that it serves. Bare `-D` does not run the sweep — see Known
Issues.

### Module Dependency Graph

```
main.sh
  ├── version.sh    (version constant — no deps)
  ├── log.sh        (logging and the verbosity level — no deps)
  ├── path.sh       (fork-free path and directory helpers — no deps)
  ├── args.sh       (arg parsing — calls log.sh)
  ├── conditions.sh (## annotations, condition evaluation, plugin loader — calls log.sh)
  │     └── loads: conditions.d/*.sh (built-ins), then $XDG_CONFIG_HOME/stow.sh/conditions/*.sh (user)
  ├── filter.sh     (filtering — calls log.sh, reads args.sh state)
  ├── scan.sh       (scanning — calls log.sh)
  ├── fold.sh       (folding — calls log.sh, path.sh, args.sh)
  ├── xdg.sh        (XDG barriers — calls log.sh, reads XDG_* env vars)
  ├── dotfiles.sh   (--dotfiles name translation — calls args.sh)
  └── stow.sh       (stow/unstow ops — calls log.sh, args.sh, path.sh, conditions.sh, dotfiles.sh)
```

### Naming Conventions

All functions use `stow_sh::` namespace prefix.
Condition predicates use `stow_sh::condition::<type>` namespace (e.g. `stow_sh::condition::os`).
State variables use `_stow_sh_` prefix with getter functions (e.g. `stow_sh::get_source()`).

## Known Issues

### Medium

1. **Subshell getter overhead**: every `$(stow_sh::get_*)` call forks a subshell.
2. **Unstow does not sweep**: a bare `-D` on a package whose folded directory
   became fully filtered resolves zero targets and leaves the fold point.
   A re-stow or restow clears it first (the sweep runs in `__plan_and_sweep`).
3. **`.editorconfig` does not describe the shell style to shfmt**: shfmt does
   not honour `indent_switch_case`, so it outdents `fi`/`esac` inside case
   arms, and `keep_padding` misaligns one-line arms. It also reads the
   hyphenated subscripts `flag_seen[no-git]` and `flag_seen[no-evict]` as
   arithmetic and adds spaces to the keys. The tree is not shfmt-clean, so
   `make lint` treats the shfmt diff as advisory. Do not run `make fmt`.
4. **No split of another package's fold point**: GNU Stow unfolds it and links
   the files of both packages. Here the run reports a conflict. `--no-folding`
   with both packages in one run opens the fold point.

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

- **Formatter**: shfmt (configured in `.editorconfig`)
- **Indentation**: 4 spaces
- **Error mode**: `set -euo pipefail` in all entrypoints
- **Namespace**: all new functions must use `stow_sh::` prefix
- **Condition predicates**: `stow_sh::condition::<type>` prefix
- **State variables**: `_stow_sh_` prefix, accessed via getter functions
- **Lint and test**: `make lint` and `make test` are the single definition;
  the pre-commit hook and both workflows call them
- **Output**: user-facing output to stdout, log/debug to stderr
- **Quoting**: always quote variables, especially in `$()` and parameter expansions

### Testing

- **Framework**: [bats-core](https://github.com/bats-core/bats-core)
- **Run tests**: `make test` or `bats --verbose-run test/`
- **Test location**: `test/*.bats`, fixtures in `test/fixtures/`
- **Current coverage** (408 tests, all passing):
  - `args.bats` — CLI argument parsing, short-flag expansion, path setup, getters, `-S`/`-D`/`-R` auto-discovery, `--dry-run` alias, mutual exclusion checks, evict flags (59)
  - `conditions.bats` — annotation parsing, path sanitization, condition evaluation, os names, plugins, directory propagation (53)
  - `dotfiles.bats` — `dot-` name translation in both directions (12)
  - `filter.bats` — git-aware (incl. names git quotes), regex, glob filtering, stowignore matching (43)
  - `fold.bats` — directory folding with annotation taint, XDG barriers, filesystem completeness, exclusion awareness, empty candidate list (38)
  - `integration.bats` — end-to-end via `bin/stow.sh`: stow, unstow, restow, folding, XDG barriers, annotations, force, adopt, dry-run, ignore patterns, error cases, idempotency, self-stow, symlinked cwd, directory condition propagation, auto-unfold, stale fold points, `.stowignore`, report output, `-S`/`-D`/`-R` auto-discovery, ancestor fold point detection, packages with no surviving candidate, the tracked-file evict guard, --no-evict, fully ignored fold sweep, mutual exclusion checks (99)
  - `path.bats` — parent, relative path, containment, ancestor sets, directory listing (15)
  - `scan.bats` — recursive scanning, dotfiles, annotated filenames, spaces (8)
  - `stow.bats` — stow/unstow operations: symlinks, annotations, conflicts, force, adopt, dry-run, auto-unfold, ancestor fold point detection, stale fold points and eviction, the sweep for fully filtered folds, the tracked-file evict guard, --no-evict, non-git packages (71)
  - `xdg.bats` — XDG barrier computation from environment variables (10)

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
