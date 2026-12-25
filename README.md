<div align="center">

<img src="docs/icon.png" width="112" alt="Snapdash icon">

# Snapdash

**A fast, native launcher for macOS.**<br>
Search, a real terminal, live window previews and system stats, one shortcut away.

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-111?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-AppKit-ff6b1a?style=flat-square)
![No telemetry](https://img.shields.io/badge/telemetry-none-111?style=flat-square)

<!-- Add real screenshots here:
<img src="docs/search.png" width="860" alt="Search">
-->

</div>

## What it does

**Search.** Apps, files, folders and commands in one list. It ignores accents (`fenykep` finds `Fénykép`), understands initials (`vsc`, `ae`) and learns what you open most.

**A real terminal.** Type `term` and press <kbd>Tab</kbd>. Your own zsh with your own config, plus a header that shows the folder, git status, the running command and how long it has been going. Start a dev server and its `localhost` link appears.

**Window switcher.** Running apps float below the panel with previews of their windows. Swipe sideways with two fingers or use the arrow keys.

**System stats.** CPU, memory and GPU load with temperatures.

**App grid.** Type `apps` for every app, grouped by category.

**Small things.** `1200+27%` calculates, `yt lofi` searches YouTube, `github.com` just opens.

## Install

You need macOS 26 or later and the Xcode command line tools.

```bash
git clone https://github.com/DNLincrdbl/snapdash.git
cd snapdash
bash build.sh
```

The script builds the app, puts it in `~/Applications` and starts it. Press <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>Space</kbd>.

To use <kbd>⌘</kbd> <kbd>Space</kbd>, turn off Spotlight's shortcut in System Settings, then pick it from Snapdash's menu bar icon.

> [!TIP]
> If you have an Apple Development certificate, the script signs with it, so macOS remembers your permissions between builds. Without one, it asks again after every build.

## Shortcuts

| Anywhere in the panel | |
|---|---|
| <kbd>↩</kbd> | Open |
| <kbd>⌘</kbd> <kbd>↩</kbd> | Show in Finder |
| <kbd>⌘</kbd> <kbd>K</kbd> | Actions |
| <kbd>⌘</kbd> <kbd>C</kbd> | Copy path or result |
| <kbd>⌘</kbd> <kbd>T</kbd> | Open the selected folder in the terminal |
| <kbd>←</kbd> <kbd>→</kbd> | Switch between running apps (when the search field is empty) |

| In the terminal | |
|---|---|
| <kbd>esc</kbd> <kbd>esc</kbd>, <kbd>⌘</kbd> <kbd>W</kbd> | Back to search, commands keep running |
| <kbd>⌫</kbd> on an empty line | Back to search |
| <kbd>⌘</kbd> <kbd>A</kbd> | Select the line you are typing, not the whole screen |
| <kbd>⌘</kbd> <kbd>T</kbd>, <kbd>⌘</kbd> <kbd>1</kbd>–<kbd>9</kbd> | New tab, switch tab |
| <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>W</kbd> | Close the tab and stop what runs in it |
| <kbd>⌘</kbd> <kbd>K</kbd> | Clear |

## Why it's fast

File names live in memory as packed byte arrays, so a search never touches the index on disk. In a synthetic benchmark with about 307,000 files, most queries took 2 to 6 ms.

It is quiet in the background too: stats and window previews only update while the panel is open, and the animation clock stops as soon as nothing moves.

## Privacy

Snapdash has no network code, no analytics and no account. Web searches and links open in your browser. Commands you run in the terminal can of course use the network.

- **Files:** only names and folders are indexed, never contents. The index stays in memory.
- **Window previews:** need Screen Recording permission. They stay in memory and are never saved.
- **Usage history:** what you open is stored unencrypted in `~/Library/Application Support/Snapdash/usage.json`, so results can be ranked. Delete it any time.

## Good to know

- Quitting Snapdash stops everything running in its terminals. It asks first.
- Temperatures come from undocumented macOS interfaces. If an update removes them, the numbers disappear and the rest keeps working.
- Shell integration (git status, <kbd>⌘</kbd> <kbd>A</kbd>, timers) needs zsh.
- This is a young personal project. It has not had an independent security review.

## Credits

The terminal engine is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) 1.21.0 by Miguel de Icaza and contributors, MIT licensed. A copy is in [`Vendor/SwiftTerm`](Vendor/SwiftTerm).

---

<div align="center">

Made by [NOCTRA](https://noctra.hu)

</div>
