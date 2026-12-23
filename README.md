<table>
<tr>
<td width="120">
<img src="assets/logo.png" alt="stow.sh logo" width="100">
</td>
<td>

# stow.sh

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://github.com/davetothek/stow.sh/blob/main/LICENSE)

[GNU Stow](https://www.gnu.org/software/stow/) rewritten in pure Bash, with extras for dotfiles: conditional files, git-aware filtering, per-package ignore files, and XDG-aware directory folding.

</td>
</tr>
</table>

<!--toc:start-->
- [What it does](#what-it-does)
- [Install](#install)
- [Quick start](#quick-start)
- [Features](#features)
- [Documentation](#documentation)
- [Contributing](#contributing)
- [License](#license)
- [Acknowledgements](#acknowledgements)
<!--toc:end-->

## What it does

Keep your dotfiles in one directory (usually a git repo); stow.sh symlinks them
into your home directory, and removes the links again when asked.

```
$ tree -a ~/dotfiles               $ stow.sh -t ~ -d ~/dotfiles bash
~/dotfiles                         + ~/.bashrc       -> dotfiles/bash/.bashrc
└── bash                           + ~/.bash_profile -> dotfiles/bash/.bash_profile
    ├── .bashrc
    └── .bash_profile
```

Each top-level directory (`bash` above) is a **package** you stow or unstow on
its own. When the source directory has no subdirectories, the source itself is
the package.

## Install

| Method | Command |
|--------|---------|
| Single file | `curl -fsSLO https://github.com/davetothek/stow.sh/releases/latest/download/stow.sh && chmod +x stow.sh` |
| mise | `mise use -g "github:davetothek/stow.sh"` |
| From source | `git clone https://github.com/davetothek/stow.sh.git && cd stow.sh && make install` |

Requires Bash 4.4+, GNU coreutils and GNU findutils; git for git-aware
filtering. The single file is every module in one script: check it against the
release's `SHA256SUMS`. From source, `make install` goes to `~/.local`
(`/usr/local` as root), and `make uninstall` removes it.

## Quick start

```bash
cd ~/dotfiles
stow.sh              # stow every package into the parent directory
stow.sh -S vim       # stow one package
stow.sh vim bash     # stow several packages
stow.sh -D vim       # unstow it
stow.sh -R vim       # restow: unstow + stow, after changing the package
stow.sh -n -v        # dry-run: show what would happen
```

Each change is one line on stdout: `+` created, `-` removed, `~` skipped, `?`
would happen. Runs are **all-or-nothing**: conflicts are checked first, and a
run with a conflict changes nothing.

## Features

- **[Conditional files](docs/conditions.md)** — `.bashrc##shell.bash` is linked
  as `.bashrc` only when the shell is bash. Conditions cover the OS, shell,
  installed programs, containers, WSL and laptop/desktop, and you can add your
  own.
- **[Ignoring files](docs/ignoring.md)** — a per-package `.stowignore`, your
  `.gitignore` rules (on by default in a git repo), and one-off `-i` regex and
  `-I` glob patterns.
- **[Directory folding](docs/folding.md)** — a whole directory becomes one
  symlink when the package owns everything in it. XDG directories such as
  `~/.config` stay real, packages can share a directory, and a fold that a
  newly ignored file makes unsafe is taken apart on the next run.
- **[Dotfiles mode](docs/dotfiles.md)** — `--dotfiles` keeps `dot-bashrc`
  visible in the repo and links it as `.bashrc`.
- **[Safe by default](docs/usage.md#conflicts)** — nothing of yours is
  overwritten without `--force` or `--adopt`, and `-n` previews every change.

It keeps the model and core flags of GNU Stow. See
[what differs](docs/gnu-stow.md).

## Documentation

The full guide is in [docs/](docs/README.md): every option, the ignore rules,
conditions, folding and the comparison with GNU Stow. `stow.sh --help` prints
the option list.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, architecture, tests and
commit conventions.

## License

MIT

## Acknowledgements

- [GNU Stow](https://www.gnu.org/software/stow/) — the original symlink farm
  manager this project reimplements.
- [yadm](https://yadm.io/) — its `##` alternate files inspired stow.sh's
  conditional dotfiles.
