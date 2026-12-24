# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen
#
# stow.sh is pure Bash: there is nothing to compile. Run `make` for the list
# of targets, `make vars` for the resolved install paths.

.DEFAULT_GOAL := help

# ── Install layout ──────────────────────────────────────────────────────────
# Root installs to /usr/local, everyone else to ~/.local. XDG_BIN_HOME is a
# non-standard convenience override for bindir (the XDG spec does not define it).

PROJECT := stow.sh
PREFIX  ?= $(if $(filter 0,$(shell id -u)),/usr/local,$(HOME)/.local)
bindir  ?= $(or $(strip $(XDG_BIN_HOME)),$(PREFIX)/bin)
datadir ?= $(PREFIX)/share/$(PROJECT)
BINDIR  := $(DESTDIR)$(bindir)
DATADIR := $(DESTDIR)$(datadir)

# The shells look for completion scripts in these directories.
datarootdir ?= $(PREFIX)/share
bashcompdir ?= $(datarootdir)/bash-completion/completions
zshcompdir  ?= $(datarootdir)/zsh/site-functions
fishcompdir ?= $(datarootdir)/fish/vendor_completions.d
mandir      ?= $(datarootdir)/man

INSTALL ?= install
RM      ?= rm -f
RMDIR   ?= rm -rf

# ── Sources ─────────────────────────────────────────────────────────────────
# shfmt formats only *.sh files, so .editorconfig applies. Git hooks have no
# extension (shfmt would default them to tabs): shellcheck lints them, shfmt
# skips them.

