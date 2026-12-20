# SPDX-License-Identifier: GPL-3.0-or-later
#
# The optional parts, and NVIDIA's driver when there's such a card. Both come from the internet.
# shellcheck shell=bash disable=SC2034,SC2154

parts_seen=no

step_parts() {
    local -a names labels ticked=()
    local picked name label
    if ! check_online; then
        PARTS=""
        screen "Optional parts" "Printing, game controllers, tools for building software and such."
        note "These come from the internet, and there's no connection. Add them any time later, for example:" \
            "sudo apt install oblio-printing"
        pause "Continue without" || return 1
        return 0
    fi
    # everything the first time, the earlier picks after that
    while IFS="|" read -r name label; do
        names+=("$name") labels+=("$label")
        if [[ $parts_seen == no || " $PARTS " == *" $name "* ]]; then ticked+=("$label"); fi
    done < <(list_parts)
    screen "Optional parts" "Not everyone needs these. They can be added or removed later too."
    picked=$(ui choose --no-limit --header "x ticks or unticks, Enter continues" --cursor "> " --cursor-prefix "[ ] " \
        --selected-prefix "[x] " --unselected-prefix "[ ] " --selected "$(IFS=,; echo "${ticked[*]}")" "${labels[@]}") || return 1
    parts_seen=yes PARTS=""
    for name in "${!names[@]}"; do
        if grep -xF -- "${labels[name]}" <<< "$picked" >/dev/null; then PARTS+="${PARTS:+ }${names[name]}"; fi
    done
}

step_nvidia() {
    local answer
    local -a lines
    if [[ -z $(nvidia_cards) ]]; then NVIDIA=no; skipped=yes; return 0; fi
    screen "NVIDIA" "This computer has an NVIDIA card."
    if ! nvidia_supported; then
        NVIDIA=no
        note "Debian's NVIDIA driver doesn't know this one: it's too old or too new for it. The open driver that's built in" \
            "will be used."
        pause "Continue" || return 1
        return 0
    fi
    if ! check_online; then
        NVIDIA=no
        note "Its own driver comes from the internet, and there's no connection. Until it's added, the open driver that's" \
            "built in will be used."
        pause "Continue without" || return 1
        return 0
    fi
    lines=("NVIDIA's own driver is faster, above all in games. It isn't open source."
        "Adding it takes a few minutes and a download of about 600 MB.")
    if secure_boot_on; then
        lines+=("Secure Boot is on, so you'll approve the driver once: after the restart a blue screen asks for a code,"
            "which this installer shows you at the end.")
    fi
    note "${lines[@]}"
    answer=$(choose "Which driver?" "NVIDIA's own driver|yes" "The open driver that's built in|no") || return 1
    NVIDIA=$answer
}
