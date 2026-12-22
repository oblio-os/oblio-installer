# SPDX-License-Identifier: GPL-3.0-or-later
#
# The choices an installation needs: their names and defaults, what can be picked, and what isn't allowed. The screens
# fill them in, or an answers file does; the engine carries them out. Nothing in here changes anything.
# shellcheck shell=bash disable=SC2034

DISK=""                         # e.g. /dev/nvme0n1
DISK_USE=erase                  # erase: the whole disk | free: its largest free space, the rest stays | parts: these three:
EFI_PART="" BOOT_PART="" ROOT_PART=""   # on DISK. EFI: shared if it has FAT on it, formatted if it's empty; the others erased
ENCRYPT="" LUKS_PASS=""         # yes | no, never assumed; the passphrase
KEYBOARD=us KEYBOARD_VARIANT="" # XKB names, e.g. ro + std; the variant may be empty
LOCALE=en_US.UTF-8              # the language
FORMATS=""                      # dates, currency...: e.g. ro_RO.UTF-8; empty: as the language
TIMEZONE=Etc/UTC
HOST_NAME=oblio                 # the computer's name
USERNAME="" USER_PASS=""        # the account
ROOT_PASS=""                    # empty: the same password as the user's
PARTS=""                        # optional parts, e.g. "printing devtools" (list_parts). They and NVIDIA need the internet
NVIDIA=no                       # yes: NVIDIA's own driver
KERNEL_ARGS=""                  # extra kernel arguments, usually empty; no screen asks for them

source_system=${OBLIO_SOURCE:-/run/live/rootfs/filesystem.squashfs}     # the stick's system, as built: nothing this session changed
min_disk_gb=24          # a whole disk, or the free space
min_boot_gb=1 min_root_gb=20
min_efi_mb=30           # free space on a shared EFI partition; Oblio's boot files are about 10 MB
xkb_list=$source_system/usr/share/X11/xkb/rules/base.lst

# --- what can be picked ---

# "Romanian (standard)  [ro std]"
list_keyboards() {
    awk '/^! /{s = $2; next} !NF || $1 == "custom" {next}
         s == "layout"  {code = $1; $1 = ""; print substr($0, 2) "  [" code "]"}
         s == "variant" {code = substr($2, 1, length($2) - 1) " " $1; $1 = $2 = ""; print substr($0, 3) "  [" code "]"}' \
        "$xkb_list" | sort
}
list_languages() { awk '$2 == "UTF-8" {print $1}' "$source_system/usr/share/i18n/SUPPORTED"; }
list_timezones() { timedatectl list-timezones; }

# "name|what it is": each is a package of Oblio's, oblio-NAME. No commas: gum would split there
list_parts() {
    echo "printing|Printers on the network and over USB (CUPS)"
    echo "firmware-updates|Firmware updates for laptops and docks and other devices (fwupd)"
    echo "controllers|Game controllers and VR headsets"
    echo "tablets|Drawing tablets"
    echo "devtools|Tools for building software (C and C++ and Python and Rust)"
}

# the NVIDIA cards in here as "0x2684", and whether Debian's driver knows them
nvidia_cards() {
    local d
    for d in "${OBLIO_PCI:-/sys/bus/pci/devices}"/*; do
        if [[ $(cat "$d/vendor" 2>/dev/null) == 0x10de && $(cat "$d/class") == 0x030[02]* ]]; then cat "$d/device"; fi
    done
}
nvidia_supported() {
    local card
    for card in $(nvidia_cards); do
        if grep -qix "10de${card#0x}" /usr/share/nvidia/nvidia.ids; then return 0; fi
    done
    return 1
}
secure_boot_on() { [[ $(mokutil --sb-state 2>/dev/null) == *"SecureBoot enabled"* ]]; }

# --- what isn't allowed: each prints what's wrong, or nothing ---

# the disk this stick's system runs from. Ventoy puts a layer in between that lsblk doesn't show and that has no name in
# /dev, so this follows the device numbers (like 254:0), layer by layer
stick_disk() {
    local number sys
    number=$(findmnt -no MAJ:MIN /run/live/medium 2>/dev/null | tr -d " ") || return 0
    while sys=$(readlink -e "/sys/dev/block/${number:-none}"); do
        if [[ -e $sys/dm ]]; then
            number=$(dmsetup deps -j "${number%:*}" -m "${number#*:}" | sed -n 's/.*: (\([0-9]*\), *\([0-9]*\)).*/\1:\2/p')
        elif [[ -e $sys/partition ]]; then number=$(< "${sys%/*}/dev")
        else echo "/dev/${sys##*/}"; return 0
        fi
    done
}

disk_problem() {
    if [[ ! -b $1 || $(lsblk -dno TYPE "$1") != disk ]]; then echo "$1 is not a disk"
    elif [[ $1 -ef $(stick_disk) ]]; then echo "$1 is the USB stick Oblio is running from"
    elif [[ $(lsblk -dno RO "$1" | tr -d ' ') != 0 ]]; then echo "$1 is read-only"
    elif [[ -n $(lsblk -nro MOUNTPOINTS "$1" | tr -d '[:space:]') ]]; then echo "$1 is in use"
    fi
}

