# Conditional dotfiles

[← Documentation](README.md)

Add `##` and one or more conditions to the name of a file or a directory.
stow.sh tests the conditions when you stow the package.

- If all the conditions are true, stow.sh makes the link. The name of the link
  does not include the annotation.
- If a condition is false, stow.sh skips the file or the directory.

```
file##cond             # stow if cond is true
file##cond1,cond2      # stow if cond1 and cond2 are true
file##!cond            # stow if cond is false
dir##cond/             # applies to all that is in dir
```

Examples:

```
.bashrc##shell.bash           # only when the shell is bash
.gitconfig##host.work-laptop  # only on that computer
.config/sway##wm.sway/        # the full directory, only if sway is installed
.config/systemd##!container   # not in a container
monitors.xml##desktop         # desktop computers only
.local/lib/stow.sh##no/       # never (for example, a git submodule)
```

A directory with an annotation can [fold](folding.md) if the names in it have
no annotation. When the shell is zsh, `.config/zsh##shell.zsh/` becomes one
link: `~/.config/zsh -> dotfiles/.config/zsh##shell.zsh`. When the shell is not
zsh, stow.sh skips the directory.

## Built-in conditions

| Condition | True when | Example |
|-----------|-----------|---------|
| `os.<name>` | The operating system has that name | `file##os.arch` |
| `os-like.<name>` | The operating system is that one, or comes from it | `file##os-like.debian` |
| `host.<name>` | The computer has that name | `file##host.thor` |
| `user.<name>` | That user runs stow.sh | `file##user.alice` |
| `arch.<name>` | The processor has that architecture | `file##arch.arm64` |
| `shell.<name>` | The last part of `$SHELL` is that name | `file##shell.zsh` |
| `exe.<name>` | That program is in `$PATH` | `file##exe.nvim` |
| `wm.<name>` | The same as `exe` | `file##wm.sway` |
| `docker` | `/.dockerenv` exists | `file##!docker` |
| `container` | stow.sh runs in Docker, Podman, nspawn or LXC | `file##!container` |
| `wsl` | stow.sh runs in WSL | `file##wsl` |
| `laptop` | The computer has a battery | `file##laptop` |
| `desktop` | The computer has no battery | `file##desktop` |
| `no` | Never | `cache##no` |
| `extension` | Always. Use it to keep a file extension | `script.conf##extension.sh` |

Notes on `os` and `os-like`:

- The two conditions ignore the difference between capital and small letters.
- `os.<name>` is true if the name is the `ID` or the `NAME` in
  `/etc/os-release`, or the kernel name from `uname -s`.
- `os-like.<name>` is true if the name is the `ID` or one of the words in
  `ID_LIKE`.
- `os.linux` and `os.<distribution>` can be true at the same time. For the
  variants of one file, use one level only: the kernel, the family, or the
  distribution. Two variants that are true at the same time are a conflict.

Notes on `host`, `user` and `arch`:

- `host.<name>` is true for the full name from `uname -n`, and for the part before
  the first dot. Capital and small letters are the same. On macOS, the local host
  name also matches, because a network can change the other name.
- `user.<name>` uses `id -un`. Under `sudo`, the user is `root`. Capital and small
  letters are different.
- `arch.<name>` uses `uname -m`. `arm64` is the same as `aarch64`, and `amd64` is the
  same as `x86_64`. On a Mac with Apple silicon, an Intel version of Bash gives
  `x86_64`.

On macOS and BSD:

- `os.<name>` uses the kernel name from `uname -s`. Use `os.darwin` for macOS and
  `os.freebsd` for FreeBSD.
- `os-like.<name>` reads only `/etc/os-release`. It is always false if the system
  does not have that file. macOS does not have it.
- On macOS, `laptop` asks `pmset` for the internal battery. A UPS on a desktop Mac
  does not count.
- On BSD, `laptop` is always false, also on a portable computer. `desktop` is always
  true there.
- `docker` is false, because `/.dockerenv` does not exist.
- `container` is false, unless the environment variable `container` has a value.
- `wsl` is false, because `/proc/version` does not exist.

## Custom conditions

When stow.sh starts, it reads each `.sh` file in
`$XDG_CONFIG_HOME/stow.sh/conditions/`. If `XDG_CONFIG_HOME` is not set, the
directory is `~/.config/stow.sh/conditions/`.

To add a condition:

1. Make a `.sh` file in that directory.
2. Define a function with the name `stow_sh::condition::<name>`.
3. Make the function return 0 when the condition is true.

The text that follows a dot in the annotation is `$1` in the function. If your
condition has the same name as a built-in condition, stow.sh uses yours.

```bash
# ~/.config/stow.sh/conditions/custom.sh
stow_sh::condition::work() { [[ "$(uname -n)" == *corp* ]]; }
stow_sh::condition::group() { [[ " $(id -Gn) " == *" $1 "* ]]; }
```

Use them as `file##work` or `.config/special##group.docker/`.
