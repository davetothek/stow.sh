# Compared to GNU Stow

[← Documentation](README.md)

Same model and core flags: `-S`/`-D`/`-R`, `-t`, `-d`, `--adopt`,
`--no-folding`, `--dotfiles`, directory folding, atomic conflict handling.

| | GNU Stow | stow.sh |
|---|:---:|:---:|
| Runtime | Perl | Bash 4.4+ |
| [`##` conditional files](conditions.md) | – | ✓ |
| [Git-aware filtering](ignoring.md#git-aware-filtering) (`-g`/`-G`) | – | ✓ |
| Per-package ignore file | `.stow-local-ignore` | [`.stowignore`](ignoring.md#stowignore) |
| Regex (`-i`) / glob (`-I`) ignores | regex only | ✓ |
| [XDG fold barriers](folding.md#xdg-fold-barriers) | – | ✓ |
| Splitting another package's folded directory | ✓ | [✓](folding.md#shared-directories) |
| [Stale fold point](folding.md#stale-fold-points) repair | – | ✓ |
| `-p`/`--compat` | ✓ | – |
| `.stow-global-ignore` | ✓ | – |
| `--defer` / `--override` | ✓ | – |

If you depend on a feature stow.sh lacks, use GNU Stow.
