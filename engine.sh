# SPDX-License-Identifier: GPL-3.0-or-later
#
# The install steps: carries out the choices (choices.sh) by putting the system this stick runs onto a disk. The only part
# that changes a disk, and it never asks anything.
# shellcheck shell=bash disable=SC2153,SC2154,SC2034,SC2016,SC2012

mnt=/mnt/oblio
log=/var/log/oblio-install.log
luks_name=oblio
mount_options=noatime,compress=zstd:1

# subvolume:where. Only @ (the system) is in snapshots and goes back with a rollback
subvolumes=(@:/ @home:/home @root:/root @log:/var/log @cache:/var/cache @tmp:/var/tmp @srv:/srv @snapshots:/.snapshots)

# only the stick needs these
stick_packages=(live-boot live-boot-doc live-boot-initramfs-tools live-tools gum gdisk nvidia-detect oblio-installer)
stick_files=(/etc/systemd/system/getty@tty1.service.d/stick.conf /etc/systemd/system/serial-getty@ttyS0.service.d/stick.conf)

step="starting"
msg()  { step="$*"; printf '\e[1;31m==>\e[0m \e[1m%s\e[0m\n' "$*"; }
warn() { printf '\e[1;33mwarning:\e[0m %s\n' "$*" >&2; }
die()  { printf '\e[1;31merror:\e[0m %s\n' "$*" >&2; exit 1; }

in_system() {
    chroot "$mnt" env -i PATH=/usr/sbin:/usr/bin LC_ALL=C TERM="${TERM:-linux}" DEBIAN_FRONTEND=noninteractive "$@"
}

# partition N of a disk: /dev/sda -> /dev/sda1, /dev/nvme0n1 -> /dev/nvme0n1p1
part() { if [[ $1 == *[0-9] ]]; then echo "${1}p$2"; else echo "$1$2"; fi; }

uuid_of() { blkid -s UUID -o value "$1"; }

# every check that can be made before the disk is touched
check_choices() {
    msg "Checking"
    [[ $EUID == 0 ]] || die "run as root"
    [[ -d /sys/firmware/efi ]] || die "this computer didn't start in UEFI mode, which Oblio needs"
    [[ -e $source_system/usr/bin/oblio-update ]] || die "no Oblio system to copy at $source_system"

    release_disk
    local problems
    problems=$(choices_problem)
    [[ -z $problems ]] || die "${problems//$'\n'/; }"
    errors_before=$(disk_errors)
}

# how often the kernel had trouble reading or writing the disk since this computer started
disk_errors() { journalctl -kq --no-pager 2>/dev/null | grep -c "I/O error, dev ${DISK#/dev/}," || true; }
errors_before=0

# why it stopped, when that's something to tell; nothing otherwise
likely_reason() {
    if [[ ! -b $DISK ]]; then
        echo "$DISK is gone. Was it unplugged, or is its cable loose?"
    elif (( $(disk_errors) > errors_before )); then
        echo "$DISK gives errors. It may be failing: don't trust it with your files."
    elif grep -q "No space left on device" "$log" 2>/dev/null; then
        echo "There's no space left."
    fi
}

# lets go of what an earlier, interrupted try left mounted or open
release_disk() {
    if mountpoint -q "$mnt"; then umount -R "$mnt" || umount -l "$mnt"; fi
    if [[ -e /dev/mapper/$luks_name ]]; then cryptsetup close "$luks_name"; fi
    # another Linux's LVM switches itself on, and then its disk counts as busy. Nothing on the disk changes
    vgchange -qq -an >/dev/null 2>&1 || true
}

# the kernel's view of the partitions, also when it thinks the disk is busy
reread_disk() {
    partx -u "$1" 2>/dev/null || true
    udevadm settle
}

# each of these three sets efi_part, boot_part and root_part, and efi_new=no when the EFI partition is another system's too
partition_all() {
    wipefs -qaf "$DISK"
    sgdisk --zap-all "$DISK" >/dev/null
    sgdisk -n 1:0:+512M -t 1:ef00 -c 1:EFI \
           -n 2:0:+2G   -t 2:8300 -c 2:Oblio-boot \
           -n 3:0:0     -t 3:8300 -c 3:Oblio "$DISK" >/dev/null
    reread_disk "$DISK"
    efi_part=$(part "$DISK" 1) boot_part=$(part "$DISK" 2) root_part=$(part "$DISK" 3)
}

