<table>
<tr>
<td width="120">
<img src="assets/logo.png" alt="stow.sh logo" width="100">
</td>
<td>

# stow.sh

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://github.com/davetothek/stow.sh/blob/main/LICENSE)

stow.sh is [GNU Stow](https://www.gnu.org/software/stow/) in Bash, with more functions for dotfiles. It adds conditional files, a git filter, an ignore file for each package, and directory folding that knows the XDG directories.

</td>
</tr>
</table>

<!--toc:start-->
- [What it does](#what-it-does)
- [Install](#install)
  - [Shell completion](#shell-completion)
  - [Man page](#man-page)
  - [Build files](#build-files)
- [Quick start](#quick-start)
- [Features](#features)
- [Documentation](#documentation)
- [Contributing](#contributing)
- [License](#license)
- [Acknowledgements](#acknowledgements)
<!--toc:end-->

## What it does

Keep your dotfiles in one directory. A git repository is the usual location.
stow.sh makes symlinks to them in your home directory. It can also remove the
links.

```
$ tree -a ~/dotfiles               $ stow.sh -t ~ -d ~/dotfiles bash
~/dotfiles                         + stow bash (2 targets)
└── bash                           + ~/.bash_profile -> dotfiles/bash/.bash_profile
    ├── .bash_profile              + ~/.bashrc -> dotfiles/bash/.bashrc
    └── .bashrc
```

Each directory at the top level is a **package**. In the example, `bash` is a
package. You stow and unstow each package independently. If the source
directory has no subdirectories, the source directory is the package.

## Install

| Method | Command |
|--------|---------|
| Single file | `curl -fsSLO https://github.com/davetothek/stow.sh/releases/latest/download/stow.sh && chmod +x stow.sh` |
| mise | `mise use -g "github:davetothek/stow.sh"` |
| From source | `git clone https://github.com/davetothek/stow.sh.git && cd stow.sh && make install` |

- **Requirements:** Bash 4.4 or later. No GNU tools are necessary. The git
  filter also needs git.
- **macOS:** the Bash of macOS is too old. Install a new version with
  `brew install bash`.
- **FreeBSD:** the Makefile needs GNU make. Use `gmake install` to install from
  source.
- **Single file:** the file contains all the modules. Compare it with the
  `SHA256SUMS` file of the release.
- **From source:** `make install` installs to `~/.local`. As root, it installs
  to `/usr/local`. `make uninstall` removes the installation.

### Shell completion

stow.sh completes its options, directories and package names in bash, zsh and
fish. `make install` installs the completion scripts.

- **bash:** the bash-completion package loads the script. Without that package,
  add `source <(stow.sh --completion bash)` to `~/.bashrc`.
- **zsh:** for an install in `~/.local`, add this line to `~/.zshrc` before
  `compinit`: `fpath+=(~/.local/share/zsh/site-functions)`
- **fish:** fish loads the script without a change to your configuration.

With the single file or with mise, stow.sh prints the script for your shell:

```bash
source <(stow.sh --completion bash)                   # bash: add it to ~/.bashrc
stow.sh --completion zsh > "${fpath[1]}/_stow.sh"     # zsh
stow.sh --completion fish > ~/.config/fish/completions/stow.sh.fish
```

### Man page

`make install` installs the page for `man stow.sh`. With the single file or with
mise, stow.sh prints the page:

```bash
mkdir -p ~/.local/share/man/man1
stow.sh --man > ~/.local/share/man/man1/stow.sh.1
```

### Build files

`make install` writes files to `dist/` before it installs them. With `sudo`, that
directory can then belong to root. To prevent this, build the files first:
`make completions man && sudo make install`.

## Quick start

```bash
cd ~/dotfiles
stow.sh              # stow all packages into the parent directory
stow.sh -S vim       # stow one package
stow.sh vim bash     # stow two packages
stow.sh -D vim       # unstow the package
stow.sh -R vim       # restow: unstow, then stow. Use it after you change a package
stow.sh -L vim       # list: show the state of each file at the target
stow.sh -n -v        # dry run: show the changes, but do not make them
```

stow.sh writes one line to stdout for each change:

| Symbol | Meaning |
|--------|---------|
| `+` | stow.sh made something |
| `-` | stow.sh removed a link |
| `~` | stow.sh skipped a path |
| `?` | A dry run: stow.sh would make this change |

A run is **all or nothing**. stow.sh looks for conflicts before it changes a
file. If it finds a conflict, it stops and changes nothing.

## Features

- **[Conditional files](docs/conditions.md):** stow.sh links
  `.bashrc##shell.bash` as `.bashrc` only when the shell is bash. Conditions
  are available for the computer, the user, the operating system, the processor,
  the shell, installed programs, containers, WSL, and laptop or desktop
  computers. You can also add your own.
- **[Ignored files](docs/ignoring.md):** each package can have a `.stowignore`
  file. stow.sh also obeys your `.gitignore` rules. For one run, use `-i`
  (regex) or `-I` (glob).
- **[Directory folding](docs/folding.md):** when a package has all the files of
  a directory, stow.sh makes one link for the directory. XDG directories such
  as `~/.config` stay real directories. Two packages can use the same
  directory.
- **[Dotfiles mode](docs/dotfiles.md):** with `--dotfiles`, you keep
  `dot-bashrc` in the repository, and stow.sh links it as `.bashrc`.
- **[List](docs/usage.md#list):** `-L` shows the state of each file at the target.
- **[Package precedence](docs/usage.md#defer-and-override):** when two packages
  contain the same path, `--defer` or `--override` selects one.
- **[Default options](docs/usage.md#default-options-stowrc):** a `.stowrc` file in
  the source directory holds the options that you use in each run.
- **[Safe operation](docs/usage.md#conflicts):** stow.sh does not replace your
  files unless you use `--force` or `--adopt`. `-n` shows each change before
  you make it.

stow.sh uses the same model and the same primary flags as GNU Stow. See
[the differences](docs/gnu-stow.md).

## Documentation

The full guide is in [docs/](docs/README.md). It gives all the options, the
ignore rules, the conditions, directory folding, and the comparison with GNU
Stow. `stow.sh --help` prints the list of options. `man stow.sh` shows the same
list, the exit status and the files.

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) gives the tool setup, the architecture, the
tests, and the rules for commit messages.

## License

MIT

## Acknowledgements

- [GNU Stow](https://www.gnu.org/software/stow/) is the original symlink farm
  manager. stow.sh does the same work in Bash.
- [yadm](https://yadm.io/) has alternate files with `##`. The conditional
  dotfiles of stow.sh come from that idea.
