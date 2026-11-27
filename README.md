# MenuStats

CPU, RAM and disk in one compact item in the macOS menu bar, updated every second.

- **Menu bar:** a small gauge for each, with its value: CPU busy %, RAM used, disk free. A gauge turns orange at 75% and red at 90%.
- **Hover:** a popover shows the last minute of CPU and memory, user/system split, load, swap, memory pressure, and disk.
- **Click:** keeps the popover open until you click elsewhere. It has buttons for Activity Monitor and Quit.

It uses almost no CPU (well under 1%) and needs no permissions.

## Install

Needs macOS 12 or later and Apple's command line tools (`xcode-select --install` if you don't have them).

```sh
git clone https://github.com/misbahurbd/menu-stats.git
cd menu-stats
./install.sh
```

It builds the app on your Mac into `~/Applications/MenuStats.app` and starts it now and at every login. Building it yourself means macOS doesn't block it as an app from an unknown developer.

To update, run `git pull && ./install.sh` in the same folder.

## Uninstall

```sh
./uninstall.sh
```

It stops the app and removes it and its login item.

## What it measures

- **CPU:** how busy all cores are together since the last second, the same as Activity Monitor's CPU load.
- **RAM:** memory used, the same as Activity Monitor's "Memory Used" (app memory, wired and compressed).
- **Disk:** free space on the startup disk, counting purgeable space, the same as Finder.
