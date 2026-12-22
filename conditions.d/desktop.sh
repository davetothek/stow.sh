# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# desktop — true if the system has no battery (stationary machine)
#
# The inverse of the laptop condition, which owns the battery probe.
#
# Usage: file##desktop, dir##desktop/

stow_sh::condition::desktop() {
    ! stow_sh::condition::laptop
}
