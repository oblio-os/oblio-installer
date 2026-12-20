# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2153,SC2154

step_user() {
    local name=$USERNAME computer=$HOST_NAME password root_password="" same problem
    screen "You" "Your account. It can manage the system (sudo)."
    while true; do
        name=$(ui input --header "User name" --placeholder "lowercase, e.g. alex" --value "$name") || return 1
        problem=$(username_problem "$name")
        [[ -n $problem ]] || break
        alert "$problem"
    done
    while true; do
        computer=$(ui input --header "This computer's name" --value "$computer") || return 1
        problem=$(hostname_problem "$computer")
        [[ -n $problem ]] || break
        alert "$problem"
    done
    password=$(ask_password "Password for $name") || return 1

    note "Root is the system's own account, for repairs when nothing else works."
    same="Use the same password for root"
    same=$(ui choose --no-limit --header "x ticks or unticks, Enter continues" --cursor "> " --cursor-prefix "[ ] " \
        --selected-prefix "[x] " --unselected-prefix "[ ] " --selected "$same" "$same") || return 1
    if [[ -z $same ]]; then
        root_password=$(ask_password "Password for root") || return 1
    else
        note "If you change your password later, root keeps this one. To change root's: sudo passwd root"
        pause
    fi
    USERNAME=$name HOST_NAME=$computer USER_PASS=$password ROOT_PASS=$root_password
}
