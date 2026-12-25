## v0.24.0 (2026-12-25)

### Feat

- **conditions**: add host, user and arch

### Fix

- **conditions**: use the full name of a program with a dot
- **conditions**: find the battery of a portable Mac

## v0.23.0 (2026-12-24)

### Feat

- **args**: read default options from .stowrc
- add a man page
- add shell completion for bash, zsh and fish
- refuse a Bash older than 4.4 with a message
- run without GNU coreutils and findutils
- add -L/--list
- **stow**: add --defer and --override

### Fix

- close the findings of the review before the release
- **stow**: keep a newline at the end of a link text on BSD
- **scan**: give the files of a package in byte order
- **stow**: predict an unstow below a symlink of the user

### Refactor

- prepare shared helpers for the new options

## v0.22.0 (2026-12-24)

### Feat

- **stow**: split a fold point below a symlink of the user
- **stow**: recognise a package at any depth of the source
- **scan**: support file names with a newline

### Fix

- **fold**: share a directory that has two paths at the target
- **stow**: run the unstow of a package before the restows

## v0.21.0 (2026-12-23)

### BREAKING CHANGE

- `-i a b` and `-I a b` no longer read several patterns.
Repeat the option: `-i a -i b`.

### Feat

- **stow**: share a directory between packages

### Fix

- **stow**: remove only a fold point of the package above a link path
- **stow**: skip a path the package does not hold in an unstow
- **args**: read the regex status from a command
- **stow**: evict below a user's symlinked directory with working links
- **stow**: name the remedy for a kept shared fold point
- **stow**: name the remedy for a fold point below a user symlink
- **stow**: sweep below a user's symlinked directory in an unstow
- **stow**: sweep file links and symlinks in an unstow
- **stow**: yield a directory without files to a fold point
- **stow**: skip links of another package in an unstow
- **xdg**: keep the barrier of a symlinked XDG directory
- **stow**: keep a fold point whose names change in this run
- **stow**: keep a fold point whose conditions fail in this run
- **stow**: remove fully filtered fold points on unstow
- **stow**: leave no empty directory after an unfold
- **args**: report a symlinked package under its own name
- word the pre-flight abort for every kind of error
- **stow**: keep the files of a directory that the plan links as a whole
- **stow**: detect a directory without write permission in the pre-flight
- **stow**: free the paths of a package that a later action unstows
- **stow**: accept a dangling link that the run takes apart
- **stow**: refuse a link path inside the source directory
- **stow**: keep annotated entries in the package on a stale unfold
- **args**: reject an empty --ignore-glob value
- **scan**: fail a package on a file name with a newline
- **args**: accept a value attached to a short option
- **args**: reject an invalid ignore regex
- **args**: name a missing package and exit
- **args**: reject a target inside the source or a package
- print paths that start with a dash
- **stow**: ignore a user path at a variant that is not active
- **stow**: recognise the fold points of a symlinked package
- **stow**: keep a stale fold point when git ls-files fails
- **stow**: keep links of the same run during an unstow
- **stow**: unstow a link to another variant of its path
- **stow**: let one run replace an unstowed package
- **stow**: find duplicate link paths in the pre-flight
- **stow**: evict application state during a restow
- **stow**: stop the parent cleanup at a symlink
- **stow**: apply the outside-target guard to symlinks
- **stow**: refuse to adopt a path of another type
- **stow**: accept a root target in the force guard
- **stow**: refuse to write through another package's fold point
- **stow**: reject a link path below a non-directory
- **stow**: report a failed filesystem command as an error
- **args**: take one pattern per -i and -I
- **conditions**: keep ID_LIKE out of os and add os-like
- **args**: accept --verbose without a level
- **args**: apply an action flag to the packages that follow it
- **args**: use the physical cwd as the default source dir
- **filter**: skip ignored files whose names git quotes
- **stow**: keep a fold path out of unset's second expansion
- **stow**: match the package path at a directory boundary
- **stow**: compute links between paths that share only the root
- **filter**: exclude deep descendants of a root-anchored pattern
- **conditions**: match os against ID, ID_LIKE and the kernel name
- keep package names inert in resolve cache invalidation
- **args**: accept several packages and validate option values

### Refactor

- move package resolution to its own module
- **stow**: split __create_link and share the dry-run branch
- **fold**: move path and listing helpers into path.sh
- **filter**: drop the per-file git ignore check
- **filter**: classify stowignore patterns once, list the layers

### Perf

- **args**: read the argument state without a subshell
- **stow**: read links in one process and list directories once
- **stow**: bound the bookkeeping of a pre-flight pass

## v0.20.0 (2026-08-19)

### Fix

- **filter**: anchor git filtering at the package dir
- **stow**: link a tracked symlink at the target during a stale unfold
- **stow**: prune the stale sweep at every planned path

## v0.19.0 (2026-08-19)

### Feat

- **stow**: add --[no-]evict and guard tracked files from eviction
- **filter**: never stow the package-root .gitignore in git mode

### Fix

- **stow**: sweep for stale fold points with no planned link below them
- **stow**: unfold a stale fold point and move the ignored file out
- **main**: succeed when a package has no surviving candidate

## v0.18.0 (2026-08-14)

### Feat

- **conditions**: add container condition

### Fix

- **test**: stop hook-run tests from corrupting the real git index

## v0.17.0 (2026-07-10)

### Perf

- **main**: memoize package resolution across pre-flight and apply
- **stow**: eliminate subprocess forks from per-target hot paths

## v0.16.1 (2026-06-22)

### Fix

- **fold**: never fold a directory containing a dot- descendant under --dotfiles

## v0.16.0 (2026-06-22)

### Feat

- **cli**: add --dotfiles for GNU Stow-style name translation

### Fix

- **args**: skip dot- dirs in auto-discovery under --dotfiles

## v0.15.0 (2026-06-21)

### BREAKING CHANGE

- a conflict now aborts the entire run instead of applying
what it can; --force no longer overwrites real directories; --defer and
--override are removed.

### Feat

- **hooks**: add pre-commit hook running shellcheck and tests
- **cli**: atomic conflict pre-flight, harden --force, drop dead flags

### Refactor

- make shell sources shellcheck-clean

## v0.14.1 (2026-05-11)

### Fix

- **filter**: strip leading / in stowignore patterns for root-anchored matching

## v0.14.0 (2026-05-11)

### Feat

- **filter**: support path-anchored patterns in .stowignore

## v0.13.0 (2026-05-07)

### Feat

- **args**: add mutual exclusion checks for --force/--adopt and -g/-G

## v0.12.2 (2026-05-07)

### Fix

- **args**: -D/-R without packages auto-discovers subdirs instead of defaulting to self-stow

## v0.12.1 (2026-04-22)

## v0.12.0 (2026-04-22)

### Feat

- **conditions**: add laptop and desktop condition plugins

## v0.11.1 (2026-04-22)

### Fix

- **ci**: configure git identity and remove environment-dependent test conditions

## v0.11.0 (2026-04-22)

### Fix

- sync .cz.toml version and fix tag format to v-prefix

## v0.10.2 (2026-04-06)

## v0.10.1 (2026-04-06)

### Refactor

- **stow**: demote already-stowed report to debug-only

## v0.10.0 (2026-04-06)

### Feat

- add .stowignore, report output, ancestor fold detection, -S/-D/-R defaults

## v0.9.1 (2026-04-06)

## v0.9.0 (2026-04-03)

### Refactor

- **stow**: demote auto-unfold log messages to debug level
