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
| [List of the state of each file](usage.md#list) (`-L`) | – | ✓ |
| Default options in `.stowrc` | ✓ | [✓](#default-options) |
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

## Default options

stow.sh reads default options from a [`.stowrc`](usage.md#default-options-stowrc)
file, as GNU Stow does. These are the differences:

- stow.sh reads the file only from the source directory. GNU Stow reads the files
  in the current directory and in your home directory.
- The file cannot hold `--force`, `--adopt`, `--dir` or an action.
- stow.sh does not expand variables in the file. It expands a `~` only at the start
  of the value of `--target`.
- A relative `--target` starts at the source directory.
- `--no-stowrc` tells stow.sh not to read the file.
- stow.sh never stows a `.stowrc` file at the top level of a package. To install the
  `~/.stowrc` file of GNU Stow, use the name `dot-stowrc` and `--dotfiles`.

If you need a feature that stow.sh does not have, use GNU Stow.
