// MenuStats: CPU, memory and disk in one compact macOS menu bar item.
//
// Each metric is a slim vertical gauge plus a tiny label over its value. By default every value is the
// same kind of number, the share in use (Settings can add or swap in GB used and GB available):
//   CPU  busy share of all cores (Activity Monitor's CPU load)
//   RAM  memory used (Activity Monitor's "Memory Used") as a share of physical memory
//   DISK space used on the startup disk, counting purgeable space as available (as Finder does)
// A gauge turns orange or red when it is worth acting on: CPU at 75% / 90%, memory at warning /
// critical memory pressure, disk at 90% / 95% full.
// Hovering the item shows a popover with CPU, memory, disk, network and battery details until the
// pointer leaves; clicking pins it open until the next click elsewhere. Its gear opens Settings: what
// the menu bar shows and which popover sections appear. Hidden metrics are not read at all.
//
// Hover is found by checking the pointer position (ten times a second near the top of a screen, about
// three elsewhere), since on macOS 26 the menu bar item is drawn by Control Center and the app gets no
// mouse-moved events for it.
//
// Cost: readings every 2 s while the popover is closed (every second while it is open), a few syscalls
// each (Sampler.swift). Redrawing the menu bar item costs more than all the readings together, so it
// only happens when a shown number or color changes. Readings that only the popover shows are taken
// only while it is open, memory pressure and battery changes are pushed by the system instead of
// polled, and everything stops while the screens sleep or another user is logged in.
import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
