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

## Option rules

- You can combine short flags: `-vn` is the same as `-v -n`.
- A short option takes its value as the next word, or attached to the flag:
  `-t ~` or `-t/path`.
- `-i` and `-I` take one pattern each. Use the option again for each more
  pattern: `-i a -i b`.
- A regex that is not correct is an error.

## Packages

A package is a directory in the source directory. You stow and unstow each
package independently.

Usually, a package is at the top level of the source directory. You can also
name a directory at a deeper level: `stow.sh tools/vim`. If you give no package,
stow.sh finds only the packages at the top level.

If the source directory has no subdirectories, the source directory is the
package.

## Actions

An action flag (`-S`, `-D` or `-R`) applies to the packages that come after it.

| Command | Result |
|---------|--------|
| `stow.sh vim bash` | Stows `vim` and `bash` |
| `stow.sh vim -D bash` | Stows `vim`, unstows `bash` |
| `stow.sh -D -v vim` | Unstows `vim` |
| `stow.sh -D` | Unstows all packages |

- stow.sh stows the packages that come before the first action flag.
- If you give no package, the last action applies to all packages. The default
  action is stow.
- An action flag that has no package is an error if you also give other
  packages. An example is `stow.sh vim -D`.
- In one run, stow.sh does the unstow actions first, then the restow actions,
  then the stow actions. The sequence on the command line is not important.
- If you name one package for `-D` and also for `-R` or `-S`, stow.sh unstows
  that package after the restow actions.

## Unstow

`-D` removes only the links that belong to the package. GNU Stow does the same.

Sometimes a path holds something that is not a link of the package:

- a file or a directory of yours
- a link that goes to a different location

stow.sh does not change that path. It prints a `~ skip` line with the path, and
it continues.

## Reports

stow.sh writes one line to stdout for each change.

| Symbol | Meaning |
|--------|---------|
| `+` | stow.sh made a change: a link, an unfold, a move, an adopt or a forced replacement |
| `-` | stow.sh removed a link |
| `~` | stow.sh skipped a path: a condition is not true, or `-D` found no link of the package |
| `?` | A dry run: stow.sh would make this change |

`-n` prints all the changes with `?` and changes nothing. Log lines and error
messages go to stderr.

## Conflicts

A run is all or nothing. Before stow.sh changes a file, it examines the full
run for conflicts. If it finds a conflict, it stops and changes nothing.

| Conflict | What you can do |
|----------|-----------------|
| A file, or a symlink that stow.sh did not make, is at the link path | `--force` replaces it. `--adopt` moves the file into the package. |
| Two sources go to one link path: two packages, or two `##` variants that are true at the same time | Remove one source, or change the conditions |
| A different package folded the directory, and stow.sh cannot [split](folding.md#shared-directories) the fold point | Stow the two packages in one run |
| A parent of the link path is a file | Remove or rename the file |
| You cannot write to a directory | Change the permissions |
| The link path is in the source directory or in a package | Use a different target directory |

`--force` and `--adopt` never remove a real directory.
