# SPDX-License-Identifier: MIT
# Copyright (c) 2025 David Kristiansen

# shellcheck shell=bash

# laptop — true if the system has a battery (portable machine)
#
# Linux shows a battery as BAT* in /sys/class/power_supply. macOS has no /sys, and
# pmset names the battery of a portable Mac "InternalBattery". A UPS on a desktop
# Mac has another name there, so it does not count.
#
# The answer is read once per run and cached.
#
# Usage: file##laptop, dir##laptop/

# Directory of the power supplies on Linux.
: "${_stow_sh_power_supply_dir:=/sys/class/power_supply}"

# "true" or "false", or empty until the first evaluation.
_stow_sh_has_battery=""

# Fill _stow_sh_has_battery, once.
#
# Usage: stow_sh::__load_battery
stow_sh::__load_battery() {
    [[ -z "$_stow_sh_has_battery" ]] || return 0
    _stow_sh_has_battery=false

    local entry
    for entry in "$_stow_sh_power_supply_dir"/BAT*; do
        if [[ -d "$entry" ]]; then
            _stow_sh_has_battery=true
            return 0
        fi
    done

    if [[ ! -d "$_stow_sh_power_supply_dir" ]] && command -v pmset > /dev/null 2>&1; then
        [[ "$(pmset -g batt 2> /dev/null)" != *InternalBattery* ]] || _stow_sh_has_battery=true
    fi
}

stow_sh::condition::laptop() {
    stow_sh::log debug 3 "Checking for a battery"
    stow_sh::__load_battery
    [[ "$_stow_sh_has_battery" == true ]]
}
