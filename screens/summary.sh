# SPDX-License-Identifier: GPL-3.0-or-later
#
# The order of the screens, the summary, the last check before the disk is touched, and the goodbye.
# shellcheck shell=bash disable=SC2034,SC2153,SC2154

ask_everything() {
    local -a steps=(network keyboard language timezone disk encryption parts nvidia user)
    local i=0 direction=1
    command -v gum >/dev/null || die "the installer's screens need gum, which isn't here"
    trap quit INT
    while (( i < ${#steps[@]} )); do
        stayed=no skipped=no
        if "step_${steps[i]}"; then
            # a screen with nothing to ask is passed in either direction
            [[ $skipped == yes ]] || direction=1
        elif [[ $stayed == yes ]]; then
            continue
        else
            direction=-1
        fi
        i=$((i + direction))
        if (( i < 0 )); then i=0 direction=1; fi
    done
    until review && confirm_erase; do :; done
    trap - INT
    clear
}

# "Change ..." shows one screen again; Esc there keeps the old choice
review() {
    local answer
    local -a nvidia=()
    [[ -z $(nvidia_cards) ]] || nvidia=("Change NVIDIA driver|nvidia")
    while true; do
        screen "Summary" "$(unchanged "Nothing has been changed yet.")"
        printf '%s\n' \
            "Keyboard|$(keyboard_name)" \
            "Language|$LOCALE" \
            "Formats|$FORMATS" \
            "Time zone|$TIMEZONE" \
            "Disk|$(disk_plan)" \
            "Encryption|$([[ $ENCRYPT == yes ]] && echo "yes, with a passphrase" || echo no)" \
            "Optional parts|${PARTS:-none}" \
            "NVIDIA driver|$(nvidia_plan)" \
            "User|$USERNAME on $HOST_NAME" \
            "Root password|$([[ -z $ROOT_PASS ]] && echo "same as $USERNAME's" || echo "its own")" |
            gum table --separator "|" --columns "Setting,Choice" --print
        echo
        answer=$(choose "Ready?" "Install Oblio|install" \
            "Change keyboard|keyboard" "Change language / formats|language" "Change time zone|timezone" "Change disk|disk" \
            "Change encryption|encryption" "Change optional parts|parts" "${nvidia[@]}" "Change user|user" "Quit without changes|quit") || continue
        case $answer in
            install) return 0 ;;
            quit)    quit now ;;
            *)       "step_$answer" || true ;;
        esac
    done
}

nvidia_plan() {
    if [[ -z $(nvidia_cards) ]]; then echo "no NVIDIA card"
    elif [[ $NVIDIA == yes ]]; then echo "NVIDIA's own"
    else echo "the open one"; fi
}

disk_plan() {
    case $DISK_USE in
        erase) echo "erase $DISK ($(disk_size "$DISK"))" ;;
        free)  echo "the free space on $DISK ($(in_gb "$(free_bytes "$DISK")") GB)" ;;
        parts) echo "$ROOT_PART ($(disk_size "$ROOT_PART")), /boot on $BOOT_PART, EFI on $EFI_PART" ;;
    esac
}

confirm_erase() {
    local answer name=$DISK what
    case $DISK_USE in
        erase) what="This erases everything on $DISK ($(disk_size "$DISK"))." ;;
        free)  what="This puts Oblio in the free space on $DISK. Nothing that's there now is erased." ;;
        parts) name=$ROOT_PART what="This erases $ROOT_PART ($(disk_size "$ROOT_PART")) and $BOOT_PART ($(disk_size "$BOOT_PART"))." ;;
    esac
    screen "Last check" "$what Esc goes back to the summary."
    answer=$(ui input --header "Type $name to install" --placeholder "$name") || return 1
    [[ $answer != "$name" ]] || return 0
    alert "Not confirmed, back to the summary."
    sleep 1
    return 1
}

# true unless partitions were saved in cfdisk
unchanged() { if [[ $partitions_saved == yes ]]; then echo "Only the partitions you saved in cfdisk were changed."; else echo "$1"; fi; }

show_done() {
    local other=""
    [[ $DISK_USE == erase ]] || other="For another system on this computer, pick it in that same menu (often F12, F11 or Esc)."
    echo
    gum style --foreground "$red" --border rounded --border-foreground "$red" --padding "1 3" --bold \
        "Done! Oblio is installed." "" \
        "Restart and take out the USB stick. If Oblio doesn't start by itself," \
        "open your computer's boot menu and pick \"oblio\" or the disk you installed it on." ${other:+"$other"} "" \
        "After the first start, get the newest updates: sudo oblio-update"
    echo
    if (( ${#missing_parts[@]} > 0 )); then
        alert "These couldn't be added: ${missing_parts[*]}. Once Oblio runs and is online:"
        echo "sudo apt install ${missing_parts[*]}"
        echo
    fi
    if [[ -n $mok_code ]]; then
        gum style --border rounded --padding "0 2" --bold "For NVIDIA's driver, write this code down: $mok_code" "" \
            "After the restart a blue screen waits for you, once. Use the arrow keys and Enter:" \
            "Enroll MOK, Continue, Yes, the code, Reboot." \
            "Type the code on the number row without Shift, whatever your keyboard layout is." "" \
            "Missed it? Oblio works without the driver. To get the screen again:" \
            "sudo mokutil --import /var/lib/dkms/mok.pub"
        echo
    fi
    if [[ $(gum choose --header "Restart now?" --label-delimiter "|" "Restart|yes" "Stay on the stick|no") == yes ]]; then
        systemctl reboot
    fi
}
