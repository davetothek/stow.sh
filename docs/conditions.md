# Conditional dotfiles

[← Documentation](README.md)

Append `##` and conditions to a file or directory name. Conditions are checked
at stow time and the annotation is stripped from the link name.

```
file##cond             # deploy if cond is true
file##cond1,cond2      # AND
file##!cond            # NOT
dir##cond/             # applies to everything inside dir
```

```
.bashrc##shell.bash           # only when the shell is bash
.config/sway##wm.sway/        # whole directory, only if sway is installed
.config/systemd##!container   # skip in any container
monitors.xml##desktop         # desktops only
.local/lib/stow.sh##no/       # never deploy (e.g. a git submodule)
```

A directory whose children are clean can still fold:
`.config/zsh##shell.zsh/` becomes `~/.config/zsh -> dotfiles/.config/zsh##shell.zsh`
when the shell is zsh, and is skipped entirely otherwise.

## Built-in conditions

| Condition | True when | Example |
|-----------|-----------|---------|
| `os.<name>` | the running OS has that name | `file##os.arch` |
| `os-like.<name>` | the running OS is that one or derives from it | `file##os-like.debian` |
| `shell.<name>` | `$SHELL` basename matches | `file##shell.zsh` |
| `exe.<name>` | executable is in `$PATH` | `file##exe.nvim` |
| `wm.<name>` | alias for `exe` | `file##wm.sway` |
| `docker` | `/.dockerenv` exists | `file##!docker` |
| `container` | inside Docker, Podman, nspawn or LXC | `file##!container` |
| `wsl` | running under WSL | `file##wsl` |
| `laptop` | a battery is present | `file##laptop` |
| `desktop` | no battery is present | `file##desktop` |
| `no` | never | `cache##no` |
| `extension` | always — keeps a file extension | `script.conf##extension.sh` |

`os` and `os-like` ignore case. `os.<name>` matches the `ID` or `NAME` in `/etc/os-release`,
or the kernel name from `uname -s`. `os-like.<name>` matches the `ID` or any
`ID_LIKE` word. `os.linux` is true together with `os.<distro>`, so use one level
(kernel, family or distro) for the variants of one file.

## Custom conditions

Every `.sh` file in `$XDG_CONFIG_HOME/stow.sh/conditions/` is sourced at
startup. Define `stow_sh::condition::<name>`; text after a dot arrives as `$1`.
A user condition overrides a built-in of the same name.

```bash
# ~/.config/stow.sh/conditions/custom.sh
stow_sh::condition::work() { [[ "$(hostname)" == *corp* ]]; }
stow_sh::condition::host() { [[ "$(hostname)" == "$1" ]]; }
```

Use them as `file##work` or `.config/special##host.myserver/`.
