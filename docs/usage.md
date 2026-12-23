# Usage

[← Documentation](README.md)

```
stow.sh [OPTIONS] [PACKAGE ...]

Actions:
  -S, --stow PACKAGE ...      Create symlinks
  -D, --delete PACKAGE ...    Remove symlinks
  -R, --restow PACKAGE ...    Remove, then re-create symlinks

Directories:
  -d, --dir DIR, --dir=DIR    Source directory (default: .)
  -t, --target DIR, --target=DIR
                              Target directory (default: parent of source);
                              not the source or a package, nor inside one

Filtering:
  -g, --git / -G, --no-git    Honour .gitignore (default: on inside a git repo)
  -i, --ignore REGEX          Skip paths matching a regex (repeatable)
  -I, --ignore-glob GLOB      Skip paths matching a glob (repeatable)

Folding & naming:
  --no-folding                Link every file individually
  --no-xdg                    Don't treat XDG directories as fold barriers
  --dotfiles                  Link dot-foo as .foo

Conflicts:
  -f, --force                 Overwrite conflicting files and symlinks
  --adopt                     Move existing target files into the package
  --evict / --no-evict        Move filtered files out of a stale fold (default) / keep it

Output:
  -v, --verbose               More detail (repeatable: -vvv)
  --verbose=N                 Set the verbosity level
  -n, --no, --dry-run         Preview without changing anything
  --color=WHEN                auto | always | never
  -h, --help / --version
```

- Short flags combine (`-vn`), and a short option takes its value as the next
  word or attached (`-t ~`, `-t/path`).
- `-i` and `-I` take one pattern each; repeat the option for more. An invalid
  `-i` regex is an error.
- A package that holds a file with a newline in its path is an error.

## Packages and actions

Each top-level directory of the source is a package. When the source has no
subdirectories, the source itself is the package.

An action applies to the packages that follow it: `vim -D bash` stows `vim` and
unstows `bash`. Packages before any action are stowed. With no package at all,
the last action (default stow) covers every package.

`-D` removes only the package's own links, like GNU Stow. A path where the
package holds no link (your file or directory, or a link that leads elsewhere)
stays, and a `~ skip` line names it.

## Reports

Every change is reported on stdout:

| Symbol | Meaning |
|--------|---------|
| `+` | created (link, unfold, evict, adopt, force) |
| `-` | removed |
| `~` | skipped (conditions not met, or a path `-D` leaves alone) |
| `?` | would happen (dry-run) |

`-n` prints the same lines with `?` and changes nothing. Logs and errors go to
stderr.

## Conflicts

Runs are **all-or-nothing**: conflicts are checked up front, and if any are
found nothing is changed. Conflicts include:

- an existing file or foreign symlink at a link path (`--force` overwrites it,
  `--adopt` moves a file into the package; neither removes a real directory)
- two sources for one link path, from two packages or two true `##` variants
- another package's folded directory that cannot be
  [split](folding.md#shared-directories)
- a parent that is not a directory, or a directory without write permission
- a link path inside the source directory or a package
