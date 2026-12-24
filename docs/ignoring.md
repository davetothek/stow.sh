# Ignoring files

[← Documentation](README.md)

stow.sh has four filters. They operate in this sequence:

1. **`.stowignore`** in the package (always on)
2. **`.gitignore`** rules (`-g`)
3. **Regex** patterns (`-i`)
4. **Glob** patterns (`-I`)

If a filter removes a path, stow.sh does not stow that path.

## .stowignore

Put a file with the name `.stowignore` at the top level of the package.

- Write one glob pattern on each line.
- A line that starts with `#` is a comment.
- If a pattern matches a directory, stow.sh ignores all that is below it.
- stow.sh never stows the `.stowignore` file.
- stow.sh never stows a `.stowrc` file at the top level of a package. It stows a
  `.stowrc` file in a subdirectory. [`.stowrc`](usage.md#default-options-stowrc)
  holds default options of stow.sh.

The form of the pattern controls what it can match:

| Pattern | Matches |
|---------|---------|
| `*.bak`, `Makefile` (no `/`) | A file or a directory with that name, at each depth |
| `/build`, `/*.md` (a `/` at the start only) | An entry at the top level of the package |
| `src/lib`, `/src/lib` | That path from the top level of the package |

```
# .stowignore
AGENTS.md
.github
*.baseline
bootstrap
```

## Git-aware filtering

The git filter is on by default when the source directory, or the current
directory, is in a git repository. `-g` sets it to on. `-G` sets it to off.

When the filter is on:

- stow.sh skips each file that git ignores.
- stow.sh obeys negation patterns (`!pattern`).
- stow.sh never stows the `.git/` directory.
- stow.sh never stows the `.gitignore` file at the top level of the package.
  That file controls the filter, and you do not want it as `~/.gitignore`.

A `.gitignore` file in a subdirectory is package content, and stow.sh stows it.
If that file ignores a file in its directory, the directory cannot fold. A fold
point would show the ignored file at the target.

To install a global gitignore file, use `~/.config/git/ignore`. Git reads that
file by default. With `--dotfiles`, you can also give the file the name
`dot-gitignore`.

## -i and -I

Use these options for one run only.

- `-i REGEX` skips each path that matches the regex.
- `-I GLOB` skips each path that matches the glob.

stow.sh compares the pattern with the path from the top level of the package.
Each option takes one pattern. Use the option again for each more pattern.
