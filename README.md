# oblio-installer

Everything it takes to put Oblio on a computer: the ISO (download it, or build it yourself), getting it onto a USB
stick, and the installer on that stick.

**Development preview.** This installs Oblio's base system, with a text login. The desktop isn't stable yet, so it's
something you [add yourself](#4-the-desktop-if-you-want-it).
Only for trying it out, on a computer whose disk you can spare.

## 1. The ISO

### Download it

From [Releases](https://github.com/oblio-os/oblio-installer/releases): `oblio-installer-DATE-amd64.iso`. Each
release is named by its date and holds Debian 13 as it was that day.

**Check your download.** Oblio's archive vouches for every release with its key, so you know the ISO is the one
built here, unchanged. In a terminal, in the folder where the ISO is:

```sh
cd ~/Downloads                                # or wherever you saved the ISO
curl -O https://oblio-os.github.io/oblio-archive/oblio-archive-keyring.asc
gpg --import oblio-archive-keyring.asc       # shows: Oblio Archive Key
gpg --fingerprint "Oblio Archive Key"         # must be 0C2D 4988 F252 36E4 9F1E  1ECD 6E4D 1AEB 58A4 B43C
curl -O https://oblio-os.github.io/oblio-archive/installer/SHA256SUMS
curl -O https://oblio-os.github.io/oblio-archive/installer/SHA256SUMS.sign
gpg --verify SHA256SUMS.sign SHA256SUMS      # must say: Good signature from "Oblio Archive Key"
sha256sum --check --ignore-missing SHA256SUMS   # must say: OK
```

The same fingerprint is on [the archive's page](https://oblio-os.github.io/oblio-archive/). A warning that the key
"is not certified with a trusted signature" is normal: it means you haven't signed the key yourself.

### Or build it yourself

On Linux with Docker. It takes about 10 minutes and gives the same ISO, to the byte, as the release with the same
date, as long as Oblio's archive still holds the same Oblio packages (it keeps only the newest of each):

```sh
git clone https://github.com/oblio-os/oblio-installer && cd oblio-installer
git checkout vDATE          # a release's tag, e.g. v2026.12.22
tools/deb-build             # the installer's package
iso/build                   # the ISO, in build/
iso/source                  # optional: the source of everything on it, in build/
```

Everything on the ISO is checked by apt against its publisher's signature: Debian's packages come from
[snapshot.debian.org](https://snapshot.debian.org) as they were on the release's date, Oblio's from its signed
archive. `iso/build` explains each step.

### Its source

Each release also carries the source code of everything on the ISO, for exactly the versions on it:
`oblio-installer-DATE-source.tar.part1`, `part2`... Put them back together with
`cat oblio-installer-DATE-source.tar.part* | tar -x`. The list of what's inside is `oblio-installer-DATE-source.list`.

## 2. Onto a USB stick

Any USB stick of 2 GB or more. **Writing the ISO erases what's on the stick.** Unplug other USB drives first, so you
can't pick the wrong one.

**With [Ventoy](https://www.ventoy.net)** (Linux or Windows; tested with Ventoy 1.1.19). Install Ventoy on the stick
once, with Secure Boot support switched on. After that, copy the ISO onto the stick like any file; other ISOs can
stay next to it.

**Or write it directly** (Linux):

```sh
lsblk -d -o NAME,SIZE,MODEL,TRAN      # find the stick: TRAN says usb, and the size matches
sudo dd if=oblio-installer-DATE-amd64.iso of=/dev/sdX bs=4M status=progress conv=fsync    # sdX: the stick
```

Then eject the stick properly and wait until it's done.

## 3. Installing

**What the computer needs:** a 64-bit PC (x86-64) that starts in UEFI mode, which nearly all from the last ten years
do, with Secure Boot on or off. 24 GB of disk for Oblio, and 2 GB of memory. Internet is only needed for the optional
parts and NVIDIA's driver; Wi-Fi works.

1. Plug in the stick, switch the computer on, and keep tapping the boot menu key: often F12 (Lenovo, Dell, Acer),
   F9 (HP), Esc or F8 (Asus), F11 (MSI). Pick the USB stick; if it's listed twice, the one with "UEFI".
2. **With Ventoy and Secure Boot on**, a blue "Security Violation" screen comes the first time. It's normal, and only
   once per computer: Enter on OK, any key within 10 seconds, `Enroll key from disk`, `VTOYEFI`,
   `ENROLL_THIS_KEY_IN_MOKMANAGER.cer`, `Continue`, `Yes`, `Reboot`. Then start from the stick again, pick the ISO in
   Ventoy's list, then `Boot in normal mode`.
3. The installer opens by itself. The screen can stay black for up to a minute before it does.
4. It asks, one screen at a time: Wi-Fi if there's no cable, keyboard, language, time zone, the disk, encryption,
   optional parts, NVIDIA's driver (only with such a card), your name and password. **Nothing changes on the disk
   until the summary**, where you confirm by typing the disk's name. Esc goes back.
5. Restart, and take the stick out once the screen goes dark.

The disk: erase all of it, use the free space next to another system (Windows or Linux stays as it is), or pick the
partitions yourself. The stick you started from is never offered.

**NVIDIA's driver** needs one more step when Secure Boot is on: the installer shows an 8-digit code at the end. After
the restart a blue screen asks for it, once: `Enroll MOK`, `Continue`, `Yes`, the code, `Reboot`.

**After the first start**, get the newest updates: `sudo oblio-update`. If something goes wrong, the installer stops and says
what; the details are in `/var/log/oblio-install.log`. Trying again is safe: an install that was cut short is
cleaned up by the next one.

## 4. The desktop, if you want it

It's a work in progress and can break at any time. On the installed system, with internet:

```sh
oblio-next on       # follow Oblio's newest work, and install the desktop with a terminal, a file manager and Firefox
oblio-desktop       # start it, from the text screen
```

`oblio-next update` gets the newest version, and `oblio-next off` takes the desktop away and brings you back to stable.

## How it's made

| Part | What it does |
|---|---|
| `oblio-install` | the command: gets the choices, then starts the engine |
| `choices.sh` | the choices: names, defaults, what can be picked, what isn't allowed. Changes nothing |
| `screens/` | the questions, one file per screen. Only asks, never touches the disk |
| `engine.sh` | the install steps. The only part that changes a disk, and it never asks |
| `stick/` | opens the installer by itself on the stick |
| `iso/` | builds the ISO (`iso/build`) and gathers its source (`iso/source`) |
| `debian/`, `tools/` | the installer's package (it lives on the stick only: an installed system doesn't keep it), and the release |

The installer copies the system the stick runs, so what gets installed is exactly what was tested. Afterwards it
removes everything that belongs to the stick only (the installer, its tools) and gives the computer its own ids.

`oblio-install --answers FILE` takes every choice from a file (the names in `choices.sh`) and asks nothing.
**It erases the disk the file names.**

**A release** is a tag `vDATE` matching `debian/changelog` (the version is the date, e.g. `2026.12.22`). GitHub
builds the ISO and its source and publishes them as a pre-release, with the lines that
[oblio-archive](https://github.com/oblio-os/oblio-archive) needs to vouch for them. The archive's key never comes
here.

Licence: GPL-3.0-or-later.
