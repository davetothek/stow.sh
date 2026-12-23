# Ignoring files

[← Documentation](README.md)

Four filters run in order; a path dropped by any of them is not stowed:

1. **`.stowignore`** in the package (always on)
2. **`.gitignore`** rules (`-g`)
3. **Regex** patterns (`-i`)
4. **Glob** patterns (`-I`)

### .stowignore

One glob per line; lines starting with `#` are comments. The file itself is never stowed. A
pattern that matches a directory excludes everything below it. The shape of the
pattern decides what it can match:

| Pattern | Matches |
|---------|---------|
| `*.bak`, `Makefile` (no `/`) | any file or directory of that name, at any depth |
| `/build`, `/*.md` (leading `/` only) | an entry at the package root |
| `src/lib`, `/src/lib` | that path from the package root |

```
# .stowignore
AGENTS.md
.github
*.baseline
bootstrap
```

### Git-aware filtering

On by default inside a git repository. Git-ignored files are skipped,
negation patterns included. Never stowed:

- `.git/`
- the **package-root** `.gitignore` — it configures the filter, and nobody
  wants it as `~/.gitignore`

A **nested** `.gitignore` is content and deploys normally. If it ignores
anything beside it, that directory can't fold (the symlink would expose the
ignored files).

To deploy a global gitignore, use `~/.config/git/ignore` (git's XDG default),
or `dot-gitignore` under `--dotfiles`.
