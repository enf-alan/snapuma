<p align="center"><img src="docs/icon.png" width="128" alt=""></p>
<h1 align="center">Snapuma</h1>
<p align="center">Screenshots and screen recordings for macOS, with an editor that opens at once.<br>Free, open source, no account, nothing is uploaded.</p>

![The Snapuma editor](docs/editor.png)

## Install

1. Download `Snapuma-….zip` from the [latest release](https://github.com/enf-alan/snapuma/releases/latest), unpack it and move **Snapuma** to **Applications**.
2. Open it. Snapuma is not notarized by Apple, so macOS stops it the first time: go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.
3. Allow **Screen Recording** when Snapuma asks, then reopen it.

Needs macOS 26 or later. Snapuma lives in the menu bar and keeps itself up to date.

## Shortcuts

| Keys | What it does |
| --- | --- |
| ⌘1 | Snap an area. Click instead of dragging to snap what is highlighted: a window, the page in a browser, or the whole screen |
| ⌘2 | Snap the full screen |
| ⌥⌘0 | Open the latest image again |

Every snap is also copied to the clipboard, ready to paste. Edit it, close the editor or switch to another app, and the edited picture is what you paste. **Settings › General** switches that off.

**Only the web page:** point at the page in a browser and click; tabs, address bar and bookmarks stay out of the picture. Point at the browser's toolbar for the whole window. This needs the Accessibility permission once: **Settings › Interface › Allow…**. On the menu bar or the empty desktop, a click takes the whole screen.

These work everywhere, so ⌘1 and ⌘2 no longer reach other apps. Change them, or add more, in **Settings › Hotkeys**.

**While selecting an area:** ⇧ square · Space move the area · ⌘ snap after a delay · ⌥ record video instead · ⌘C copy the color under the pointer · ⌘A copy text from a QR code, or the text in the area · Esc cancel

**In the editor:** A arrow · R rectangle · L line · O ellipse · P pen · T text · N text with arrow · B blur · C crop · ⌘[ and ⌘] thickness · ⌘C copy · ⌥⌘C copy and close · ⌘S save and close · ⌘E external editor

| Hold while drawing | ⇧ | ⌘ | ⌥ |
| --- | --- | --- | --- |
| Arrow, text with arrow | 45° steps | from head to tail | |
| Rectangle | square | filled | darken everything outside |
| Ellipse | circle | filled | |
| Pen | | highlighter | |

## Recording

Pick **Record Video** in the menu bar, or hold ⌥ while selecting an area. Snapuma records computer sound, a microphone and a webcam bubble if you want, and you can draw arrows and rectangles while it runs. Afterwards, drag the yellow ends to trim and save as MP4, MOV or GIF.

## Look

The windows are glass. **Settings › Interface › Window opacity** sets how much of the desktop shines through.

![Settings](docs/settings.png)

## Build it yourself

The command line tools are enough (`xcode-select --install`); you do not need Xcode.

```bash
scripts/check.sh          # build and test
scripts/setup-signing.sh  # once: your own certificate and update key
scripts/bundle.sh         # makes dist/Snapuma.app
```

`Sources/SnapumaCore` holds the document model, drawing and export, with tests. `Sources/Snapuma` is the app. For a fork that publishes its own updates, put your update key and feed address into `Resources/Info.plist`.

To release: raise `VERSION`, add a section to `CHANGELOG.md`, commit, push, run `scripts/release.sh`.

## Privacy

Pictures and recordings stay on your Mac. The only connection Snapuma makes is to GitHub, to look for updates.

The Accessibility permission is optional. Snapuma uses it only while you select an area, to ask browsers where the page is in their window. It does not read the page.

## License

[MIT](LICENSE). Updates use [Sparkle](https://sparkle-project.org) (MIT).

Snapuma is an independent project. It is not connected to Monosnap, whose way of working inspired it, or to the PUMA sports brand.
