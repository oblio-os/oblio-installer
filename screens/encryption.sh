# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2153,SC2154

# nothing is picked beforehand: Enter on the first line only asks again
step_encryption() {
    local answer="" passphrase=""
    while [[ $answer != yes && $answer != no ]]; do
        screen "Encryption" "Should the disk be locked with a passphrase?"
        answer=$(choose "Pick one with the arrow keys" \
            "(nothing picked yet)|none" \
            "Yes: you type a passphrase at every start. A thief can't read your files. Forget it, and they're gone for you too.|yes" \
            "No:  it starts without one. Whoever takes the disk can read everything on it.|no") || return 1
    done
    if [[ $answer == yes ]]; then
        note "Typed with the keyboard layout you picked."
        passphrase=$(ask_password "Encryption passphrase") || return 1
    fi
    ENCRYPT=$answer LUKS_PASS=$passphrase
}