SHELL_SOURCES := $(wildcard src/*.sh bin/*.sh conditions.d/*.sh scripts/*.sh)
HOOK_SOURCES  := $(wildcard hooks/*)
DIST          := dist
BUNDLE        := $(DIST)/stow.sh

# Files that stow.sh prints itself. An install puts them in place.
BASH_COMPLETION := $(DIST)/completions/stow.sh
ZSH_COMPLETION  := $(DIST)/completions/_stow.sh
FISH_COMPLETION := $(DIST)/completions/stow.sh.fish
MAN_PAGE        := $(DIST)/stow.sh.1

# A failing command leaves no half-written target file.
.DELETE_ON_ERROR:

# $(call require,tool,hint) — abort with a clear message when a tool is missing.
require = @command -v $(1) >/dev/null 2>&1 || { echo >&2 "ERROR: $(1) not found. $(2)"; exit 1; }

.PHONY: help all install uninstall hooks lint fmt test test-portable bundle completions man toc clean release vars print-vars

help: ## Show this help
	@echo "Usage: make <target> [PREFIX=... DESTDIR=...]"
	@echo
	@awk 'BEGIN {FS = ":.*## "} /^[a-z-]+:.*## / {printf "  \033[36m%-11s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

all: help

# ── Install ─────────────────────────────────────────────────────────────────

install: completions man ## Install (~/.local, or /usr/local as root)
	@echo "Installing $(PROJECT) → bin: $(BINDIR)  data: $(DATADIR)"
	$(INSTALL) -d "$(BINDIR)" "$(DATADIR)/src" "$(DATADIR)/conditions.d"
	$(INSTALL) -m 755 src/main.sh "$(DATADIR)/src/"
	$(INSTALL) -m 644 $(filter-out src/main.sh,$(wildcard src/*.sh)) "$(DATADIR)/src/"
	$(INSTALL) -m 644 conditions.d/*.sh "$(DATADIR)/conditions.d/"
	@printf '#!/usr/bin/env bash\nexport STOW_ROOT="%s"\nexec "$$STOW_ROOT/src/main.sh" "$$@"\n' \
		"$(datadir)" > "$(BINDIR)/$(PROJECT)"
	chmod 755 "$(BINDIR)/$(PROJECT)"
	$(INSTALL) -d "$(DESTDIR)$(bashcompdir)" "$(DESTDIR)$(zshcompdir)" "$(DESTDIR)$(fishcompdir)"
	$(INSTALL) -m 644 "$(BASH_COMPLETION)" "$(DESTDIR)$(bashcompdir)/"
	$(INSTALL) -m 644 "$(ZSH_COMPLETION)" "$(DESTDIR)$(zshcompdir)/"
	$(INSTALL) -m 644 "$(FISH_COMPLETION)" "$(DESTDIR)$(fishcompdir)/"
	$(INSTALL) -d "$(DESTDIR)$(mandir)/man1"
	$(INSTALL) -m 644 "$(MAN_PAGE)" "$(DESTDIR)$(mandir)/man1/"

uninstall: ## Remove an installed copy
	$(RM) "$(BINDIR)/$(PROJECT)"
	$(RMDIR) "$(DATADIR)"
	$(RM) "$(DESTDIR)$(bashcompdir)/$(notdir $(BASH_COMPLETION))"
	$(RM) "$(DESTDIR)$(zshcompdir)/$(notdir $(ZSH_COMPLETION))"
	$(RM) "$(DESTDIR)$(fishcompdir)/$(notdir $(FISH_COMPLETION))"
	$(RM) "$(DESTDIR)$(mandir)/man1/$(notdir $(MAN_PAGE))"

vars: ## Print the resolved install paths
	@printf '%-11s = %s\n' PREFIX "$(PREFIX)" bindir "$(bindir)" datadir "$(datadir)" \
		bashcompdir "$(bashcompdir)" zshcompdir "$(zshcompdir)" fishcompdir "$(fishcompdir)" \
		mandir "$(mandir)" \
		DESTDIR "$(DESTDIR)" BINDIR "$(BINDIR)" DATADIR "$(DATADIR)"

print-vars: vars

# ── Develop ─────────────────────────────────────────────────────────────────

hooks: ## Install git hooks (commit-msg format, pre-commit lint + test)
	@$(INSTALL) -m 755 hooks/* .git/hooks/
	@echo "Git hooks installed."

lint: ## shellcheck + shfmt diff (both required)
	$(call require,shellcheck,Install shellcheck.)
	$(call require,shfmt,Install shfmt.)
	shellcheck $(SHELL_SOURCES) $(HOOK_SOURCES)
	shfmt -d $(SHELL_SOURCES)
	bin/stow.sh --completion bash | shellcheck -s bash -

fmt: ## Format shell sources in place with shfmt
	$(call require,shfmt,Install shfmt.)
	shfmt -w $(SHELL_SOURCES)

test: ## Run the bats test suite
	$(call require,bats,Install bats-core.)
	@bats --verbose-run test/

test-portable: ## Run the test suite with the fallbacks for BSD and BusyBox tools
	@STOW_SH_PORTABLE=1 $(MAKE) --no-print-directory test

# ── Build & release ─────────────────────────────────────────────────────────

bundle: ## Build the single-file executable into dist/
	@scripts/bundle.sh "$(BUNDLE)"

completions: $(BASH_COMPLETION) $(ZSH_COMPLETION) $(FISH_COMPLETION) ## Build the shell completion scripts into dist/

$(BASH_COMPLETION): completion_shell := bash
$(ZSH_COMPLETION): completion_shell := zsh
$(FISH_COMPLETION): completion_shell := fish
$(BASH_COMPLETION) $(ZSH_COMPLETION) $(FISH_COMPLETION): bin/stow.sh $(wildcard src/*.sh)
	@mkdir -p "$(@D)"
	bin/stow.sh --completion $(completion_shell) > "$@"

man: $(MAN_PAGE) ## Build the man page into dist/

$(MAN_PAGE): bin/stow.sh $(wildcard src/*.sh)
	@mkdir -p "$(@D)"
	bin/stow.sh --man > "$@"

toc: ## Regenerate the README table of contents
	@scripts/update_toc.sh README.md

clean: ## Remove build output
	$(RMDIR) "$(DIST)"

release: ## Clean tree → hooks → lint → test → cz bump (changelog + tag)
	$(call require,cz,Install commitizen.)
	@test -z "$$(git status --porcelain)" || { echo >&2 "ERROR: working tree is not clean."; exit 1; }
	@$(MAKE) --no-print-directory hooks lint test
	@cz bump
	@printf '\nRelease %s ready. Push with:\n  git push && git push --tags\n' "$$(git describe --tags --abbrev=0)"
