# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2153,SC2154

step_language() {
    local list language formats
    list=$(list_languages)
    while true; do
        screen "Language" "The system's language. Type to search, Esc twice goes back."
        language=$(search "$LOCALE" "Search languages (e.g. en_US, de_DE)..." <<< "$list") || return 1

        screen "Formats" "Dates, numbers, currency, paper size and units."
        case $(choose "Formats" "Same as the language ($language)|same" "Choose a different region|other") in
            same)  formats=$language ;;
            other) formats=$(search "${FORMATS:-$language}" "Search regions (e.g. ro_RO, en_GB)..." <<< "$list") || continue ;;
            *)     continue ;;
        esac
        LOCALE=$language FORMATS=$formats
        return 0
    done
}