size_of() { lsblk -bdno SIZE "$1" | tr -d ' '; }                        # in bytes
fs_of()   { blkid -p -s TYPE -o value "$1" 2>/dev/null || true; }       # from the disk itself, not from udev's memory
in_gb()   { echo $(( $1 / 1000 ** 3 )); }

erase_problem() {
    (( $(size_of "$1") >= min_disk_gb * 1000 ** 3 )) || echo "$1 is smaller than $min_disk_gb GB"
}

table_problem() {
    case $(blkid -p -s PTTYPE -o value "$1" 2>/dev/null) in
        gpt) ;;
        "")  echo "$1 has no partitions yet" ;;
        *)   echo "$1 has an old MBR partition table, and Oblio needs GPT" ;;
    esac
}

# partitions an installation made in free space and never finished (a power cut): the engine names them so until the end.
# They count as free space, and the next try removes them
unfinished_parts() { lsblk -pnro NAME,PARTLABEL "$1" | awk '$2 ~ /^Oblio-unfinished/ {print $1}'; }

# "FIRST LAST": the sectors of the largest free space, starting on a whole megabyte
free_space() {
    local p skip=""
    for p in $(unfinished_parts "$1"); do skip+=" $(lsblk -dno PARTN "$p" | tr -d ' ')"; done
    sgdisk -p "$1" 2>/dev/null | awk -v skip="$skip " '
        /^First usable sector/ {gsub(/,/, ""); at = $5; end = $NF}
        $1 ~ /^[0-9]+$/ && index(skip, " " $1 " ") == 0 {print $2, $3}
        END {print end + 1, end + 1; print "from", at}' | sort -n | awk -v mb=$(( 1024 ** 2 / $(blockdev --getss "$1") )) '
        $1 == "from" {at = $2; next}
        {first = int((at + mb - 1) / mb) * mb; if ($1 - first > size) {size = $1 - first; best = first " " $1 - 1}; if ($2 >= at) at = $2 + 1}
        END {print best}'
}
free_bytes() {
    local first last
    read -r first last <<< "$(free_space "$1")"
    [[ $first =~ ^[0-9]+$ && $last =~ ^[0-9]+$ && $last -gt $first ]] || { echo 0; return; }
    echo $(( (last - first + 1) * $(blockdev --getss "$1") ))
}

free_problem() {
    local bytes efi problem
    problem=$(table_problem "$1")
    if [[ -n $problem ]]; then echo "$problem"; return; fi
    bytes=$(free_bytes "$1")
    if (( bytes < min_disk_gb * 1000 ** 3 )); then
        echo "the largest free space on $1 is $(in_gb "$bytes") GB, and Oblio needs $min_disk_gb GB"
        return
    fi
    efi=$(efi_on "$1")
    [[ -z $efi ]] || efi_problem "$efi"
}

# the EFI partition the systems on a disk share
efi_on() {
    lsblk -pnro NAME,PARTTYPE "$1" | awk '$2 == "c12a7328-f81f-11d2-ba4b-00a0c93ec93b" {print $1}' | while read -r p; do
        if [[ $(fs_of "$p") == vfat && $(lsblk -dno PARTLABEL "$p") != Oblio-unfinished* ]]; then echo "$p"; break; fi
    done
}

# looks at a shared EFI partition, read-only. "FREE-MB UUID": the UUID is the /boot an Oblio in there starts from
efi_look() {
    local at uuid
    at=$(mktemp -d /run/oblio-efi.XXXX)
    if mount -o ro "$1" "$at" 2>/dev/null; then
        uuid=$(sed -n 's/^search\.fs_uuid \([^ ]*\).*/\1/p' "$at/EFI/oblio/grub.cfg" 2>/dev/null)
        echo "$(df --output=avail -m "$at" | tail -1 | tr -d ' ') $uuid"
        umount "$at"
    fi
    rmdir "$at"
}

# $2: the partition about to be erased as /boot, if any: an Oblio that starts from there is being replaced
efi_problem() {
    local free uuid other
    read -r free uuid <<< "$(efi_look "$1")"
    if [[ -z $free ]]; then echo "the EFI partition $1 can't be read"; return; fi
    (( free >= min_efi_mb )) || echo "the EFI partition $1 has $free MB free, and Oblio needs $min_efi_mb MB"
    other=$(readlink -f "/dev/disk/by-uuid/${uuid:-none}")
    if [[ -n $uuid && -b $other && $other != "${2:-}" && $(lsblk -dno PARTLABEL "$other") != Oblio-unfinished* ]]; then
        echo "another Oblio already starts from $1 (its /boot is $other), and two can't share it"
    fi
}

