# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2153,SC2154

step_keyboard() {
    local list picked code problem
    list=$(list_keyboards)
    while true; do
        screen "Keyboard layout" "Type to search. Also used for the encryption passphrase. Esc twice goes back."
        picked=$(search "$(keyboard_name)" "Search keyboard layouts..." <<< "$list") || return 1
        code=${picked##*[} code=${code%]}
        read -r -a code <<< "$code"
        problem=$(keyboard_problem "${code[0]}" "${code[1]:-}")
        [[ -n $problem ]] || break
        alert "Sorry, ${problem}." "Pick another for now, e.g. English (US). A desktop can use this one later."
        pause "Back"
    done
    KEYBOARD=${code[0]} KEYBOARD_VARIANT=${code[1]:-}

    # on this stick too, so passwords are typed the way they will be later
    keyboard_settings > /etc/default/keyboard
    setupcon -k --force >/dev/null 2>&1 || true
    if ! types_latin "$KEYBOARD" "$KEYBOARD_VARIANT"; then
        note "This layout has no Latin letters, and user names need them. So typing starts in US English," \
            "and Alt+Shift switches between the two. The encryption passphrase starts in US English as well."
        pause
    fi
}

keyboard_name() { list_keyboards | grep -F "  [$KEYBOARD${KEYBOARD_VARIANT:+ $KEYBOARD_VARIANT}]"; }
