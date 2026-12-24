# Usage

[← Documentation](README.md)

```
stow.sh [OPTIONS] [PACKAGE ...]

Actions:
  -S, --stow PACKAGE ...      Create symlinks
  -D, --delete PACKAGE ...    Remove symlinks
  -R, --restow PACKAGE ...    Remove, then re-create symlinks
  -L, --list [PACKAGE ...]    Show the state of each file; change nothing

Directories:
  -d, --dir DIR, --dir=DIR    Source directory (default: .)
  -t, --target DIR, --target=DIR
                              Target directory (default: parent of source);
                              not the source or a package, nor inside one
  --no-stowrc                 Do not read the .stowrc file of the source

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
  --defer REGEX               Keep the link of another package (repeatable)
  --override REGEX            Replace the link of another package (repeatable)

Output:
  -v, --verbose               More detail (repeatable: -vvv)
  --verbose=N                 Set the verbosity level
  -n, --no, --dry-run         Preview without changing anything
  --color=WHEN                auto | always | never
  -h, --help / --version
  --completion SHELL          Print a completion script: bash, zsh or fish
  --man                       Print the man page
```

## Option rules

- You can combine short flags: `-vn` is the same as `-v -n`.
- A short option takes its value as the next word, or attached to the flag:
  `-t ~` or `-t/path`.
- `-i` and `-I` take one pattern each. Use the option again for each more
  pattern: `-i a -i b`.
- `--defer` and `--override` also take one regex each. You can write the regex as
  the next word or after `=`: `--defer=REGEX`.
- A regex that is not correct is an error.

## Default options (.stowrc)

A `.stowrc` file holds the options that stow.sh uses in each run. Put it in the
source directory. This is an example:

```
# ~/dotfiles/.stowrc
--target ~
--dotfiles
--ignore-glob *.md
--defer=\.config/app
```

stow.sh reads the file only from the source directory. That is the directory of
`-d`, or the current directory. It reads no `.stowrc` file from your home
directory or from a package.

These rules apply to the file:

- Each line holds one option: `--option`, `--option=VALUE` or `--option VALUE`.
- You can also use the short options: `-t ~`.
- stow.sh ignores empty lines and lines that start with `#`.
- stow.sh ignores spaces at the start and at the end of a line.
- The value is the rest of the line. Do not use quotes.
- stow.sh does not expand variables, commands or patterns in the file.
- In the value of `--target`, a `~` at the start is your home directory. `~user` is
  not a home directory.
- A relative `--target` starts at the source directory, not at the current directory.
- An option that is not correct is an error. The message gives the file and the line.

stow.sh applies the options of the file first, then the options of the command line:

- For an option with one value, the command line wins. Examples are `--target` and
  `--color`.
- The command line also wins for these pairs: `--git` and `--no-git`, `--evict` and
  `--no-evict`.
- `-i`, `-I`, `--defer` and `--override` add their patterns to the patterns of the
  file.
- `-v` raises the level of the file. `--verbose=N` replaces it.
- Some options have no opposite option: `--dotfiles`, `--no-folding`, `--no-xdg` and
  `-n`. The command line cannot stop them.
- If `--defer` in the file and `--override` on the command line match one path,
  `--defer` applies.

Use `--no-stowrc` to run stow.sh without the file. You must then type each option
that you need.

The file cannot hold these options:

- an action or a package: `-S`, `-D`, `-R`, `-L`
- `-d`, because the source directory gives the location of the file
- `-f` and `--adopt`, because they replace or move your files
- `--no-stowrc`, `--help`, `--version`, `--completion` and `--man`

`--help`, `--version`, `--completion` and `--man` do not read the file.

The file can come with a repository of another person. Its `--target` sets the
location of the links. Use `-n -v` before the first run. `-v` shows the options of the
file, and `-n` shows the path of each link.

stow.sh never stows this file, also when the source directory is the package. A
`.stowrc` file in a different package is package content, and stow.sh stows it.

A control character in the file is an error. A TAB is permitted.

## Man page

`man stow.sh` shows the options, the exit status and the files, if you installed
stow.sh with `make install`.

`stow.sh --man` prints the page as roff. This command shows it without an
installation:

```bash
stow.sh --man | man -l -
```

The `man` of macOS and BSD can have no `-l -`. Use `stow.sh --man | mandoc | less`
there.

