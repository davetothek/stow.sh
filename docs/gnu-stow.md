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
| Repair of a [stale fold point](folding.md#stale-fold-points) | – | ✓ |
| `-p`/`--compat` | ✓ | – |
| `.stow-global-ignore` | ✓ | – |
| `--defer` / `--override` | ✓ | – |

If you need a feature that stow.sh does not have, use GNU Stow.
