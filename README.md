<div align="center">

<img src="docs/images/icon.png" width="128" alt="MenuStats icon">

# MenuStats

**CPU, memory and disk in one compact macOS menu bar item.**<br>
Hover it for CPU, memory, disk, network and battery details. Free, open source, and well under 0.5% CPU.

[![Download](https://img.shields.io/github/v/release/misbahurbd/menu-stats?label=download&color=2ea44f)](https://github.com/misbahurbd/menu-stats/releases/latest)
[![macOS 12+](https://img.shields.io/badge/macOS-12%2B-000000?logo=apple&logoColor=white)](#install)
[![Apple silicon and Intel](https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-555555)](#install)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img src="docs/images/hero-light.png" width="640" alt="The MenuStats item in the macOS menu bar, with its popover open showing CPU, memory, disk, network and battery">
</picture>

</div>

## Features

- **Three readings in one item.** CPU, memory and disk, each as the share in use with a slim gauge that matches the number, without filling your menu bar.
- **Warns before trouble.** A gauge turns orange or red only when it's worth acting on: busy CPU, memory pressure, or a nearly full disk.
- **Hover for details.** A popover shows two minutes of CPU history, per-core load, memory pressure and swap, disk read/write, network speed, battery state and cycle count. Every capacity reads the same way: used, available, total.
- **Your choice of numbers.** In Settings, show memory and disk as % used, GB used, GB available, or any mix; hide CPU or the gauges; and pick which popover sections appear. Anything hidden is no longer read.
- **Click to keep it open.** It stays until you click elsewhere, with Settings, Activity Monitor and Quit buttons.
- **Light and dark.** It follows your menu bar and system appearance.
- **Works on every display.** It hovers and opens on whichever screen you use.
- **Light on your Mac.** Well under 0.5% of one core and about 15 MB of memory. It reads every 2 seconds, redraws only when a number changes, reads popover-only details only while the popover is open, and pauses while the screen sleeps.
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

Click MenuStats in the menu bar, click the gear, untick **Open at login**, click **Quit**, then drag **MenuStats** from Applications to the Trash.

## Usage

Each reading has a gauge on its left and a small label over its value. By default all three show how much is in use, so 80% always means 80% full; [Settings](#settings) can show sizes instead.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/states-dark.png">
  <img src="docs/images/states-light.png" width="520" alt="The MenuStats item when idle, while building, and during a heavy test run, with its gauges turning orange and red, and set to show memory used and free and disk free">
</picture>

| Reading | Orange: worth a look | Red: near the limit |
| --- | --- | --- |
| CPU | 75% busy | 90% busy |
| RAM | Memory pressure "warning" | Memory pressure "critical" |
| DISK | 90% full | 95% full |

RAM follows memory pressure rather than the percentage, because macOS deliberately fills spare memory with cached files: 85% used with normal pressure is healthy.

- **Hover** over the item to open the popover. It closes when the pointer leaves, and you can move onto it without it closing.
- **Click** the item to keep the popover open. Click anywhere else, or click the item again, to close it.
- **The gear** at the bottom of the popover opens [Settings](#settings).

<p align="center">
  <img src="docs/images/themes.png" width="720" alt="The MenuStats popover in light and dark appearance">
</p>

## Settings

Click the gear at the bottom of the popover. Changes apply at once and are remembered.

<p align="center">
  <img src="docs/images/settings.png" width="720" alt="MenuStats settings in light and dark: what the menu bar shows for CPU, memory and disk, gauges, popover sections, and Open at login">
</p>

| Setting | What it does |
| --- | --- |
| **Menu Bar: CPU, Memory, Disk** | Tick any of **% used**, **Used** and **Available**. Each one ticked gets its own slot, labelled `RAM`, `RAM USED`, `RAM FREE`, `DISK FREE` and so on. Untick all three to hide that metric |
| **Gauges** | The slim bar before each metric, always showing the share in use |
| **Popover sections** | Which of CPU, per-core load, Memory, Disk, Network and Battery the popover shows |
| **Open at login** | Starts MenuStats when you log in |

Nothing ticked for the menu bar leaves a small chart symbol, so you can still hover it for the popover. Hidden metrics and sections are no longer read at all, which makes MenuStats lighter still.

## What the numbers mean

Every section of the popover is laid out the same way: a title with a bar showing how full it is and the share in use, a chart where activity over the last two minutes matters (CPU, network), and labelled values underneath. Capacities always read **Used**, **Available** and **Total**, and used + available = total.

| Section | Values | Matches |
| --- | --- | --- |
| **CPU** | Share of all cores busy; **User** and **System** split it by who asked for the work. One small gauge per core shows a single busy core. **Load average** is the number of tasks running or waiting over the last minute: above your core count, work is queuing | Activity Monitor's CPU load, `uptime` |
| | **Thermal** is macOS's thermal state: at "Serious" or "Critical" your Mac slows itself down to cool. **Uptime** includes time asleep | `uptime` |
| **Memory** | **Used** is app memory, wired and compressed memory. **Available** is the rest, cached files included. **Pressure** is how hard macOS is working to find memory, and **Swap** is memory written to disk because RAM is full: growing swap makes your Mac slow | Activity Monitor's Memory tab |
| **Disk** | Space on your startup disk, counting space macOS can free up (purgeable) as available. **Read** and **Write** are current disk activity across all disks | Finder's "available" |
| **Network** | **Down** and **Up** speed over Wi-Fi and Ethernet; the chart shows download above the line and upload below, and **Peak** is the top of its scale | Activity Monitor's Network tab |
| **Battery** | Charge, status with time until full or empty, and **Cycles**, the charge cycle count. Shown only on Macs with a battery | System Information |

Memory uses binary gigabytes (GiB), as Activity Monitor does. Disk and network use decimal units, as Finder does.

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

Tools count memory and disk in different ways. MenuStats matches Activity Monitor for CPU and memory and Finder for disk; see [What the numbers mean](#what-the-numbers-mean). Activity Monitor shows network speed per process and in packets as well; MenuStats counts bytes on Wi-Fi and Ethernet only, so VPN and virtual machine traffic isn't counted twice.
</details>

## How it works

MenuStats is a small AppKit app in plain Swift, with no third-party code.

| File | Role |
| --- | --- |
| [`Sources/main.swift`](Sources/main.swift) | Starts the app as a menu bar-only (accessory) app |
| [`Sources/AppDelegate.swift`](Sources/AppDelegate.swift) | Schedules readings, keeps the history, handles hover, click and "Open at login" |
| [`Sources/Sampler.swift`](Sources/Sampler.swift) | Reads the numbers from the system |
| [`Sources/Model.swift`](Sources/Model.swift) | Warning levels, chart history, preferences, and how numbers are written |
| [`Sources/MenuBarImage.swift`](Sources/MenuBarImage.swift) | Draws the menu bar item: gauges, labels and values |
| [`Sources/StatsView.swift`](Sources/StatsView.swift) | Draws the popover: headers, bars, charts, values and controls |
| [`Sources/SettingsView.swift`](Sources/SettingsView.swift) | The popover's settings page |
| [`Sources/PanelWindow.swift`](Sources/PanelWindow.swift) | The rounded panel the popover opens in, below the menu bar item |

- **Every 2 seconds** (every second while the popover is open): **CPU** from `host_statistics`, **memory** from `host_statistics64`, **network** from one small `sysctl` per active Wi-Fi or Ethernet interface. Together they take about 15 µs.
- **Disk space** comes from `statfs` every 10 seconds; the purgeable part is slower to read (about 5 ms), so it's read once a minute.
- **Only while the popover is open:** per-core load (`host_processor_info`), disk read/write (IOKit block storage statistics), swap and load average (`sysctl`), battery (IOKit power sources, updated by notification).
- **Pushed, not polled:** memory pressure comes from a dispatch source and battery changes from a power source notification, so neither needs a timer.
- **Redraws:** drawing the menu bar item costs more than all the readings together, so it's redrawn only when a shown number or color changes. A one-point CPU wobble (4%, 5%, 4%) waits up to 10 seconds.
- **Open at login** is a per-user launch agent in `~/Library/LaunchAgents`, so it works on every supported macOS without signing.
- **Hover:** on macOS 26, Control Center draws a copy of every menu bar item on each display, so apps no longer get mouse-moved events for their item. MenuStats checks where the pointer is instead: ten times a second near the top of a screen, about three times a second elsewhere, a few comparisons each time. It finds clicks on the item through global click events, which need no permission.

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
