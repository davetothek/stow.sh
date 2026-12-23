# Contributing to stow.sh

## Prerequisites

- Bash 4.4+, GNU coreutils and GNU findutils
- [bats-core](https://github.com/bats-core/bats-core) for tests
- [shellcheck](https://www.shellcheck.net/) for linting
- [shfmt](https://github.com/mvdan/sh) 3.15.0 for formatting (configured in
  `.editorconfig`)
- [commitizen](https://commitizen-tools.github.io/commitizen/) for version bumps

bats, shellcheck and shfmt are declared in `mise.toml` (shellcheck and shfmt
pinned to the versions CI installs), so with
[mise](https://mise.jdx.dev/) installed they are set up with:

```bash
mise install
```

`make lint` aborts without shellcheck or shfmt, and `make test` aborts without
bats. The pre-commit hook skips a target whose tool is missing and prints a
warning, so without the tools a commit can pass while verifying nothing.

## Development setup

Run directly from the source tree -- `bin/stow.sh` resolves all paths relative to itself:

```bash
# Add bin/ to PATH, or symlink:
ln -sf "$(pwd)/bin/stow.sh" ~/.local/bin/stow.sh
```

Install the git hooks:

```bash
make hooks
```

This installs:

- `commit-msg` — validates the Conventional Commits format
- `pre-commit` — runs `make lint` and `make test`, blocking the commit on
  failure (a missing tool is skipped with a warning; CI is the backstop)

Bypass the pre-commit hook for a work-in-progress commit with
`git commit --no-verify` (not recommended for shared branches).

## Linting

```bash
make lint   # shellcheck + shfmt -d, both required
make fmt    # apply shfmt formatting in place
```

`make lint` fails on a shellcheck finding or a shfmt diff. `make fmt` resolves
the diff.

## Running tests

```bash
make test
# or
bats --verbose-run test/
```

The suite holds unit, integration and end-to-end tests:

| File | Scope |
|------|-------|
| `test/args.bats` | CLI argument parsing |
| `test/conditions.bats` | Annotation parsing, condition evaluation, plugins |
| `test/dotfiles.bats` | `--dotfiles` name translation |
| `test/filter.bats` | Git-aware, regex, glob, stowignore filtering |
| `test/fold.bats` | Directory folding, barriers, exclusions |
| `test/integration.bats` | End-to-end via `bin/stow.sh` |
| `test/path.bats` | Path and directory helpers |
| `test/scan.bats` | Package directory scanning |
| `test/stow.bats` | Stow/unstow operations |
| `test/xdg.bats` | XDG barrier computation |

Always run `make test` after changes and fix any regressions.

## Project structure

```
bin/stow.sh          CLI entrypoint — sets STOW_ROOT, execs main.sh
src/
  main.sh            Orchestrator — scan → filter → fold → stow/unstow
  args.sh            CLI argument parsing, path setup, getters
  log.sh             Logging (color, debug levels, stderr, user reports)
  path.sh            Fork-free path and directory helpers
  filter.sh          Path filtering (stowignore / git / regex / glob)
  scan.sh            Package directory scanner (find -type f)
  fold.sh            Directory folding + target resolution
  resolve.sh         Package resolution: scan → filter → fold, cached
  stow.sh            Stow/unstow operations, conflict handling, auto-unfold
  xdg.sh             XDG fold barrier detection
  dotfiles.sh        --dotfiles name translation
  conditions.sh      Annotation parsing, condition evaluation, plugin loader
  version.sh         Version constant
conditions.d/        Built-in condition plugins
hooks/               Git hooks (commit-msg validation, pre-commit lint+test)
scripts/
  bundle.sh          Assembles the single-file release executable
  update_toc.sh      Regenerates the README table of contents
docs/                User guide, linked from README.md
.github/             Workflows and the setup-tools composite action
test/                bats test suite
```

## Architecture

### Execution flow

```
bin/stow.sh  →  sets STOW_ROOT  →  exec src/main.sh "$@"
                                          │
                  sources: all src/*.sh modules (the order in main.sh
                           is also the bundle order)
                  loads condition plugins (conditions.d/*.sh + user overrides)
                                          │
                                       main()
                                          │
                    parse_args → setup_paths → compute_xdg_barriers
                                          │
                  two passes (pre-flight, then apply), each over
                  restow, unstow, stow — for each package:
                                load_stowignore
                                scan_package      (find -type f)
                                filter_candidates (stowignore + git + regex + glob)
                                fold_targets      (stow only)
                                stow/unstow/restow_package
```

`AGENTS.md` describes the pre-flight, folding and stale fold points in detail.

### Module dependency graph

```
main.sh
  ├── version.sh    (no deps)
  ├── log.sh        (no deps)
  ├── path.sh       (no deps)
  ├── args.sh       (→ log.sh, → path.sh)
  ├── conditions.sh (→ log.sh; loads conditions.d/*.sh + user plugins)
  ├── filter.sh     (→ log.sh, reads args.sh state)
  ├── scan.sh       (→ log.sh)
  ├── fold.sh       (→ log.sh, → path.sh, → args.sh)
  ├── xdg.sh        (→ log.sh, reads XDG_* env vars)
  ├── dotfiles.sh   (→ args.sh)
  ├── resolve.sh    (→ log.sh, → path.sh, → args.sh, → filter.sh, → scan.sh, → fold.sh,
  │                  → conditions.sh, → dotfiles.sh)
  └── stow.sh       (→ log.sh, → args.sh, → path.sh, → conditions.sh, → dotfiles.sh, → fold.sh,
                     → resolve.sh)
```

### Naming conventions

- Functions: `stow_sh::` namespace prefix
- Condition predicates: `stow_sh::condition::<type>`
- State variables: `_stow_sh_` prefix; read them without a fork (predicate or
  variable, not `$(stow_sh::get_…)`)

## Commit convention

This project enforces [Conventional Commits](https://www.conventionalcommits.org/). The `commit-msg` hook validates format.

**Format**: `<type>[(<scope>)][!]: <description>`

**Types**: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, `revert`

**Scopes** (optional): `stow`, `fold`, `filter`, `scan`, `args`, `log`, `xdg`, `conditions`

**Examples**:
```
feat(fold): add XDG barrier support
fix: handle symlink-only subdirectories in completeness check
refactor(stow)!: rename internal link function
test(integration): add auto-unfold end-to-end tests
```

## Shell style

- **Linter**: shellcheck 0.11.0, as CI installs it (must pass clean; run `make lint`)
- **Formatter**: shfmt (configured in `.editorconfig`; run `make fmt`)
- **Indentation**: 4 spaces
- **Error mode**: `set -euo pipefail` in all entrypoints
- **Namespace**: all functions except `main` use the `stow_sh::` prefix
- **Output**: user-facing output to stdout, log/debug to stderr
- **Quoting**: always quote variables

## Releasing

**Always use `make release`** to bump versions. Never manually edit `src/version.sh` or `.cz.toml`.

```bash
make release          # clean tree check → hooks → lint → tests → cz bump (changelog + tag)
git push && git push --tags   # triggers the release workflow
```

Every pull request and every push to `main` runs `make lint` and `make test`
via GitHub Actions (`.github/workflows/ci.yml`). The release workflow
(`release.yml`) runs the same targets on a `v*` tag and attaches three artifacts to the GitHub Release:

- `stow.sh` — single self-contained executable (build locally with `make bundle`)
- `stow.sh-<version>.tar.gz` — source tarball (extract + `make install`)
- `SHA256SUMS` — checksums for both

## Adding a condition plugin

Create a file in `conditions.d/` with a function named `stow_sh::condition::<type>`:

```bash
# conditions.d/mycheck.sh
stow_sh::condition::mycheck() {
    local arg="${1:-}"    # part after the dot (e.g. mycheck.foo → "foo")
    # return 0 if condition is met, 1 otherwise
}
```

The argument after the dot in `##mycheck.value` is passed as `$1`. A condition
without a dot receives no argument.

Add tests in `test/conditions.bats` and update the built-in conditions table in `docs/conditions.md`.
