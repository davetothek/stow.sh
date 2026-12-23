# Directory folding

[← Documentation](README.md)

stow.sh links a whole directory when it can, instead of every file in it:

```
~/.config/nvim -> dotfiles/.config/nvim                     # folded (default)
~/.config/nvim/init.lua -> dotfiles/.config/nvim/init.lua   # --no-folding
```

A directory folds only if every file in it is stowed, no descendant carries a
`##` annotation, and it is not an XDG barrier.

## XDG fold barriers

Directories named by `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_STATE_HOME`,
`XDG_CACHE_HOME`, `XDG_BIN_HOME` and `XDG_RUNTIME_DIR` (and their ancestors)
stay real directories, since other applications write there. Their children
can still fold:

```
~/.config/                  # real directory (barrier)
~/.config/nvim -> dotfiles  # folded child
```

Disable with `--no-xdg`.

## Auto-unfold

If a fold point meets an existing real directory at the target (say `~/.gnupg`
with your private keys), stow.sh links the package's entries into it
individually. Subdirectories missing at the target still fold.

## Shared directories

Packages can share a directory. Packages of one run fold only what no other
package of that run needs, in any order. When an earlier run folded the
directory for another package, it is split: a real directory takes its place,
and the files of both packages are linked there.

```
# An earlier run folded ~/.config/app for the package "base".
$ stow.sh -S extra
+ stow extra (1 targets)
+ unfold ~/.config/app (shared fold point)
+ ~/.config/app/base.conf -> ../../dotfiles/base/.config/app/base.conf
+ ~/.config/app/extra.conf -> ../../dotfiles/extra/.config/app/extra.conf
```

A file that both packages ship is still a conflict. A run also never changes what
a package it does not name serves at the target, so a folded directory stays, and
is a conflict, if the split would hide something in it: an ignored file, a
symlink, a file whose `##` condition fails in this run, or a file that gets
another name in this run (`--dotfiles`, a new `##` annotation). Name both packages in
one run then, and the rules for [stale fold points](#stale-fold-points) apply.

## Stale fold points

A fold is only safe while every file in the directory belongs at the target.
When a file becomes filtered (newly gitignored, or a new `.stowignore`
pattern), the next stow or restow unfolds the directory and moves that file out
of the package:

```
# An earlier run folded ~/.config/app, and the app wrote local.conf through it.
$ stow.sh -S dotfiles
+ unfold ~/.config/app (stale fold point)
+ evict dotfiles/dot-config/app/local.conf -> ~/.config/app/local.conf
+ ~/.config/app/config.toml -> ../../dotfiles/dot-config/app/config.toml
```

Through the fold the app wrote into your repository, where `git clean -xdf`
would delete it. After the eviction it is a plain local file where the app
expects it. Safeguards:

- **Only untracked files move.** A tracked file being filtered suggests a
  one-off filter (`-I`, a new `.stowignore` line); that is an error, and the
  run aborts with zero changes.
- **`--no-evict`** keeps the fold point and warns.
- **Outside a git work tree** nothing is evicted (package content and app state
  are indistinguishable); the fold point stays, with a warning.

A fold whose *entire* directory became ignored is found too, by a sweep of the
package's directories. `-D` removes such a fold too, and the link of a file that
became ignored. A one-off filter therefore protects nothing from `-D`:
`-D vim -I '*.bak'` removes the links that match as well. An unstow moves nothing,
so the files stay in the package, and a warning names the directory. A `##` file is package
content whether or not its condition passes, so it never moves. `--dry-run`
shows every unfold and move. This makes
`mkdir -p` lines in bootstrap scripts, there only to stop a directory folding,
unnecessary.
