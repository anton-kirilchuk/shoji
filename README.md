<div align="center">

<img src="docs/icon.png" width="112" height="112" alt="Shoji">

# Shoji

**Share your whole screen in a call — minus the apps nobody else should see.**

Not a blurred overlay. Not a cropped region. A real, complete desktop —
menu bar, wallpaper, Dock, every window — with the apps you picked simply absent.

[![Download](https://img.shields.io/badge/Download-Shoji.zip-2ea44f?style=for-the-badge)](https://github.com/anton-kirilchuk/shoji/releases/latest)

[![macOS](https://img.shields.io/badge/macOS-14%2B-000?logo=apple)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

</div>

<img src="docs/hero.gif" alt="A document disappears from the shared window while staying on screen">

<img src="docs/hero.svg" alt="Your screen vs what they see">

---

## The problem

You're on a call with a client. You share your **entire screen** — because that's
what people expect, and because sharing a single window looks evasive and keeps
breaking when you switch apps.

So they get everything. Your notes. Your chat with a coworker about them.
Your terminal. The other client's invoice you had open five minutes ago.

Existing answers all fail the same way:

| Approach | Why it fails |
| --- | --- |
| Share one window | Switch apps and the share goes blank. Looks like you're hiding something. |
| Blur / cover tools | A visible black rectangle screams "something is here". |
| Mirror apps | They composite their own picture — no menu bar, no Dock. Doesn't look like a Mac. |
| Second display | Costs money, and you still have to drag windows around all day. |

## What Shoji does

Shoji opens one window that shows **your real desktop, minus chosen apps**.
You share that window. To everyone else it is simply your computer.

- ✅ Menu bar, clock, status icons — real
- ✅ Wallpaper and desktop files — real
- ✅ Dock — real, and **rebuilt without the hidden apps' icons**
- ✅ Everything else you do — live, up to 60 fps
- 🚫 The apps on your hide list — gone, as if they were never launched

Hiding is done by the capture engine itself (`SCContentFilter`), so there is
nothing to cover up and nothing to leak at the edges.

### The Dock problem, solved

macOS draws the Dock itself, so a hidden app's **icon stays visible** — which
gives the whole thing away. Shoji rebuilds that strip of the frame: it reads
the Dock's real geometry, drops the icons of hidden apps, slides the remaining
pieces toward the centre, and fills the freed edges with the wallpaper next to
the Dock. The Dock simply becomes narrower, exactly as if those apps weren't running.

<img src="docs/dock.png" alt="Real Dock on top, what viewers see below">

*Top: the real Dock. Bottom: the same Dock in the shared frame — two apps and
their minimised windows are gone, no seam, no gap.*

### Mission Control is handled too

Swipe up with three fingers and macOS — not your apps — draws the window tiles.
A hidden app leaves an empty frame with its name under it. Shoji detects that
moment and **freezes the shared frame** on the last calm picture until you come back.

## Install

macOS 14 (Sonoma) or later, Apple silicon.

### Download

Grab **[the latest release](https://github.com/anton-kirilchuk/shoji/releases/latest)**,
unzip, and move `Shoji.app` to Applications.

The first time, **right-click the app → Open** and confirm. macOS asks this once
because the app is not notarised — it is built by GitHub Actions straight from
the source in this repo, and the build log is public.

### Or build it yourself

```bash
git clone https://github.com/anton-kirilchuk/shoji.git
cd shoji
bash build.sh
open Shoji.app
```

Needs Xcode command line tools. The app icon is drawn from code
(`tools/makeicon.swift`), so there is no binary blob in the repo.

### Permissions

| Permission | What it's for |
| --- | --- |
| **Screen Recording** | To capture the desktop. Without it there is no picture at all. Restart the app after granting it. |
| **Accessibility** | Only to read the Dock's icon positions, so their icons can be removed. Optional — turn the Dock feature off in the menu and this is never requested. |

> **Note on signing.** When you build it yourself, `build.sh` signs the app with
> your own Apple Development certificate if you have one, so the Screen Recording
> permission survives rebuilds. With an ad-hoc signature macOS treats every
> rebuild as a brand-new app and asks again.

## Use

1. Launch Shoji. A **Shoji** item appears in the menu bar.
2. Open it and tick the apps to hide. Changes apply instantly, no restart.
3. In Zoom / Meet / Teams choose **Share → Window → Shoji**.
4. Make the window full screen for a clean, chrome-free picture.

The menu also has a switch for the Dock rebuild, a frame-rate picker (15 / 30 / 60)
and a live readout of frames per second and internal latency. Changes take effect
immediately — the capture stream is rebuilt, which takes about a fifth of a second.

## How it works

```
SCShareableContent      →  list of displays and running apps
SCContentFilter(display:excludingApplications:exceptingWindows:)
                        →  the full display, minus chosen apps,
                           keeping menu bar, Dock and wallpaper
SCStream                →  CVPixelBuffer → IOSurface
CALayer.contents        →  zero-copy to screen
CALayer.contentsRect    →  Dock pieces re-laid on the GPU
```

Internal latency measured at **~1 ms** from the system's frame timestamp to
the pixels on screen. The capture runs at native display resolution (not Retina)
because every conferencing app re-compresses the picture anyway — four times
less data for the same visible quality.

## Privacy

Shoji sends nothing anywhere. No network code, no analytics, no accounts.
It reads the screen, drops what you asked it to drop, and draws the rest in a window.

## License

MIT — see [LICENSE](LICENSE).
