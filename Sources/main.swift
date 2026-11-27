// MenuStats: CPU, RAM and disk in one compact macOS menu bar item, refreshed every second.
//
// Each metric is a slim vertical gauge plus a tiny label over its value:
//   CPU  busy share of all cores since the previous tick (Activity Monitor's CPU load)
//   RAM  memory used (Activity Monitor's "Memory Used"); gauge = share of physical RAM
//   DISK free space, Finder-accurate; gauge = share of the disk in use
// A gauge turns orange from 75% and red from 90%.
// Hovering the item shows a popover with the last minute of CPU and memory, swap, memory pressure
// and disk, until the pointer leaves; clicking pins it open until the next click elsewhere.
//
// Hover is found by checking the pointer position ten times a second (a few comparisons each), since
// on macOS 26 the menu bar item is drawn by Control Center and the app gets no mouse-moved events for it.
//
// Cost per tick is three syscalls (~1 µs total): host_statistics for CPU, host_statistics64 for RAM,
// statfs for disk. The Finder-accurate free space (which counts purgeable space) costs ~5 ms and wakes
// the CacheDelete daemon, so it is read once a minute and its purgeable share is added to statfs.
// The image is only redrawn when what it shows changes, the popover only while it is open, and the
// timer stops while the screen sleeps.
import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
