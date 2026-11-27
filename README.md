<div align="center">

# MenuStats

**CPU, RAM and disk in one compact macOS menu bar item.**<br>
Hover it to see the last minute of history. No dependencies, no permissions, well under 1% CPU.

[![macOS 12+](https://img.shields.io/badge/macOS-12%2B-000000?logo=apple&logoColor=white)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white)](Sources)
[![No dependencies](https://img.shields.io/badge/dependencies-none-2ea44f)](#how-it-works)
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
- **Click to keep it open.** It stays until you click elsewhere, with buttons to open Activity Monitor or quit.
- **Light and dark.** It follows your menu bar and system appearance.
- **Works on every display.** It hovers and opens on whichever screen you use.
- **Light on your Mac.** Three system calls a second, redraws only when a number changes, and pauses while the screen sleeps.
- **Private.** No network access, no analytics, and it needs no permissions.

## Install

### Requirements

- macOS 12 Monterey or later, on Apple silicon or Intel
- Apple's command line tools. Check with `xcode-select -p`; if it's missing, run `xcode-select --install`.

### Steps

```sh
git clone https://github.com/misbahurbd/menu-stats.git
cd menu-stats
./install.sh
```

The script builds MenuStats on your Mac (about a minute), installs it to `~/Applications/MenuStats.app`, and starts it now and at every login. Look at the right side of your menu bar.

> **Why build it instead of downloading an app?** An app downloaded from the internet must be signed and notarized by a paid Apple developer account, or macOS blocks it. An app you build yourself runs straight away, and you can read every line it runs.

### Update

```sh
cd menu-stats
git pull
./install.sh
```

### Uninstall

```sh
./uninstall.sh
```

It stops MenuStats and removes the app and its login item. Nothing else is left behind.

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

## How it works

MenuStats is a small AppKit app written in plain Swift with no third-party code.

| File | Role |
| --- | --- |
| [`Sources/main.swift`](Sources/main.swift) | Starts the app as a menu bar-only (accessory) app |
| [`Sources/AppDelegate.swift`](Sources/AppDelegate.swift) | Reads the numbers every second, keeps the history, and handles hover and click |
| [`Sources/MenuBarImage.swift`](Sources/MenuBarImage.swift) | Draws the menu bar item: gauges, labels and values |
| [`Sources/StatsView.swift`](Sources/StatsView.swift) | Draws the popover: charts, bars, captions and buttons |

- **CPU** comes from `host_statistics(HOST_CPU_LOAD_INFO)`, **RAM** from `host_statistics64(HOST_VM_INFO64)`, and **disk** from `statfs`. Together they take about a microsecond a second.
- **Purgeable disk space** is slower to read (about 5 ms), so it's read once a minute.
- **Swap** and **memory pressure** come from `sysctl`, and only while the popover is open.
- **Hover:** on macOS 26, Control Center draws a copy of every menu bar item on each display, so apps no longer get mouse-moved events for their item. MenuStats checks where the pointer is ten times a second instead, a few comparisons each time. It finds clicks on the item through global click events, which need no permission.

## Troubleshooting

<details>
<summary><b><code>xcrun: error: invalid active developer path</code></b></summary>

Apple's command line tools are missing. Run `xcode-select --install`, wait for it to finish, then run `./install.sh` again.
</details>

<details>
<summary><b>I can't see the item in the menu bar</b></summary>

- Check it's running: `launchctl list | grep menustats` should show a process number.
- On a MacBook with a notch, items that don't fit are hidden behind it. Quit a few other menu bar apps, or use a menu bar manager to make room.
- Run `./install.sh` again; it restarts MenuStats.
</details>

<details>
<summary><b>The popover doesn't open on hover</b></summary>

Rest the pointer on the item for a moment; it opens after a quarter of a second, so it doesn't flash as you pass by. Clicking the item always opens it. If neither works, run `./install.sh` again and [open an issue](https://github.com/misbahurbd/menu-stats/issues) with your macOS version.
</details>

<details>
<summary><b>The numbers differ from another app</b></summary>

Tools count memory and disk in different ways. MenuStats matches Activity Monitor for CPU and RAM and Finder for disk; see [What the numbers mean](#what-the-numbers-mean).
</details>

## Development

```sh
./install.sh                # build, install and restart after a change in Sources/
./scripts/screenshots.sh    # re-render the images in docs/images
```

The README images are rendered by [`scripts/screenshots`](scripts/screenshots/main.swift) from the app's own drawing code with sample numbers, so they always match what the app draws. Re-render them whenever you change how something looks.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE) © Misbahur Rahman
