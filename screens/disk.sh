# SPDX-License-Identifier: GPL-3.0-or-later
# shellcheck shell=bash disable=SC2034,SC2153,SC2154

disk_size() { lsblk -dno SIZE "$1" | tr -d ' '; }

# "label|/dev/...": without the stick itself, and without things that only look like disks
list_disks() {
    local stick device size model
    stick=$(findmnt -no SOURCE /run/live/medium 2>/dev/null || true)
    stick=$(lsblk -nso NAME,TYPE "$stick" 2>/dev/null | awk '$2 == "disk" {gsub(/[^a-zA-Z0-9]/, "", $1); print $1}')
    while read -r device; do
        [[ ${device#/dev/} != "${stick:-none}" ]] || continue
        size=$(disk_size "$device") model=$(lsblk -dno MODEL "$device" | sed 's/|/ /g; s/ *$//')
        [[ $size != 0B ]] || continue
        echo "$device  $size  ${model:-unknown model}|$device"
    done < <(lsblk -dpno NAME,TYPE | awk '$2 == "disk" && $1 !~ /\/(zram|fd|ram)[0-9]|mmcblk[0-9]+(boot|rpmb)/ {print $1}')
}

show_disk() {
    lsblk -o NAME,SIZE,FSTYPE,PARTTYPENAME,LABEL "$1"
    echo
}

step_disk() {
    local disk
    local -a disks
    while true; do
        mapfile -t disks < <(list_disks)
        if (( ${#disks[@]} == 0 )); then
            screen "Disk" "No disks found. Is the drive connected? NVMe drives behind Intel RST/VMD need AHCI mode in the firmware settings."
            [[ $(choose "What now?" "Look again|again" "Back|back") == again ]] || return 1
            continue
        fi
        screen "Disk" "Where Oblio goes. Nothing is changed until you confirm at the end."
        disk=$(choose "Disk" "${disks[@]}") || return 1
        if pick_use "$disk"; then return 0; fi
        [[ $stayed == no ]] || return 1
    done
}

# how to use that disk; non-zero: another disk
pick_use() {
    local disk=$1 problem erase free
    local -a options
    while true; do
        screen "Disk: $disk ($(disk_size "$disk"))" "What's on it now:"
        show_disk "$disk"
        problem=$(disk_problem "$disk")
        if [[ -n $problem ]]; then
            alert "Oblio can't go here: $problem."
            pause "Back"
            return 1
        fi
        erase=$(erase_problem "$disk") free=$(free_problem "$disk")
        options=()
        if [[ -n $(unfinished_parts "$disk") ]]; then
            note "An installation of Oblio that was cut short is on it. Its partitions (\"Oblio-unfinished\") count as free space."
        fi
        if [[ -z $free ]]; then
            options+=("Use the free space ($(in_gb "$(free_bytes "$disk")") GB), and leave the rest alone|free")
        elif [[ -z $(table_problem "$disk") ]]; then
            note "No room next to what's there: $free." \
                "To make some next to Windows, shrink its drive in Windows first (Disk Management)."
        fi
        [[ -n $erase ]] || options+=("Erase all of it|erase")
        options+=("Pick the partitions yourself|parts" "Pick another disk|back")
        case $(choose "How should Oblio use it?" "${options[@]}") in
            free)  DISK=$disk DISK_USE=free; return 0 ;;
            erase) DISK=$disk DISK_USE=erase; return 0 ;;
            parts) if pick_partitions "$disk"; then DISK=$disk DISK_USE=parts; return 0; fi ;;
            *)     return 1 ;;
        esac
    done
}
