# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# user — true if the argument is the login name of the user who runs stow.sh
#
# The name comes from `id -un`, so it is "root" under sudo. A login name is
# case-sensitive. The dots of a name separate the arguments of a condition, so
# __join_words puts the name together again. The name is read once per run and cached.
#
# Usage: file##user.alice, file##!user.root

# Login name. Empty until the first evaluation.
_stow_sh_user_name=""

stow_sh::condition::user() {
    stow_sh::__join_words "$@"
    local name="$REPLY"
    stow_sh::log debug 3 "Checking user equals '$name'"
    [[ -n "$name" ]] || return 1

    [[ -n "$_stow_sh_user_name" ]] || _stow_sh_user_name="$(id -un 2> /dev/null)" || return 1
    [[ "$name" == "$_stow_sh_user_name" ]]
}
