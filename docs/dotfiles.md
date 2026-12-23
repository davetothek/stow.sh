# Dotfiles mode

[← Documentation](README.md)

With `--dotfiles`, you can keep your dotfiles in the repository with names that
are not hidden. Give each name the prefix `dot-`. stow.sh links the prefix as
`.`. GNU Stow has the same option.

```
~/dotfiles/dot-bashrc              →  ~/.bashrc
~/dotfiles/dot-config/nvim/        →  ~/.config/nvim     (folded)
~/dotfiles/dot-config/dot-foo      →  ~/.config/.foo
```

- stow.sh changes the prefix in each part of the path.
- Only the name of the link changes. The files in the package keep their
  `dot-` names.
- You can use the prefix together with [conditions](conditions.md):
  `dot-foo##os.linux` becomes `.foo` on Linux.
- `dot-config` becomes `.config`, which is an
  [XDG barrier](folding.md#xdg-fold-barriers). Thus `.config` stays a real
  directory.
- A directory that contains a `dot-` entry does not fold. stow.sh links each
  entry independently, so that each link gets the correct name.
