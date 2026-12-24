# Compared to GNU Stow

[← Documentation](README.md)

stow.sh uses the same model as GNU Stow, and these are the same:

- the flags `-S`, `-D`, `-R`, `-t`, `-d`, `--adopt`, `--no-folding` and
  `--dotfiles`
- directory folding
- a run is all or nothing: a conflict stops the run before a change

The table shows the differences.

| | GNU Stow | stow.sh |
|---|:---:|:---:|
| Runtime | Perl | Bash 4.4+ |
| [`##` conditional files](conditions.md) | – | ✓ |
| [Git-aware filtering](ignoring.md#git-aware-filtering) (`-g`/`-G`) | – | ✓ |
| Ignore file for each package | `.stow-local-ignore` | [`.stowignore`](ignoring.md#stowignore) |
| Ignore patterns: regex (`-i`) and glob (`-I`) | regex only | ✓ |
| [XDG fold barriers](folding.md#xdg-fold-barriers) | – | ✓ |
| Split of a directory that a different package folded | ✓ | [✓](folding.md#shared-directories) |
| [`--defer` / `--override`](usage.md#defer-and-override) | ✓ | ✓ |
| Repair of a [stale fold point](folding.md#stale-fold-points) | – | ✓ |
| `-p`/`--compat` | ✓ | – |
| `.stow-global-ignore` | ✓ | – |

## Defer and override

`--defer` and `--override` have the same purpose as in GNU Stow. These are the
differences:

- The regex is a bash regex, not a Perl regex.
- stow.sh splits a folded directory first. Then the options apply to each file.
- A fold point that stow.sh cannot split stays a conflict.
- A path below a file link of another package stays a conflict.
- stow.sh must know that the link belongs to a package. A package at a deeper
  level of the source directory must be in the run.
- In one run, the options follow the run order: restow actions, then stow actions.
- stow.sh prints a `~ skip` line for each path that it defers.
- A link of another package that goes to a deleted file also needs an option.
- stow.sh reads no `.stowrc` file. Give the options in each run.

If you need a feature that stow.sh does not have, use GNU Stow.