## Shell completion

`stow.sh --completion SHELL` prints a completion script for bash, zsh or fish. The
[README](../README.md#shell-completion) tells you how to install it.

The script completes these words:

- the options
- directories, after `-d` and `-t`
- the words that `--color` and `--completion` accept
- package names, for all other words

These rules apply to the package names:

- stow.sh reads them from the source directory. That is the directory of `-d`, or
  the current directory.
- With `--dotfiles`, also in [`.stowrc`](#default-options-stowrc), the directories
  whose names start with `dot-` are not packages.
- Write `-d` before the package name. The script does not read the words after the
  cursor.
- If the word has a `/`, the script completes the directories one level down:
  `tools/vim`.
- The script completes a hidden directory only if you type the `.` first.
- The script does not evaluate the value of `-d`. If the value has a variable or a
  command, the script finds no package. A `~` at the start is correct.
- In bash, the script also finds no package if the value of `-d` has quotes or
  backslashes.

The script completes nothing after an option that takes a pattern.

## Packages

A package is a directory in the source directory. You stow and unstow each
package independently.

Usually, a package is at the top level of the source directory. You can also
name a directory at a deeper level: `stow.sh tools/vim`. If you give no package,
stow.sh finds only the packages at the top level.

If the source directory has no subdirectories, the source directory is the
package.

## Actions

An action flag (`-S`, `-D`, `-R` or `-L`) applies to the packages that come after it.

| Command | Result |
|---------|--------|
| `stow.sh vim bash` | Stows `vim` and `bash` |
| `stow.sh vim -D bash` | Stows `vim`, unstows `bash` |
| `stow.sh -D -v vim` | Unstows `vim` |
| `stow.sh -D` | Unstows all packages |
| `stow.sh -L vim` | Lists the state of each file of `vim` |
| `stow.sh -L` | Lists all packages |

- stow.sh stows the packages that come before the first action flag.
- If you give no package, the last action applies to all packages. The default
  action is stow.
- An action flag that has no package is an error if you also give other
  packages. An example is `stow.sh vim -D`.
- In one run, stow.sh does the unstow actions first, then the restow actions,
  then the stow actions. The sequence on the command line is not important.
- If you name one package for `-D` and also for `-R` or `-S`, stow.sh unstows
  that package after the restow actions.
- You cannot use `-L` with a different action, or with a package before it.

## Unstow

`-D` removes only the links that belong to the package. GNU Stow does the same.

Sometimes a path holds something that is not a link of the package:

- a file or a directory of yours
- a link that goes to a different location

stow.sh does not change that path. It prints a `~ skip` line with the path, and
it continues.

## List

`-L` shows what is at the link path of each file in a package. It changes
nothing.

```
$ stow.sh -t ~ -d ~/dotfiles -L zsh nvim
folded	zsh	/home/u/.config/zsh/.zshrc	via /home/u/.config/zsh
other	zsh	/home/u/.local/bin/tool	package extra
skipped	zsh	/home/u/.zlogin	condition false: .zlogin##os.darwin
blocked	zsh	/home/u/.zprofile	file
missing	zsh	/home/u/.zshenv
linked	nvim	/home/u/.config/nvim/init.lua
```

stow.sh prints one record on each line. A TAB separates the fields: the state,
the package, the link path, and usually a detail.

| State | Meaning |
|-------|---------|
| `linked` | The link path is a symlink to the file |
| `folded` | A symlink to a directory above the link path gives the file |
| `missing` | Nothing is at the link path. A stow can still find a conflict if a symlink of yours is in the path |
| `stale` | The path has a link of this package, but a stow with these options does not make it. `-R` repairs it. |
| `other` | The path has a link of a different package |
| `blocked` | Something that stow.sh did not make is at the path, or a stow cannot make a link there |
| `skipped` | A condition is not true, and the file is not at the target |
| `ignored` | A filter removes the file, but the file is at the target |

- Give the options that you use for the stow: `-d`, `-t`, `--dotfiles` and the
  filter options. They change the result. stow.sh also reads
  [`.stowrc`](#default-options-stowrc) for a list.
- The options for folding and for conflicts have no effect on a list.
- A list does not find all conflicts. Use `-n` to examine a stow before you do it.
- stow.sh prints no record for an ignored file that is not at the target.
- If a path has a control character, stow.sh prints the path with shell quotes.
  Thus a record is always one line.
- The exit status is 0 if the list is complete. The states do not change it.

This command shows only the paths that need your attention:

```bash
stow.sh -L | grep -v -e '^linked' -e '^folded'
```

## Reports

stow.sh writes one line to stdout for each change.

| Symbol | Meaning |
|--------|---------|
| `+` | stow.sh made a change: a link, an unfold, a move, an adopt, an override or a forced replacement |
| `-` | stow.sh removed a link |
| `~` | stow.sh skipped a path: a condition is not true, `--defer` kept the link of another package, or `-D` found no link of the package |
| `?` | A dry run: stow.sh would make this change |

`-n` prints all the changes with `?` and changes nothing. Log lines and error
messages go to stderr.

## Conflicts

A run is all or nothing. Before stow.sh changes a file, it examines the full
run for conflicts. If it finds a conflict, it stops and changes nothing.

| Conflict | What you can do |
|----------|-----------------|
| A file, or a symlink that stow.sh did not make, is at the link path | `--force` replaces it. `--adopt` moves the file into the package. |
| A link of a different package is at the link path | Use [`--defer` or `--override`](#defer-and-override). `--force` also replaces the link. |
| Two packages of the run go to one link path | Use [`--defer` or `--override`](#defer-and-override), or remove one source |
| Two `##` variants of one package are true at the same time | Change the conditions |
| A different package folded the directory, and stow.sh cannot [split](folding.md#shared-directories) the fold point | Stow the two packages in one run |
| A parent of the link path is a file | Remove or rename the file |
| You cannot write to a directory | Change the permissions |
| The link path is in the source directory or in a package | Use a different target directory |

`--force` and `--adopt` never remove a real directory.

## Defer and override

Two packages can contain the same path. Usually, that is a conflict. These
options tell stow.sh which package gets the path:

- `--defer REGEX` keeps the link of the other package. stow.sh skips the path.
- `--override REGEX` replaces the link of the other package.

```
$ stow.sh -t ~ -d ~/dotfiles bash
+ stow bash (1 targets)
+ ~/.bashrc -> dotfiles/bash/.bashrc
$ stow.sh -t ~ -d ~/dotfiles --override='\.bashrc' work
+ stow work (2 targets)
+ override ~/.bashrc (link of package bash)
+ ~/.bashrc -> dotfiles/work/.bashrc
+ ~/.vimrc -> dotfiles/work/.vimrc
$ stow.sh -t ~ -d ~/dotfiles -R --defer='\.bash' bash
+ restow bash (1 targets)
~ skip ~/.bashrc (not a link of bash)
~ skip ~/.bashrc (deferred to package work)
```

These rules apply to the regex:

- It is a bash regex (POSIX extended).
- stow.sh compares it with the link path below the target directory. An example
  is `.config/app/rc`.
- The link path has no `##` annotation. With `--dotfiles`, it has the name
  `.bashrc`, not `dot-bashrc`.
- The regex must match from the start of the link path. `--defer=bin` matches
  `bin/tool` and `binary`, but not `usr/bin`.
- If the two options match a path, `--defer` applies.
- The two options apply before `--force`.

The two options also apply to packages in one run. With `--defer`, the first
package keeps the path. With `--override`, the last package gets the path.
stow.sh does the restow actions before the stow actions.

If the other package folded the directory, stow.sh
[splits](folding.md#shared-directories) the fold point first. Then the options
apply to each file that the two packages contain.

The two options do not change these paths. They stay conflicts:

- a file, a directory or a symlink of yours
- a fold point that stow.sh cannot split
- a path below a file link of another package
- a path that has links of other packages below it
- two `##` variants of one package that are true at the same time

stow.sh must know that the link belongs to a package. It knows this for each
package in the run and for each package at the top level of the source directory.
A hidden directory, or a package at a deeper level, must be in the run.

stow.sh does not record the options. Put an option that you need in each run in
[`.stowrc`](#default-options-stowrc). Without it, these results apply to the next
runs:

- `-R` of the package that lost the path is a conflict. Give one of the options
  again.
- `-R` of the package that has the path needs no option.
- `-D` of the package that has the path removes the link. It does not put back
  the link of the other package. Stow the other package again to get its link.
