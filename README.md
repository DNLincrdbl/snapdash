<div align="center">

<img src="docs/icon.png" width="112" alt="Snapdash icon">

# Snapdash

**A fast, native launcher for macOS.**<br>
Search, a real terminal, live window previews and system stats, one shortcut away.

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-111?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-AppKit-ff6b1a?style=flat-square)
![No telemetry](https://img.shields.io/badge/telemetry-none-111?style=flat-square)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.webp">
  <img src="docs/hero-light.webp" width="100%" alt="Snapdash on a MacBook Pro in the dark">
</picture>

</div>

## What it does

<table>
<tr>
<td width="50%" valign="top">
<img src="docs/search.jpg" width="100%" alt="Searching for blender">
<br><b>Search</b><br>
Apps, files, folders and commands in one list. It ignores accents (<code>fenykep</code> finds <code>Fénykép</code>), understands initials (<code>vsc</code>, <code>ae</code>) and learns what you open most.
</td>
<td width="50%" valign="top">
<img src="docs/terminal.jpg" width="100%" alt="Built-in terminal with running apps below">
<br><b>A real terminal</b><br>
Type <code>term</code> and press <kbd>Tab</kbd>. Your own zsh with your own config, plus a header with the folder, git status, the running command and its time. Start a dev server and its <code>localhost</code> link appears.
</td>
</tr>
<tr>
<td width="50%" valign="top">
<img src="docs/layout.jpg" width="100%" alt="Layout settings">
<br><b>Your layout</b><br>
Show only the panels you want, or go compact: just a search bar until you type.
</td>
<td width="50%" valign="top">
<img src="docs/settings.jpg" width="100%" alt="Appearance settings">
<br><b>Themes</b><br>
Black Glass, Graphite, Ember, Light Glass or your system's look, with an accent color and adjustable transparency.
</td>
</tr>
<tr>
<td width="50%" valign="top">
<img src="docs/search-settings.jpg" width="100%" alt="Search settings">
<br><b>Your search</b><br>
Turn files or web suggestions off, rebuild the index, or clear what Snapdash has learned.
</td>
<td width="50%" valign="top">
<img src="docs/menu-bar.jpg" width="100%" alt="Snapdash menu in the menu bar">
<br><b>Menu bar</b><br>
Click <img src="docs/menu-bar-icon.png" height="18" align="top" alt="the Snapdash icon"> to change the shortcut, turn the <kbd>⌘</kbd> <kbd>Tab</kbd> switcher on or off, or launch at login.
</td>
</tr>
</table>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/search-light.jpg">
  <img src="docs/search-dark.jpg" width="100%" alt="Snapdash with favorites, search, system stats and running apps">
</picture>

**A better <kbd>⌘</kbd> <kbd>Tab</kbd>.** Every open window, large and side by side. Keep <kbd>⌘</kbd> held, move with <kbd>Tab</kbd>, the arrow keys or the mouse, and let go to switch.

**App strip.** Running apps also float below the panel with previews of their windows. Swipe sideways with two fingers or use the arrow keys.

**Favorites.** Your most used apps, or your own picks, on the left. <kbd>⌘</kbd> <kbd>1</kbd>–<kbd>7</kbd> opens them.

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
| <kbd>⌘</kbd> <kbd>D</kbd> | Add or remove a favorite app |
| <kbd>⌘</kbd> <kbd>1</kbd>–<kbd>7</kbd> | Open a favorite |
| <kbd>⌘</kbd> <kbd>,</kbd> | Settings |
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

| In the window switcher | |
|---|---|
| <kbd>⌘</kbd> <kbd>Tab</kbd>, <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>Tab</kbd> | Next, previous window |
| <kbd>←</kbd> <kbd>→</kbd> <kbd>↑</kbd> <kbd>↓</kbd> | Move |
| <kbd>Q</kbd> | Quit the selected app |
| <kbd>esc</kbd> | Cancel |

## Why it's fast

File names live in memory as packed byte arrays, so a search never touches the index on disk. In a synthetic benchmark with about 307,000 files, most queries took 2 to 6 ms.

It is quiet in the background too: stats and window previews only update while the panel is open, and the animation clock stops as soon as nothing moves.

## Privacy

Snapdash has no network code, no analytics and no account. Web searches and links open in your browser. Commands you run in the terminal can of course use the network.

- **Files:** only names and folders are indexed, never contents. The index stays in memory.
- **Window previews:** need Screen Recording permission. They stay in memory and are never saved.
- **Keyboard:** replacing <kbd>⌘</kbd> <kbd>Tab</kbd> needs Accessibility permission. Key presses pass through Snapdash so it can catch that shortcut. They are never stored or sent anywhere. The code is in [`KeyTap.swift`](Sources/KeyTap.swift).
- **Usage history:** what you open is stored unencrypted in `~/Library/Application Support/Snapdash/usage.json`, so results can be ranked. Delete it any time.

## Good to know

- If Snapdash quits, the standard <kbd>⌘</kbd> <kbd>Tab</kbd> comes back by itself.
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
