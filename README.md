<img src="docs/Namae-icon.png" alt="Namae icon" width="72" />

# Namae

**Finally, a filename field with room to breathe.**

Namae adds a clean, wide bar to macOS Save dialogs so you can read and edit long filenames easily, and jump between folders without digging through menus.

![Namae with a Save dialog](docs/namae-save-dialog.png)

## Features

- Gives you a wide, untruncated filename box right next to the Save dialog.
- Optional **Word Wrap** (menu bar checklist): instead of scrolling sideways, long filenames wrap onto additional lines and the box grows downward — the whole name is visible at once, and it stays wrapped when you click back into the dialog or switch folders.
- Shows your current folder as clickable breadcrumbs.
- Place the bar **below** or **above** the Save dialog.
- Hide the path bar if you only want the filename box.
- Choose from **3 text sizes** (Small, Regular, Large) and **18 themes** (System + 17 color palettes that adapt to macOS Light and Dark mode).
- Lives quietly in your menu bar, moves smoothly with the Save dialog, and works locally — no accounts, no tracking, and no background network activity (the only network use is the optional, manual **Check for Updates** when you click it).

## Fast & feather-light

- **Barely noticeable in the background:** Uses only **~0.1–0.3% CPU** and **~13 MB of memory** while idle
- **Ready before you type:** Appears in about **0.1 seconds** (`0.05–0.11s`) when a Save dialog opens and follows the window smoothly.
- **100% local:** Zero background syncing, zero telemetry, zero internet connection.

## Download & Install

Requires **macOS 13 Ventura or newer** (Apple Silicon or Intel).

Because Namae is currently distributed without a paid Apple Developer account (not Apple-notarized), macOS will ask you to confirm opening it once:

1. Download the latest `Namae-<version>.dmg` from **[Releases](https://github.com/ryadhiprasetya/Namae/releases)** and drag **Namae** to **Applications**.
2. Open **Applications** and double-click **Namae**.
3. If macOS says *"Apple could not verify Namae…"*, click **Done**, then go to **System Settings → Privacy & Security**, scroll down, click **Open Anyway**, and confirm **Open** (only needed once).
4. When prompted, open **System Settings → Privacy & Security → Accessibility** and switch **Namae** on so it can attach to Save dialogs.

> **Prefer building from source?** Clone the repo and double-click `Install Namae.command` (or run `bash install.sh` in Terminal).

## Support Namae

Namae is free and open source. If it saves you time, you can support development on Ko-fi, donations go toward getting an **Apple Developer account ($99/year)** so future releases can be Apple-notarized for effortless, warning-free installation:

<a href="https://ko-fi.com/ryadhi">
  <img width="247" height="50" alt="Support Namae on Ko-fi" src="docs/ko-fi-button.png" />
</a>

## License

Namae is an MIT-licensed fork of **[PathBar](https://github.com/editorroshan/PathBar)** by Roshan (editorroshan). See [LICENSE](LICENSE) for full copyright and license details.