final_names=()      # for sgdisk, once everything is done: until then the names say "unfinished"
partition_free() {
    local first last efi boot root mb
    local -a numbers new=() old=()
    # what an earlier try left, cut short by a power cut or a pulled stick
    for boot in $(unfinished_parts "$DISK"); do old+=(-d "$(lsblk -dno PARTN "$boot" | tr -d ' ')"); done
    if (( ${#old[@]} > 0 )); then
        sgdisk "${old[@]}" "$DISK" >/dev/null
        reread_disk "$DISK"
    fi
    read -r first last <<< "$(free_space "$DISK")"
    mb=$(( 1024 ** 2 / $(blockdev --getss "$DISK") ))      # in sectors
    # the three lowest numbers no partition has
    mapfile -t numbers < <(comm -13 <(sgdisk -p "$DISK" | awk '$1 ~ /^[0-9]+$/ {print $1}' | sort) <(seq 128 | sort) | sort -n)
    efi_part=$(efi_on "$DISK")
    if [[ -n $efi_part ]]; then
        efi_new=no
    else
        efi=${numbers[0]} numbers=("${numbers[@]:1}")
        efi_part=$(part "$DISK" "$efi")
        new=(-n "$efi:$first:$((first + 512 * mb - 1))" -t "$efi:ef00" -c "$efi:Oblio-unfinished-efi")
        final_names+=(-c "$efi:EFI")
        first=$((first + 512 * mb))
    fi
    boot=${numbers[0]} root=${numbers[1]}
    # exact positions: left to itself, sgdisk may continue in another gap
    sgdisk "${new[@]}" -n "$boot:$first:$((first + 2048 * mb - 1))" -t "$boot:8300" -c "$boot:Oblio-unfinished-boot" \
        -n "$root:$((first + 2048 * mb)):$last" -t "$root:8300" -c "$root:Oblio-unfinished" "$DISK" >/dev/null
    final_names+=(-c "$boot:Oblio-boot" -c "$root:Oblio")
    reread_disk "$DISK"
    boot_part=$(part "$DISK" "$boot") root_part=$(part "$DISK" "$root")
}

partition_own() {
    efi_part=$EFI_PART boot_part=$BOOT_PART root_part=$ROOT_PART
    if [[ $(fs_of "$efi_part") == vfat ]]; then
        efi_new=no
    else
        # the type firmware looks for
        sgdisk -t "$(lsblk -dno PARTN "$efi_part" | tr -d ' '):ef00" "$DISK" >/dev/null
        reread_disk "$DISK"
    fi
}

prepare_disk() {
    msg "Preparing $DISK"
    efi_new=yes
    case $DISK_USE in
        erase) partition_all ;;
        free)  partition_free ;;
        parts) partition_own ;;
    esac
    [[ $efi_new == no ]] || { wipefs -qaf "$efi_part"; mkfs.vfat -F 32 -n EFI "$efi_part" >/dev/null; }
    wipefs -qaf "$boot_part" "$root_part"
    mkfs.ext4 -qF -L Oblio-boot "$boot_part"

    root_device=$root_part
    if [[ $ENCRYPT == yes ]]; then
        msg "Encrypting"
        # unlocking needs this much memory at every start: at most a quarter of what the computer has
        local quarter memory=1048576
        quarter=$(awk '/^MemTotal:/ {print int($2 / 4)}' /proc/meminfo)
        (( quarter >= memory )) || memory=$quarter
        printf %s "$LUKS_PASS" | cryptsetup luksFormat --type luks2 --pbkdf argon2id --pbkdf-memory "$memory" \
            --batch-mode --key-file - "$root_part"
        # discards: SSDs stay fast
        printf %s "$LUKS_PASS" | cryptsetup open --allow-discards --key-file - "$root_part" "$luks_name"
        root_device=/dev/mapper/$luks_name
    fi
    mkfs.btrfs -qf -L Oblio "$root_device"
}

