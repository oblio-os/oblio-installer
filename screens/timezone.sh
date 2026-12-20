# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2153,SC2154

step_timezone() {
    local picked
    screen "Time zone" "Type to search, e.g. Bucharest, Berlin, New_York. Also sets the country for Wi-Fi. Esc twice goes back."
    picked=$(list_timezones | search "$TIMEZONE" "Search time zones...") || return 1
    TIMEZONE=$picked
}
