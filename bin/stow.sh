#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# bin/stow.sh — CLI entrypoint
#
# Resolves STOW_ROOT to the project directory and exec's into the main
# orchestrator. This file is the user-facing command; it should be
# symlinked or added to $PATH.
#
# No dependencies (bootstraps STOW_ROOT for all other modules).

set -euo pipefail

# Follow the symlinks to this file one by one, because not each readlink has -f.
script="${BASH_SOURCE[0]}"
[[ "$script" == /* ]] || script="$PWD/$script"
while [[ -L "$script" ]]; do
    link="$(readlink "$script")"
    [[ "$link" == /* ]] || link="${script%/*}/$link"
    script="$link"
done
STOW_ROOT="$(cd -P "${script%/*}/.." && pwd)"

exec "${STOW_ROOT}/src/main.sh" "$@"