mount_disk() {
    local s
    mkdir -p "$mnt"
    mount "$root_device" "$mnt"
    for s in "${subvolumes[@]}"; do btrfs -q subvolume create "$mnt/${s%%:*}"; done
    umount "$mnt"
    for s in "${subvolumes[@]}"; do
        mount --mkdir -o "$mount_options,subvol=${s%%:*}" "$root_device" "$mnt${s#*:}"
    done
    mount --mkdir "$boot_part" "$mnt/boot"
    mount --mkdir -o umask=0077 "$efi_part" "$mnt/boot/efi"
}

# stops the copying when the disk is gone or gives errors: left to itself, rsync can hang on it for good
watch_disk() {
    while sleep 2 && kill -0 $$ 2>/dev/null; do
        if [[ ! -b $DISK ]] || (( $(disk_errors) > errors_before )); then
            pkill -x rsync; sleep 2; pkill -9 -x rsync
            return 0
        fi
    done
}

copy_system() {
    msg "Copying Oblio (from a slow USB stick this takes a few minutes)"
    watch_disk &
    local watcher=$!
    rsync -aHAX --numeric-ids "$source_system/" "$mnt/"
    kill "$watcher" 2>/dev/null || true
    chmod 1777 "$mnt/var/tmp"
    chmod 750 "$mnt/.snapshots"
    local d
    for d in dev proc sys run; do mount --rbind --make-rslave "/$d" "$mnt/$d"; done
    # no services get started in here, as in Debian's installer
    printf '#!/bin/sh\nexit 101\n' > "$mnt/usr/sbin/policy-rc.d"
    chmod 755 "$mnt/usr/sbin/policy-rc.d"
}