efi_part_problem() {
    local fs
    fs=$(fs_of "$1")
    if [[ $fs == vfat ]]; then efi_problem "$1" "${2:-}"
    elif [[ -n $fs ]]; then echo "$1 has $fs on it, so it isn't an EFI partition"
    elif (( $(size_of "$1") < 100 * 1000 ** 2 )); then echo "$1 is smaller than 100 MB"
    fi
}
boot_part_problem() { (( $(size_of "$1") >= min_boot_gb * 1000 ** 3 )) || echo "$1 is smaller than $min_boot_gb GB"; }
root_part_problem() { (( $(size_of "$1") >= min_root_gb * 1000 ** 3 )) || echo "$1 is smaller than $min_root_gb GB"; }

parts_problem() {
    local p problem
    problem=$(table_problem "$DISK")
    if [[ -n $problem ]]; then echo "$problem"; return; fi
    for p in "$EFI_PART" "$BOOT_PART" "$ROOT_PART"; do
        if [[ ! -b $p || $(lsblk -dno TYPE "$p") != part || /dev/$(lsblk -dno PKNAME "$p") != "$DISK" ]]; then
            echo "${p:-(nothing)} is not a partition on $DISK"
            return
        fi
    done
    if [[ $EFI_PART == "$BOOT_PART" || $EFI_PART == "$ROOT_PART" || $BOOT_PART == "$ROOT_PART" ]]; then
        echo "EFI, /boot and the system need three different partitions"
        return
    fi
    efi_part_problem "$EFI_PART" "$BOOT_PART"
    boot_part_problem "$BOOT_PART"
    root_part_problem "$ROOT_PART"
}

# the disk and how it's used
whole_disk_problem() {
    local problem
    problem=$(disk_problem "$DISK")
    if [[ -n $problem ]]; then echo "$problem"; return; fi
    case $DISK_USE in
        erase) erase_problem "$DISK" ;;
        free)  free_problem "$DISK" ;;
        parts) parts_problem ;;
        *)     echo "DISK_USE is erase, free or parts" ;;
    esac
}

username_problem() {
    if [[ ! $1 =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
        echo "user name: lowercase letters, digits, - and _, starting with a letter"
    elif grep -qE "^$1:" "$source_system/etc/passwd" "$source_system/etc/group"; then
        echo "user name: the system itself already uses $1"
    fi
}

hostname_problem() {
    [[ $1 =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] ||
        echo "computer name: letters, digits and -, not starting or ending with -"
}

keyboard_problem() {
    if ! list_keyboards | grep -F "  [$1${2:+ $2}]" >/dev/null; then echo "unknown keyboard layout: $1 $2"
    elif ! types_latin "$(keyboard_layouts "$1" "$2")" "$(keyboard_variants "$1" "$2")"; then
        echo "the keyboard layout $1 $2 doesn't work before the desktop starts"
    fi
}

# every choice; used before the disk is touched, whoever filled them in
choices_problem() {
    local l
    whole_disk_problem
    [[ $ENCRYPT == no || ( $ENCRYPT == yes && -n $LUKS_PASS ) ]] || echo "encryption: yes with a passphrase, or no"
    keyboard_problem "$KEYBOARD" "$KEYBOARD_VARIANT"
    for l in "$LOCALE" "${FORMATS:-$LOCALE}"; do
        list_languages | grep -xF -- "$l" >/dev/null || echo "unknown language: $l"
    done
    [[ -f $source_system/usr/share/zoneinfo/$TIMEZONE ]] || echo "unknown time zone: $TIMEZONE"
    for l in $PARTS; do
        list_parts | grep "^$l|" >/dev/null || echo "unknown optional part: $l"
    done
    [[ $NVIDIA == no || $NVIDIA == yes ]] || echo "NVIDIA is yes or no"
    hostname_problem "$HOST_NAME"
    username_problem "$USERNAME"
    [[ -n $USER_PASS && $USER_PASS$ROOT_PASS$LUKS_PASS != *$'\n'* ]] || echo "a password is missing or has a line break in it"
}

# --- the keyboard, as Debian writes it down ---

# user names and passphrases need a-z. Layouts without them (Greek, Russian...) come second, after the US one, and
# Alt+Shift switches: Debian's installer does the same
types_latin() {
    local letters
    letters=$(ckbcomp -layout "$1" -variant "$2" 2>/dev/null |
        grep -oE '^keycode +[0-9]+ = \+?U\+00(6[1-9a-f]|7[0-9a])' | sort -u -k4 | wc -l)
    (( letters > 12 ))
}
keyboard_layouts()  { if types_latin "$1" "$2"; then echo "$1"; else echo "us,$1"; fi; }
keyboard_variants() { if types_latin "$1" "$2"; then echo "$2"; else echo ",$2"; fi; }

# the contents of /etc/default/keyboard
keyboard_settings() {
    local options=""
    types_latin "$KEYBOARD" "$KEYBOARD_VARIANT" || options=grp:alt_shift_toggle
    printf 'XKBMODEL="pc105"\nXKBLAYOUT="%s"\nXKBVARIANT="%s"\nXKBOPTIONS="%s"\nBACKSPACE="guess"\n' \
        "$(keyboard_layouts "$KEYBOARD" "$KEYBOARD_VARIANT")" "$(keyboard_variants "$KEYBOARD" "$KEYBOARD_VARIANT")" "$options"
}
