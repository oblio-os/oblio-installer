# oblio-installer

Installs Oblio from its USB stick onto a disk, by copying the system the stick runs. No internet needed,
except for the optional parts and NVIDIA's driver.

| Part | What it does |
|---|---|
| `oblio-install` | the command: gets the choices, then starts the engine |
| `choices.sh` | the choices: names, defaults, what can be picked, what isn't allowed. Changes nothing |
| `screens/` | the questions, one file per screen. Only asks, never touches the disk |
| `engine.sh` | the install steps. The only part that changes a disk, and it never asks |
| `stick/` | opens the installer by itself on the stick |
| `debian/`, `tools/` | the package (only for the stick; the installed system doesn't keep it) |

`oblio-install --answers FILE` takes every choice from a file (the names in `choices.sh`) and asks nothing.
**It erases the disk the file names.**

It can erase a whole disk, use the free space next to another system, or use partitions you pick.