# what the stick has and an installed system must not
remove_stick_parts() {
    msg "Removing the stick's own parts"
    local f
    for f in "${stick_files[@]}"; do
        rm -f "$mnt$f"
        rmdir --ignore-fail-on-non-empty "$mnt${f%/*}" 2>/dev/null || true
    done
    : > "$mnt/etc/machine-id"       # empty: a new one at the first start
    rm -f "$mnt/var/lib/dbus/machine-id" "$mnt/var/lib/systemd/random-seed" "$mnt/etc/resolv.conf"
    # older sticks carried the build's apt settings, which switch off apt's check that Debian's lists are recent
    rm -f "$mnt/etc/apt/apt.conf.d/99mmdebstrap"
    # NVMe's two ids for this computer, made as Debian makes them (older sticks carried the machine they were built on)
    rm -f "$mnt/etc/nvme/hostnqn" "$mnt/etc/nvme/hostid"
    if in_system dpkg-query -W nvme-cli >/dev/null 2>&1; then in_system dpkg-reconfigure -f noninteractive nvme-cli >/dev/null 2>&1 || true; fi     # only matters for network storage
    local -a there
    mapfile -t there < <(in_system dpkg-query -Wf '${Package} ${db:Status-Status}\n' "${stick_packages[@]}" 2>/dev/null |
        awk '$2 == "installed" {print $1}')
    (( ${#there[@]} == 0 )) || in_system apt-get -qq -y purge "${there[@]}" >/dev/null
}

configure_disks() {
    msg "Writing the disk settings"
    local s root
    root=$(uuid_of "$root_device")
    {
        echo "# <file system> <mount point> <type> <options> <dump> <pass>"
        for s in "${subvolumes[@]}"; do
            echo "UUID=$root ${s#*:} btrfs $mount_options,subvol=${s%%:*} 0 0"
        done
        echo "UUID=$(uuid_of "$boot_part") /boot ext4 noatime 0 2"
        echo "UUID=$(uuid_of "$efi_part") /boot/efi vfat umask=0077 0 1"
    } > "$mnt/etc/fstab"
    if [[ $ENCRYPT == yes ]]; then
        echo "$luks_name UUID=$(uuid_of "$root_part") none luks,discard" > "$mnt/etc/crypttab"
    fi
    # swap is only ever in memory (zram), so there is nothing to resume from
    echo RESUME=none > "$mnt/etc/initramfs-tools/conf.d/resume"
    # systemd would use any swap partition on this disk by itself: another system's, with its hibernated session in it, and
    # unencrypted. Everything Oblio mounts is in fstab
    mkdir -p "$mnt/etc/systemd/system-generators"
    ln -sf /dev/null "$mnt/etc/systemd/system-generators/systemd-gpt-auto-generator"
    # QEMU's standard graphics card: without its driver this early, the passphrase prompt is unreadable (Debian's installer
    # does the same)
    if [[ -d /sys/module/bochs ]]; then echo bochs >> "$mnt/etc/initramfs-tools/modules"; fi
}

configure_system() {
    msg "Setting language, keyboard, time zone and name"
    local l v
    : "${FORMATS:=$LOCALE}"
    for l in "$LOCALE" "$FORMATS"; do
        sed -i "s/^# *\(${l//./\\.} UTF-8\)$/\1/" "$mnt/etc/locale.gen"
    done
    in_system locale-gen >/dev/null
    {
        echo "LANG=$LOCALE"
        if [[ $FORMATS != "$LOCALE" ]]; then
            for v in ADDRESS IDENTIFICATION MEASUREMENT MONETARY NAME NUMERIC PAPER TELEPHONE TIME; do
                echo "LC_$v=$FORMATS"
            done
        fi
    } > "$mnt/etc/locale.conf"

    keyboard_settings > "$mnt/etc/default/keyboard"
    sed -i -e 's/^FONTFACE=.*/FONTFACE="Terminus"/' -e "s/^FONTSIZE=.*/FONTSIZE=\"$(console_font_size)\"/" \
        "$mnt/etc/default/console-setup"
    in_system setupcon --force --save-only      # also what the passphrase prompt uses

    # the country decides which Wi-Fi channels are allowed
    local country
    country=$(awk -v z="$TIMEZONE" '!/^#/ && $3 == z {print $1; exit}' "$mnt/usr/share/zoneinfo/zone.tab")
    if [[ -n $country ]]; then
        echo "options cfg80211 ieee80211_regdom=$country" > "$mnt/etc/modprobe.d/oblio-wifi-country.conf"
    fi

    ln -sf "/usr/share/zoneinfo/$TIMEZONE" "$mnt/etc/localtime"
    echo "$HOST_NAME" > "$mnt/etc/hostname"
    sed -i "/^127\.0\.1\.1/d; /^127\.0\.0\.1/a 127.0.1.1\t$HOST_NAME" "$mnt/etc/hosts"

    # incoming blocked, outgoing allowed; from the first start on (it can't be switched on in here)
    sed -i 's/^ENABLED=no$/ENABLED=yes/' "$mnt/etc/ufw/ufw.conf"

    # networks joined on the stick
    local f
    for f in /etc/NetworkManager/system-connections/*.nmconnection; do
        [[ -f $f ]] || continue
        # for any card, not only the one it was joined with
        install -m600 <(sed '/^interface-name=/d' "$f") "$mnt/etc/NetworkManager/system-connections/${f##*/}"
    done
}

# Terminus, sized for this screen
console_font_size() {
    local h
    h=$(cut -d, -f2 /sys/class/graphics/fb0/virtual_size 2>/dev/null) || h=1080
    if   (( h <= 1080 )); then echo 8x16
    elif (( h <= 1440 )); then echo 10x20
    elif (( h <= 2160 )); then echo 14x28
    else echo 16x32
    fi
}

create_user() {
    msg "Creating $USERNAME"
    in_system useradd -m -s /usr/bin/fish -G sudo,netdev,plugdev "$USERNAME"
    printf '%s:%s\n' "$USERNAME" "$USER_PASS" root "${ROOT_PASS:-$USER_PASS}" | in_system chpasswd
}

# nice to have, so nothing in here may stop the installation: what doesn't work is left out and told at the end
missing_parts=()        # what was asked for and isn't there
mok_code=""             # typed once at the blue screen after the restart, to approve the key NVIDIA's driver is signed with
install_parts() {
    local p
    local -a packages=()
    for p in $PARTS; do packages+=("oblio-$p"); done
    [[ $NVIDIA == yes || ${#packages[@]} -gt 0 ]] || return 0

    msg "Looking for the optional parts online"
    # this stick's way to the internet, only for now
    cp -L /etc/resolv.conf "$mnt/etc/resolv.conf" 2>/dev/null || true
    if ! in_system apt-get -qq -o APT::Update::Error-Mode=any update; then
        warn "no connection to the archives, so the optional parts are left out"
        missing_parts=("${packages[@]}")
        [[ $NVIDIA == no ]] || missing_parts+=(nvidia-driver)
    else
        for p in "${packages[@]}"; do add_part "$p" "$p"; done
        # the same step brings the newest kernel, so the driver is built for the one that starts
        [[ $NVIDIA == no ]] || add_part nvidia-driver linux-image-amd64 linux-headers-amd64 nvidia-driver
        if [[ " $PARTS " == *" printing "* && " ${missing_parts[*]} " != *" oblio-printing "* ]]; then
            in_system usermod -aG lpadmin "$USERNAME"      # may add printers
        fi
        in_system apt-get clean
    fi
    rm -f "$mnt/etc/resolv.conf"
}

# add_part NAME PACKAGE...: downloads everything first, so a lost connection leaves nothing half done
add_part() {
    local name=$1; shift
    msg "Adding $name"
    if in_system apt-get -qq -y -o Acquire::Retries=3 --download-only install "$@" >/dev/null &&
        in_system apt-get -qq -y install "$@" >/dev/null && { [[ $name != nvidia-driver ]] || nvidia_built; }; then
        return 0
    fi
    warn "$name couldn't be added; going on without it"
    missing_parts+=("$name")
    # not the kernel, which was there before
    [[ $name != nvidia-driver ]] || set -- nvidia-driver nvidia-kernel-dkms nvidia-kernel-support
    in_system dpkg --configure -a >/dev/null 2>&1 || true
    in_system apt-get -qq -y purge --autoremove "$@" >/dev/null 2>&1 || true
}

# dkms only warns when it can't build
nvidia_built() {
    local kernel
    kernel=$(ls "$mnt/lib/modules" | sort -V | tail -1)
    in_system modinfo -k "$kernel" nvidia-current >/dev/null 2>&1
}

# Secure Boot only starts signed drivers. dkms signed this one with a key made on this computer just now; the firmware's
# owner approves that key once, at the next start
approve_nvidia_key() {
    [[ $NVIDIA == yes && " ${missing_parts[*]} " != *" nvidia-driver "* ]] || return 0
    secure_boot_on || return 0
    msg "Preparing the approval of the NVIDIA driver's key"
    local code
    code=$(shuf -i 10000000-99999999 -n 1 --random-source=/dev/urandom)
    in_system mokutil --generate-hash="$code" > "$mnt/run/oblio-mok"
    # no time limit at that screen (it goes away after 10 seconds otherwise)
    if in_system mokutil --import /var/lib/dkms/mok.pub --hash-file /run/oblio-mok >/dev/null; then
        in_system mokutil --timeout -1 >/dev/null || true
        mok_code=$code
    else
        warn "the firmware didn't take the request to approve the key. NVIDIA's driver won't start before that is done"
    fi
    rm -f "$mnt/run/oblio-mok"
}

# nobody else's: empty, or left by a system that's gone
fallback_is_free() {
    local folder=$mnt/boot/efi/EFI/BOOT uuid
    [[ -e $folder/BOOTX64.EFI ]] || return 0
    uuid=$(sed -n 's/^search\.fs_uuid \([^ ]*\).*/\1/p' "$folder/grub.cfg" 2>/dev/null) || true
    [[ -n $uuid && ! -e /dev/disk/by-uuid/$uuid ]]
}

install_boot() {
    msg "Installing the boot loader"
    if [[ -n $KERNEL_ARGS ]]; then
        sed -i "s|^GRUB_CMDLINE_LINUX=.*|GRUB_CMDLINE_LINUX=\"$KERNEL_ARGS\"|" "$mnt/etc/default/grub"
    fi
    in_system update-initramfs -u -k all >/dev/null
    # for check_disk, right away: later it may be read back from the disk already
    sha256sum "$mnt"/boot/initrd.img-* > /run/oblio-boot-files
    local -a args=(--target=x86_64-efi --efi-directory=/boot/efi --uefi-secure-boot)
    # the fallback folder, EFI/BOOT, starts Oblio when firmware refuses or forgets its boot entry
    use_fallback=no
    if fallback_is_free; then use_fallback=yes; args+=(--force-extra-removable); fi
    in_system grub-install "${args[@]}" || {
        if [[ $use_fallback == yes ]]; then warn "the firmware didn't take a boot entry; using the fallback folder"
        else warn "the firmware didn't take a boot entry. Add one in its settings, for the file EFI/oblio/shimx64.efi"; fi
        in_system grub-install --no-nvram "${args[@]}"
    }
    # GRUB's updates keep that folder up to date too, or leave it alone too
    local keep=false
    if [[ $use_fallback == yes ]]; then
        keep=true
        # the signed GRUB in EFI/BOOT reads the grub.cfg next to it, or EFI/debian's, never EFI/oblio's
        cp "$mnt/boot/efi/EFI/oblio/grub.cfg" "$mnt/boot/efi/EFI/BOOT/grub.cfg"
    fi
    echo "grub-efi-amd64 grub2/force_efi_extra_removable boolean $keep" | in_system debconf-set-selections
    show_other_systems
    in_system update-grub
}

# Windows or another Linux on this computer gets its line in the boot menu. Debian's GRUB looks for other systems only
# when told to; Debian's own installer tells it when it finds one, and so does this. In a file of Oblio's own, which
# Debian's updates never touch (an edit of /etc/default/grub could make one of them ask about it). The stick doesn't count
others_found=no
show_other_systems() {
    local stick line dev
    local -a names=()
    stick=$(stick_disk)
    while IFS= read -r line; do
        dev=${line%%:*}; dev=${dev%%@*}
        [[ -n $stick && /dev/$(lsblk -dno PKNAME "$dev" 2>/dev/null) == "$stick" ]] && continue
        names+=("$(cut -d: -f2 <<< "$line")")
    done < <(in_system os-prober 2>/dev/null)
    (( ${#names[@]} > 0 )) || return 0
    others_found=yes
    echo "In the boot menu too: $(printf '%s, ' "${names[@]}" | sed 's/, $//')"
    mkdir -p "$mnt/etc/default/grub.d"
    cat > "$mnt/etc/default/grub.d/oblio-other-systems.cfg" <<'EOF'
# Written by Oblio's installer, which found another system on this computer (Windows, another Linux): GRUB looks for
# it at every update and lists it in the boot menu. Debian leaves this off unless told to; its own installer turns it
# on the same way. Delete this file (then: sudo update-grub) to leave other systems out of the menu.
GRUB_DISABLE_OS_PROBER=false
EOF
}

setup_snapshots() {
    msg "Setting up snapshots"
    in_system /usr/lib/oblio/setup-snapshots
}

# nobody should find out at the first start that something is missing
check_result() {
    msg "Checking the installed system"
    local kernel f
    local -a wrong=()
    kernel=$(basename "$(ls "$mnt"/boot/vmlinuz-* | sort -V | tail -1)"); kernel=${kernel#vmlinuz-}
    local -a files=(EFI/oblio/{shimx64.efi,grubx64.efi,grub.cfg})
    [[ $use_fallback == no ]] || files+=(EFI/BOOT/{BOOTX64.EFI,grubx64.efi,grub.cfg})
    for f in "${files[@]}"; do
        [[ -s $mnt/boot/efi/$f ]] || wrong+=("$f is missing")
    done
    grep -q "vmlinuz-$kernel .*subvol=@" "$mnt/boot/grub/grub.cfg" || wrong+=("the boot menu doesn't start kernel $kernel")
    [[ $others_found == no ]] || grep -q "^menuentry .*osprober" "$mnt/boot/grub/grub.cfg" ||
        wrong+=("the other system found on this computer isn't in the boot menu")
    in_system lsinitramfs "/boot/initrd.img-$kernel" > /run/oblio-initramfs || wrong+=("the startup files can't be read")
    ! grep -q "scripts/live" /run/oblio-initramfs || wrong+=("the startup files are still the stick's")
    if [[ $ENCRYPT == yes ]]; then
        grep -q "sbin/cryptsetup" /run/oblio-initramfs || wrong+=("the startup files can't unlock the disk")
        grep -q "kmap" /run/oblio-initramfs || wrong+=("the startup files don't know the keyboard layout")
    fi
    in_system findmnt --verify --tab-file /etc/fstab >/dev/null || wrong+=("/etc/fstab has mistakes")
    [[ -z $(in_system dpkg --audit) ]] || wrong+=("some packages aren't completely installed")
    [[ -s $mnt/etc/snapper/configs/root ]] || wrong+=("snapshots aren't set up")
    [[ $(in_system passwd -S "$USERNAME" | cut -d' ' -f2) == P && $(in_system passwd -S root | cut -d' ' -f2) == P ]] ||
        wrong+=("a password wasn't set")
    (( ${#wrong[@]} == 0 )) || die "$(printf '%s; ' "${wrong[@]}")"
}

finish() {
    msg "Finishing"
    # locate works from the first start: systemd's daily timer only runs the next night. The options are oblio-core's
    # own for that timer (plocate-updatedb.service.d/oblio.conf)
    if [[ -x $mnt/usr/sbin/updatedb.plocate ]]; then
        in_system /usr/sbin/updatedb.plocate --prune-bind-mounts no --add-prunepaths /.snapshots || warn "locate's index wasn't made: it will be the next night"
    fi
    rm "$mnt/usr/sbin/policy-rc.d"
    install -m600 "$log" "$mnt/var/log/oblio-install.log"
    find "$mnt/boot" -type f ! -name "vmlinuz-*" ! -name "initrd.img-*" -exec sha256sum {} + >> /run/oblio-boot-files
    grep -h "  boot/" "$mnt"/var/lib/dpkg/info/linux-image-*.md5sums > /run/oblio-kernel-files      # Debian's own sums
    umount -l "$mnt/dev" "$mnt/proc" "$mnt/sys" "$mnt/run"     # the stick's own, not the disk: whatever is in there may stay busy
    umount -R "$mnt"
    check_disk
    if [[ $ENCRYPT == yes ]]; then cryptsetup close "$luks_name"; fi
    if (( ${#final_names[@]} > 0 )); then
        sgdisk "${final_names[@]}" "$DISK" >/dev/null
        reread_disk "$DISK"
    fi
    sync
}

# reads everything back from the disk itself. A failing disk may take the data without complaint
check_disk() {
    msg "Reading it all back"
    sync
    echo 3 > /proc/sys/vm/drop_caches
    mount -o ro "$root_device" "$mnt"
    if ! btrfs scrub start -Bqr "$mnt" >/dev/null || ! btrfs device stats --check "$mnt" >/dev/null; then
        die "$DISK didn't keep what was written to it. It may be failing: don't trust it with your files"
    fi
    umount "$mnt"
    mount -o ro "$boot_part" "$mnt"
    mount -o ro "$efi_part" "$mnt/efi"
    if ! sed "s|  $mnt/boot/|  $mnt/|" /run/oblio-boot-files | sha256sum --check --quiet --strict >/dev/null ||
        ! sed "s|  boot/|  $mnt/|" /run/oblio-kernel-files | md5sum --check --quiet --strict >/dev/null; then
        die "$DISK didn't keep the startup files. It may be failing: don't trust it with your files"
    fi
    umount -R "$mnt"
    (( $(disk_errors) == errors_before )) || die "there were errors reading or writing $DISK"
}

run_install() {
    check_choices
    prepare_disk
    mount_disk
    copy_system
    remove_stick_parts
    configure_disks
    configure_system
    create_user
    install_parts
    install_boot
    approve_nvidia_key
    setup_snapshots
    check_result
    finish
}
