# Contributing to stow.sh

## Prerequisites

You need these tools:

| Tool | Use |
|------|-----|
| Bash 4.4 or later | Run stow.sh |
| `find`, `readlink`, `sort`, `xargs`, `ln`, `mv` (GNU, BSD or BusyBox) | Run stow.sh |
| git | The git filter and many tests |
| GNU make | Run the `Makefile` targets |
| [bats-core](https://github.com/bats-core/bats-core) | Run the tests |
| [shellcheck](https://www.shellcheck.net/) 0.11.0 | Find defects in the shell code |
| [shfmt](https://github.com/mvdan/sh) 3.15.0 | Format the shell code. `.editorconfig` holds its rules |
| [commitizen](https://commitizen-tools.github.io/commitizen/) | Make a release |

`mise.toml` lists bats, shellcheck and shfmt. The shellcheck and shfmt versions
are the same as the versions that CI installs. If you have
[mise](https://mise.jdx.dev/), install the tools with this command:

```bash
mise install
```

On macOS, the Bash of the system is too old. Install a new one with
`brew install bash`. On FreeBSD, use `gmake` in place of `make`.

If a tool is missing:

- `make lint` stops if shellcheck or shfmt is missing.
- `make test` stops if bats is missing.
- The pre-commit hook skips a check when its tool is missing, and it prints a
  warning. Thus, without the tools, a commit can pass with no check.

## Development setup

You can run stow.sh from the source tree. `bin/stow.sh` finds the other files
from its own location.

1. Add `bin/` to your `PATH`, or make a symlink:

   ```bash
   ln -sf "$(pwd)/bin/stow.sh" ~/.local/bin/stow.sh
   ```

2. Install the git hooks:

   ```bash
   make hooks
   ```

The command installs two hooks:

| Hook | Function |
|------|----------|
| `commit-msg` | Makes sure that the commit message has the Conventional Commits format |
| `pre-commit` | Runs `make lint` and `make test`. If one of them fails, the hook stops the commit |

CI runs the same checks on each pull request.

To skip the pre-commit hook for an incomplete commit, use
`git commit --no-verify`. Do not do this on a branch that other persons use.

## Linting

```bash
make lint   # run shellcheck and show the shfmt diff
make fmt    # format the files with shfmt
```

`make lint` fails if shellcheck reports a defect, or if shfmt shows a diff.
`make fmt` corrects the format.

## Running tests

```bash
make test
# or
bats --verbose-run test/
```

The tests are in these files:

| File | Tests |
|------|-------|
| `test/args.bats` | The command-line arguments, `.stowrc`, the option sync |
| `test/conditions.bats` | Annotations, conditions, plugins |
| `test/dotfiles.bats` | The `--dotfiles` names |
| `test/filter.bats` | The filters: `.stowignore`, git, regex, glob |
| `test/fold.bats` | Directory folding, barriers, ignored files |
| `test/generate.bats` | The completion scripts and the man page |
| `test/integration.bats` | Full runs of `bin/stow.sh` |
| `test/list.bats` | The list action |
| `test/path.bats` | Path and directory helpers |
| `test/scan.bats` | The scan of a package directory |
| `test/stow.bats` | The stow and unstow operations |
| `test/version.bats` | The check of the Bash version |
| `test/xdg.bats` | The XDG barriers |

`test/helpers.bash` contains the functions that the test files share.

After each change, run `make test`. If a test fails, correct the cause before
you continue.

### Portability tests

The tests run with GNU, BSD and BusyBox tools.

- Do not use an option that only GNU tools have. Use the functions of
  `test/helpers.bash`.
- Run `make test-portable` after a change to the code that reads links. It runs the
  tests with `STOW_SH_PORTABLE=1`.
- With `STOW_SH_PORTABLE=1`, stow.sh reads each link alone and does not use
  `readlink -z`.

## Adding an option

A new option needs these four changes:

1. A `case` branch in `stow_sh::__parse_options` in `src/args.sh`.
2. An entry in the usage text in `src/args.sh`. The completion and the man page come
   from this text. The comment above `stow_sh::usage_text` gives the format.
3. A line in the first code block of `docs/usage.md`.
4. A class for `.stowrc`. Add the option to the `allowed` list in `test/args.bats`,
   or to `_STOW_SH_RC_REFUSED` in `src/args.sh`.

If the option takes a value, also add it to `_STOW_SH_VALUE_LONGS` or
`_STOW_SH_VALUE_SHORTS`. The sync tests in `test/args.bats` find what is missing.

## Project structure

```
bin/stow.sh          CLI entrypoint — sets STOW_ROOT, execs main.sh
src/
  main.sh            Orchestrator — scan → filter → fold → stow/unstow, or list
  args.sh            CLI and .stowrc parsing, usage text, path setup
  log.sh             Logging (color, debug levels, stderr, user reports)
  path.sh            Path and directory helpers
  filter.sh          Path filtering (stowignore / git / regex / glob)
  scan.sh            Package directory scanner (find -type f)
  fold.sh            Directory folding + target resolution
  resolve.sh         Package resolution: scan → filter → fold, cached
  stow.sh            Stow/unstow operations, conflict handling, auto-unfold
  list.sh            The list action (-L)
  generate.sh        Shell completion and man page
  xdg.sh             XDG fold barrier detection
  dotfiles.sh        --dotfiles name translation
  conditions.sh      Annotation parsing, condition evaluation, plugin loader
  version.sh         Version constant, check of the Bash version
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
                    parse_args (.stowrc, then command line) → setup_paths
                                          │
                    -L: list_packages, then exit
                                          │
                    compute_xdg_barriers
                                          │
                  two passes (pre-flight, then apply), each over
                  unstow, restow, stow — for each package:
                                load_stowignore
                                scan_package      (find -type f)
                                filter_candidates (stowignore + git + regex + glob)
                                fold_targets      (stow and restow only)
                                stow/unstow/restow_package
```

`version.sh` is the first module. It must stay valid in Bash 3.2, so that an old
Bash can print its message.

stow.sh does each run in two passes. The first pass is the pre-flight: it
changes nothing, and it finds the conflicts. The second pass makes the changes.

`AGENTS.md` gives the details of the pre-flight, directory folding, stale fold
points and portability.

### Module dependency graph

```
main.sh
  ├── version.sh    (no deps)
  ├── log.sh        (no deps)
  ├── path.sh       (no deps)
  ├── args.sh       (→ log.sh, → path.sh, → generate.sh)
  ├── conditions.sh (→ log.sh; loads conditions.d/*.sh + user plugins)
  ├── filter.sh     (→ log.sh, reads args.sh state)
  ├── scan.sh       (→ log.sh)
  ├── fold.sh       (→ log.sh, → path.sh, → args.sh)
  ├── xdg.sh        (→ log.sh, → path.sh, reads XDG_* env vars)
  ├── dotfiles.sh   (→ args.sh)
  ├── resolve.sh    (→ log.sh, → path.sh, → args.sh, → filter.sh, → scan.sh, → fold.sh,
  │                  → conditions.sh, → dotfiles.sh)
  ├── stow.sh       (→ log.sh, → args.sh, → path.sh, → conditions.sh, → dotfiles.sh, → fold.sh,
  │                  → filter.sh, → resolve.sh)
  ├── list.sh       (→ log.sh, → args.sh, → path.sh, → conditions.sh, → scan.sh, → resolve.sh,
  │                  → stow.sh)
  └── generate.sh   (→ args.sh, reads version.sh and xdg.sh)
```

### Naming conventions

- A function name starts with `stow_sh::`. The function `main` is the only
  exception.
- A condition function has the name `stow_sh::condition::<type>`.
- A state variable starts with `_stow_sh_`.
- In `src/`, read a state variable directly, or use its test function
  (`stow_sh::is_force`). Do not use `$(stow_sh::get_…)`, because a command
  substitution starts a new process.

## Commit convention

Write each commit message in the
[Conventional Commits](https://www.conventionalcommits.org/) format. The
`commit-msg` hook examines the message.

**Format**: `<type>[(<scope>)][!]: <description>`

**Types**: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, `revert`

**Scopes** (not mandatory): `stow`, `fold`, `filter`, `scan`, `args`, `log`, `xdg`, `conditions`

Use `!` before the colon for a change that is not compatible, for example
`refactor(stow)!: ...`.

**Examples**:
```
feat(fold): add XDG barrier support
fix: handle symlink-only subdirectories in completeness check
refactor(stow)!: rename internal link function
test(integration): add auto-unfold end-to-end tests
```

## Shell style

- **shellcheck:** the code must have no shellcheck findings. Run `make lint`. It
  also examines the bash completion script.
- **shfmt:** format the code with `make fmt`. `.editorconfig` holds the rules.
- **Indentation:** use 4 spaces.
- **Error mode:** each entry point sets `set -euo pipefail`.
- **Names:** see [Naming conventions](#naming-conventions).
- **Output:** write the reports for the user to stdout. Write log and debug
  lines to stderr.
- **Quotes:** always put variables in double quotes.

## Releasing

**Always use `make release` to make a release.** Do not edit `src/version.sh`
or `.cz.toml` manually, and do not make a version tag manually.

1. Make sure that the work tree is clean.
2. Run `make release`. The command installs the hooks, runs the lint and the
   tests, and then runs `cz bump`. `cz bump` sets the new version, writes
   `CHANGELOG.md`, makes the commit and makes the tag.
3. Push the commit and the tag:

   ```bash
   git push && git push --tags
   ```

The tag starts the release workflow.

GitHub Actions runs these workflows:

| Workflow | Starts on | Does |
|----------|-----------|------|
| `.github/workflows/ci.yml` | Each pull request, and each push to `main` | The jobs below |
| `.github/workflows/release.yml` | A `v*` tag | `make lint`, `make test`, then the release files |

`ci.yml` has these jobs:

| Job | Does |
|-----|------|
| `lint` | `make lint` |
| `test` | `make test` |
| `test-portable` | `make test-portable` |
| `test-bash44` | `make test` with Bash 4.4 and BusyBox tools |
| `test-macos` | `make test` on macOS, and the message of the old Bash |

The release workflow adds three files to the GitHub Release:

| File | Contents |
|------|----------|
| `stow.sh` | All of stow.sh in one executable file. Build it locally with `make bundle` |
| `stow.sh-<version>.tar.gz` | The source. Extract it, then run `make install` |
| `SHA256SUMS` | The checksums of the two files |

## Adding a condition plugin

1. Make a file in `conditions.d/`.
2. In the file, define a function with the name `stow_sh::condition::<type>`.
3. Make the function return 0 when the condition is true, and 1 when it is
   false.

```bash
# conditions.d/mycheck.sh
stow_sh::condition::mycheck() {
    local arg="${1:-}"    # the text after the dot: mycheck.foo gives "foo"
    # return 0 if the condition is true, 1 if it is false
}
```

The function gets the text after the dot as `$1`. For `##mycheck.value`, `$1`
is `value`. A condition without a dot gets no argument.

4. Add tests to `test/conditions.bats`.
5. Add the condition to the table of built-in conditions in
   `docs/conditions.md`.
