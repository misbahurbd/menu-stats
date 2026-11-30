# Contributing to MenuStats

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

## Reporting a bug

[Open an issue](https://github.com/misbahurbd/menu-stats/issues) with:

- your macOS version (`sw_vers -productVersion`) and Mac model (Apple silicon or Intel)
- what you did, what you expected, and what happened
- a screenshot if it's about how something looks

## Making a change

1. Fork the repo and create a branch.
2. Edit the code in `Sources/`.
3. Run `./install.sh` to build it and try it in your own menu bar.
4. If you changed how something looks, run `./scripts/screenshots.sh` and commit the new images in `docs/images`.
5. Open a pull request that says what changed and why, with before and after screenshots for visual changes.

## Guidelines

- **No dependencies.** MenuStats uses only Apple's frameworks, so anyone can build it with the command line tools.
- **No permissions.** Don't add anything that needs Accessibility, Screen Recording or network access.
- **Stay light.** It runs all day: read only what's shown, redraw only when something changes, and keep anything slower than a syscall out of the 2-second tick. Details only the popover shows are read only while it is open. Check a change with `ps -o time= -p <pid>` over a few minutes, before and after.
- **Same conventions everywhere.** Use the helpers in `Sources/Model.swift`: percentages are the share in use, capacities read Used, Available and Total, and orange and red appear only at a level worth acting on.
- **Match the system.** Use system colours and fonts so it looks right in light and dark mode.
- **Plain comments.** Explain why, not what; follow the style in the existing files.
