<div align="center">

<img src="docs/images/icon.png" width="128" alt="MenuStats icon">

# MenuStats

**CPU, RAM and disk in one compact macOS menu bar item.**<br>
Hover it to see the last minute of history. Free, open source, and well under 1% CPU.

[![Download](https://img.shields.io/github/v/release/misbahurbd/menu-stats?label=download&color=2ea44f)](https://github.com/misbahurbd/menu-stats/releases/latest)
[![macOS 12+](https://img.shields.io/badge/macOS-12%2B-000000?logo=apple&logoColor=white)](#install)
[![Apple silicon and Intel](https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-555555)](#install)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img src="docs/images/hero-light.png" width="640" alt="The MenuStats item in the macOS menu bar, with its popover open showing CPU and memory charts and disk usage">
</picture>

</div>

## Features

- **Three readings in one item.** CPU busy %, RAM used and disk free, each with a slim gauge, without filling your menu bar.
- **Warns before trouble.** A gauge turns orange at 75% and red at 90%, so you see memory or disk running out before your Mac slows down.
- **Hover for details.** A popover shows the last 60 seconds of CPU and memory, the user/system split, load average, swap, memory pressure and disk use.
- **Click to keep it open.** It stays until you click elsewhere, with Activity Monitor and Quit buttons and an "Open at login" switch.
- **Light and dark.** It follows your menu bar and system appearance.
- **Works on every display.** It hovers and opens on whichever screen you use.
- **Light on your Mac.** Three system calls a second, redraws only when a number changes, and pauses while the screen sleeps.
- **Private.** No network access, no analytics, and it needs no permissions.

## Install

Works on macOS 12 Monterey or later, on Apple silicon and Intel.

1. **[Download MenuStats](https://github.com/misbahurbd/menu-stats/releases/latest)**: get the `.dmg` file under **Assets**.
2. Open the `.dmg` and drag **MenuStats** into **Applications**.
3. Open **MenuStats** from Applications. It appears at the right of your menu bar and opens at every login.

### The first time you open it

MenuStats is free, so it isn't signed with a paid Apple developer account, and macOS asks you to confirm it once:

1. Open MenuStats. macOS says it can't verify the app; click **Done**.
2. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to MenuStats.
3. Confirm, and MenuStats starts. You won't be asked again.

<details>
<summary>Prefer Terminal? One command does the same.</summary>

```sh
xattr -dr com.apple.quarantine /Applications/MenuStats.app && open /Applications/MenuStats.app
```
</details>

### Update

Click MenuStats in the menu bar, click **Quit**, then download the new `.dmg` and drag MenuStats into Applications again, replacing the old one.

### Uninstall

Click MenuStats in the menu bar, untick **Open at login**, click **Quit**, then drag **MenuStats** from Applications to the Trash.

## Usage

Each reading has a gauge on its left and a small label over its value.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/states-dark.png">
  <img src="docs/images/states-light.png" width="520" alt="The MenuStats item when idle, while building, and during a heavy test run, with its gauges turning orange and red">
</picture>

| Gauge colour | Meaning |
| --- | --- |
| Normal | Below 75% |
| Orange | 75% or more: worth keeping an eye on |
| Red | 90% or more: close to the limit |

- **Hover** over the item to open the popover. It closes when the pointer leaves, and you can move onto it without it closing.
- **Click** the item to keep the popover open. Click anywhere else, or click the item again, to close it.
- **Open at login** in the popover turns starting with your Mac on or off.

<p align="center">
  <img src="docs/images/themes.png" width="720" alt="The MenuStats popover in light and dark appearance">
</p>

## What the numbers mean

| Reading | What it shows | Matches |
| --- | --- | --- |
| **CPU** | How busy all cores are together over the last second, from 0 to 100% | Activity Monitor's CPU load |
| **RAM** | Memory in use: app memory, wired and compressed | Activity Monitor's "Memory Used" |
| **DISK** | Free space on your startup disk, including space macOS can free up | Finder's "available" |
| **Load** | Average number of tasks running or waiting over the last minute; above your core count means work is queuing | `uptime` |
| **Swap** | Memory written to disk because RAM is full; growing swap makes your Mac slow | Activity Monitor's "Swap Used" |
| **Pressure** | How hard macOS is working to find memory: normal, warning or critical | Activity Monitor's memory pressure graph |

RAM uses binary gigabytes (GiB), as Activity Monitor does. Disk uses decimal gigabytes, as Finder does.

## Troubleshooting

<details>
<summary><b>macOS says MenuStats "can't be opened" or is "damaged"</b></summary>

That's macOS checking for a paid developer signature, which MenuStats doesn't have. Follow [The first time you open it](#the-first-time-you-open-it).
</details>

<details>
<summary><b>I can't see the item in the menu bar</b></summary>

- On a MacBook with a notch, items that don't fit are hidden behind it. Quit a few other menu bar apps, or use a menu bar manager to make room.
- Check it's running: open Activity Monitor and search for MenuStats. If it isn't there, open it again from Applications.
</details>

<details>
<summary><b>The popover doesn't open on hover</b></summary>

Rest the pointer on the item for a moment; it opens after a quarter of a second, so it doesn't flash as you pass by. Clicking the item always opens it. If neither works, [open an issue](https://github.com/misbahurbd/menu-stats/issues) with your macOS version.
</details>

<details>
<summary><b>The numbers differ from another app</b></summary>

Tools count memory and disk in different ways. MenuStats matches Activity Monitor for CPU and RAM and Finder for disk; see [What the numbers mean](#what-the-numbers-mean).
</details>

## How it works

MenuStats is a small AppKit app in plain Swift, with no third-party code.

| File | Role |
| --- | --- |
| [`Sources/main.swift`](Sources/main.swift) | Starts the app as a menu bar-only (accessory) app |
| [`Sources/AppDelegate.swift`](Sources/AppDelegate.swift) | Reads the numbers every second, keeps the history, handles hover, click and "Open at login" |
| [`Sources/MenuBarImage.swift`](Sources/MenuBarImage.swift) | Draws the menu bar item: gauges, labels and values |
| [`Sources/StatsView.swift`](Sources/StatsView.swift) | Draws the popover: charts, bars, captions and controls |

- **CPU** comes from `host_statistics(HOST_CPU_LOAD_INFO)`, **RAM** from `host_statistics64(HOST_VM_INFO64)`, and **disk** from `statfs`. Together they take about a microsecond a second.
- **Purgeable disk space** is slower to read (about 5 ms), so it's read once a minute.
- **Swap** and **memory pressure** come from `sysctl`, and only while the popover is open.
- **Open at login** is a per-user launch agent in `~/Library/LaunchAgents`, so it works on every supported macOS without signing.
- **Hover:** on macOS 26, Control Center draws a copy of every menu bar item on each display, so apps no longer get mouse-moved events for their item. MenuStats checks where the pointer is ten times a second instead, a few comparisons each time. It finds clicks on the item through global click events, which need no permission.

## Build from source

For developers who want to change MenuStats. You need Apple's command line tools (`xcode-select --install`).

```sh
git clone https://github.com/misbahurbd/menu-stats.git
cd menu-stats
./install.sh      # build for this Mac, install to ~/Applications, start now and at login
./uninstall.sh    # remove it again
```

Run `./install.sh` again after a `git pull` or a change in `Sources/`. It replaces any copy installed from the DMG.

| Script | What it does |
| --- | --- |
| `scripts/build-dmg.sh` | Builds `dist/MenuStats-<version>.dmg` with a universal (Apple silicon + Intel) app |
| `scripts/screenshots.sh` | Re-renders the README images in `docs/images` from the app's own drawing code |
| `scripts/make-icon.sh` | Re-renders the app icon in `Resources/AppIcon.icns` |

To release a new version: update `VERSION`, run `scripts/build-dmg.sh`, and attach the `.dmg` to a new [GitHub release](https://github.com/misbahurbd/menu-stats/releases).

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE) © Misbahur Rahman
