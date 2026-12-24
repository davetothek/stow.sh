# Directory folding

[← Documentation](README.md)

When a package has all the files of a directory, stow.sh makes one link for
the directory. That link is a fold point.

```
~/.config/nvim -> dotfiles/.config/nvim                     # folded (default)
~/.config/nvim/init.lua -> dotfiles/.config/nvim/init.lua   # --no-folding
```

A directory folds only if all of these are true:

- stow.sh stows each file in the directory. No filter removes a file.
- No file or directory below it has a `##` annotation.
- With `--dotfiles`, no name below it starts with `dot-`.
- No other package of the run needs the directory.
- The directory is not an XDG barrier.

`--no-folding` links each file independently.

## XDG fold barriers

Applications write files to the XDG directories. Thus these directories must
stay real directories.

stow.sh reads these variables: `XDG_CONFIG_HOME`, `XDG_DATA_HOME`,
`XDG_STATE_HOME`, `XDG_CACHE_HOME`, `XDG_BIN_HOME` and `XDG_RUNTIME_DIR`.

- A directory that one of the variables gives is a barrier. It never folds.
- The parents of a barrier never fold.
- The directories below a barrier can fold.

```
~/.config/                  # real directory (barrier)
~/.config/nvim -> dotfiles  # folded child
```

`--no-xdg` sets the barriers to off.

## Auto-unfold

Sometimes the target has a real directory where the package has a fold point.
An example is `~/.gnupg`, which contains your private keys.

stow.sh keeps your directory. It links each entry of the package into the
directory. A subdirectory that is not at the target can fold.

## Shared directories

Two packages can put files in the same directory.

- **In one run:** stow.sh does not fold a directory that more than one package
  of the run uses. The sequence of the packages is not important.
- **In a later run:** an earlier run can have a fold point there for a different
  package. stow.sh splits that fold point. It replaces the link with a real
  directory, and it links the files of the two packages into the directory.

```
# An earlier run folded ~/.config/app for the package "base".
$ stow.sh -S extra
+ stow extra (1 targets)
+ unfold ~/.config/app (shared fold point)
+ ~/.config/app/base.conf -> ../../dotfiles/base/.config/app/base.conf
+ ~/.config/app/extra.conf -> ../../dotfiles/extra/.config/app/extra.conf
```

The split is also correct below a symlink of yours, such as
`~/.config -> /elsewhere`. stow.sh keeps your symlink.

These are conflicts:

- The two packages contain the same file, and no
  [`--defer` or `--override`](usage.md#defer-and-override) regex matches it.
- The split would hide something that the other package supplies at the
  target, and you did not name that package in the run.

A run never changes what a package supplies at the target, if you did not name
that package. Thus stow.sh keeps the fold point and reports a conflict if the
folded directory contains one of these:

- an ignored file
- a symlink
- a file with a `##` condition that is false in this run
- a file that gets a different name in this run (`--dotfiles`, or a new `##`
  annotation)

`--override` and `--force` are the exceptions. `--override` replaces a matching
link of a package that you did not name. `--force` replaces each such link. The
two options do not split a fold point that stow.sh must keep.

To correct the conflict, name the two packages in one run. The rules for
[stale fold points](#stale-fold-points) then apply.

## Stale fold points

A fold point is safe only while each file in the directory must be at the
target. A fold point becomes stale when a filter starts to remove a file in
the directory:

- git starts to ignore the file
- a new `.stowignore` pattern matches the file

The usual cause is an application. The application writes a file through the
fold point, and the file goes into your repository.

On the next stow or restow, stow.sh does these steps:

1. It replaces the fold point with a real directory.
2. It moves the ignored file out of the package and into the target. The
   report line shows `evict`.
3. It links the other files of the directory.

```
# An earlier run folded ~/.config/app, and the app wrote local.conf through it.
$ stow.sh -S dotfiles
+ unfold ~/.config/app (stale fold point)
+ evict dotfiles/dot-config/app/local.conf -> ~/.config/app/local.conf
+ ~/.config/app/config.toml -> ../../dotfiles/dot-config/app/config.toml
```

Before the move, the file is in your repository, where `git clean -xdf` deletes
it. After the move, it is a local file in the location where the application
reads it.

stow.sh has these safety rules:

- **Only files that git does not track can move.** If a filter removes a
  tracked file, the cause is usually a filter for one run (`-I`, or a new
  `.stowignore` line). That is an error. stow.sh stops and changes nothing.
- **`--no-evict`** keeps the fold point. stow.sh gives a warning.
- **A package that is not in a git work tree** keeps the fold point. Without
  git, stow.sh cannot know which file is package content and which file is
  application data. stow.sh gives a warning.
- **A `##` file is always package content**, also when its condition is false.
  It never moves.
- **`--dry-run`** shows each unfold and each move.

### A directory that is fully ignored

A filter can remove all the files of a folded directory. stow.sh also finds
that fold point, because it examines the directories of the package.

### Unstow

- `-D` removes the fold point of a directory that is now ignored.
- `-D` removes the link to a file that is now ignored.
- `-D` moves no file. The files stay in the package, and a warning gives the
  directory.
- A filter for one run does not keep a link: `-D vim -I '*.bak'` also removes
  the links that match.

You do not need `mkdir -p` lines in a bootstrap script to prevent a fold.
