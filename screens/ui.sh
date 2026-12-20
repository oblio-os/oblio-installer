# SPDX-License-Identifier: GPL-3.0-or-later
#
# The look of the screens and the small pieces they're made of. Esc = go back (non-zero status), Ctrl+C = asks to quit.
# shellcheck shell=bash disable=SC2034,SC2153,SC2154

red="#dc2b2f"
stayed=no       # yes: Ctrl+C, then "No": the same screen again, not the one before

screen() {
    clear
    gum style --foreground "$red" --border rounded --border-foreground "$red" --padding "0 2" --bold "Oblio installer"
    gum style --bold "$1"
    if [[ -n ${2:-} ]]; then gum style --faint "$2"; fi
    echo
}

# both to stderr: some screens' output is an answer
note()  { gum style --faint "$@" >&2; }
alert() { gum style --foreground "$red" "$@" >&2; }

ui() {
    local rc=0
    gum "$@" || rc=$?
    if (( rc == 130 )); then kill -INT $$; fi
    return "$rc"
}

# "label|value" entries; prints the value
choose() {
    local header=$1; shift
    ui choose --header "$header" --label-delimiter "|" -- "$@"
}

# one line out of stdin, by typing to search; the default comes first, so Enter keeps it
search() {
    local default=$1 placeholder=$2 picked
    picked=$({ echo "$default"; grep -vxF -- "$default"; } | ui filter --height 15 --strict --placeholder "$placeholder") || return 1
    [[ -n $picked ]] || return 1        # Enter with nothing found
    echo "$picked"
}

ask_password() {
    local what=$1 a b
    while true; do
        a=$(ui input --password --header "$what" --placeholder "") || return 1
        if [[ -z $a ]]; then alert "It can't be empty."; continue; fi
        b=$(ui input --password --header "$what, once more" --placeholder "") || return 1
        [[ $a != "$b" ]] || break
        alert "Those two weren't the same, try again."
    done
    printf %s "$a"
}

pause() { ui choose --header "" "${1:-OK}" >/dev/null; }

# Ctrl+C asks first (a second Ctrl+C quits); "Quit" in a menu quits right away
quit() {
    local rc=0
    if [[ ${1:-} != now ]]; then
        echo
        gum confirm --default=false "Quit the installer? $(unchanged "Nothing has been changed.")" || rc=$?
        if (( rc != 0 && rc != 130 )); then stayed=yes; return 0; fi
    fi
    clear
    alert "Installer stopped. $(unchanged "Nothing was changed.")"
    echo "To start it again: oblio-install"
    exit 1
}
