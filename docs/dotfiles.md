# Dotfiles mode

[← Documentation](README.md)

`--dotfiles` (GNU Stow compatible) lets dotfiles live **un-hidden** in the repo:
each path component starting with `dot-` is linked as `.`.

```
~/dotfiles/dot-bashrc              →  ~/.bashrc
~/dotfiles/dot-config/nvim/        →  ~/.config/nvim     (folded)
~/dotfiles/dot-config/dot-foo      →  ~/.config/.foo
```

- Only link names change; the package keeps its `dot-` names.
- Composes with [conditions](conditions.md): `dot-foo##os.linux` → `.foo` on Linux.
- `dot-config` maps to the `.config` [XDG barrier](folding.md#xdg-fold-barriers), so it stays a real directory.
- A directory that *contains* a `dot-` entry never folds; its children are
  linked individually so the names translate.
