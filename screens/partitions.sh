# SPDX-License-Identifier: GPL-3.0-or-later
#
# "Pick the partitions yourself": three partitions on one disk, made in cfdisk if needed. cfdisk is the one thing that
# changes a disk before the last check, and only when the person says so in there.
# shellcheck shell=bash disable=SC2034,SC2153,SC2154

partitions_saved=no     # yes: something was saved in cfdisk, so "nothing was changed" isn't true any more

# "label|/dev/..." for each partition on a disk, without the ones given after it
list_partitions() {
    local disk=$1 part; shift
    while read -r part; do
        [[ " $* " != *" $part "* ]] || continue
        echo "$part  $(lsblk -dno SIZE,FSTYPE,PARTTYPENAME,LABEL "$part" | sed 's/|/ /g; s/  */  /g')|$part"
    done < <(lsblk -pnro NAME,TYPE "$disk" | awk '$2 == "part" {print $1}')
}

edit_partitions() {
    local before
    before=$(sfdisk -d "$1" 2>/dev/null || true)
    cfdisk "$1" || true
    partx -u "$1" 2>/dev/null || true
    udevadm settle
    [[ $before == "$(sfdisk -d "$1" 2>/dev/null || true)" ]] || partitions_saved=yes
}

# sets EFI_PART, BOOT_PART and ROOT_PART; non-zero: back
pick_partitions() {
    local disk=$1 problem efi boot root
    local -a options
    while true; do
        screen "Partitions on $disk" "Oblio needs three: EFI (shared with the other systems, or a new one of 512 MB), /boot (2 GB) and the system ($min_root_gb GB or more)."
        show_disk "$disk"
        note "In cfdisk: [New] on free space makes one. For a new EFI partition, also [Type]: EFI System." \
            "[Write], then yes, saves right away. [Quit] leaves without saving."
        problem=$(table_problem "$disk")
        options=()
        if [[ $problem == *"no partitions yet"* ]]; then
            note "When cfdisk asks for a label type: gpt."
        elif [[ -n $problem ]]; then
            alert "$problem. Erase the disk instead, or convert it first."
            pause "Back"
            return 1
        elif (( $(list_partitions "$disk" | wc -l) >= 3 )); then
            options=("Pick the three partitions|pick")
        fi
        options+=("Make or change partitions (cfdisk)|edit" "Back|back")
        case $(choose "What now?" "${options[@]}") in
            pick) ;;
            edit) edit_partitions "$disk"; continue ;;
            *)    return 1 ;;
        esac

        efi=$(pick_one "EFI partition" "Holds the boot loaders. One that another system uses is shared: nothing on it is erased." efi_part_problem "$disk") || continue
        boot=$(pick_one "/boot partition" "Holds Oblio's kernels: 2 GB is right. It will be erased." boot_part_problem "$disk" "$efi") || continue
        root=$(pick_one "System partition" "Oblio and your files: $min_root_gb GB or more. It will be erased." root_part_problem "$disk" "$efi" "$boot") || continue
        # only now is it clear whether an Oblio on that EFI partition is being replaced
        problem=$(DISK=$disk EFI_PART=$efi BOOT_PART=$boot ROOT_PART=$root; parts_problem)
        if [[ -z $problem ]]; then
            EFI_PART=$efi BOOT_PART=$boot ROOT_PART=$root
            return 0
        fi
        alert "That doesn't work: $problem."
        pause "Back"
    done
}

# pick_one TITLE WHAT-IT-IS CHECK DISK [ALREADY-PICKED...]: prints the partition
pick_one() {
    local title=$1 about=$2 check=$3 disk=$4 part problem fs; shift 4
    local -a list
    while true; do
        screen "$title" "$about" >&2
        mapfile -t list < <(list_partitions "$disk" "$@")
        part=$(choose "$title" "${list[@]}") || return 1
        problem=$("$check" "$part" "$part")
        # for the EFI partition, whether another Oblio is in the way depends on the /boot picked later
        if [[ -n $problem && $problem != "another Oblio"* ]]; then
            alert "That doesn't work: $problem."
            pause "Back"
            continue
        fi
        fs=$(fs_of "$part")
        if [[ $check != efi_part_problem && -n $fs ]]; then
            case $fs in
                ntfs|BitLocker) alert "$part has $fs on it. That's usually Windows! Everything on it will be erased." ;;
                *)              alert "$part has $fs on it. Everything on it will be erased." ;;
            esac
            [[ $(choose "Use it?" "No, pick another|no" "Yes, erase it|yes") == yes ]] || continue
        fi
        echo "$part"
        return 0
    done
}
