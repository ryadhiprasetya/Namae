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
- **Local by default:** Zero background syncing, zero telemetry, and no background network activity — the only network use is the optional manual **Check for Updates** to GitHub when you click it.

## Download & Install

Requires **macOS 13 Ventura or newer** (Apple Silicon or Intel).

Because Namae is currently distributed without a paid Apple Developer account (not Apple-notarized), macOS will ask you to confirm opening it once:

1. Download the latest `Namae-<version>.dmg` from **[Releases](https://github.com/ryadhiprasetya/Namae/releases)** and drag **Namae** to **Applications**.
2. Open **Applications** and double-click **Namae**.
3. If macOS says *"Apple could not verify Namae…"*, click **Done**, then go to **System Settings → Privacy & Security**, scroll down, click **Open Anyway**, and confirm **Open** (only needed once).
4. When prompted, open **System Settings → Privacy & Security → Accessibility** and switch **Namae** on so it can attach to Save dialogs.

> **Prefer building from source?** Clone the repo and double-click `Install Namae.command` (or run `bash install.sh` in Terminal).

### Troubleshooting

**Little Snitch says "Suspicious process" because of the code signature.**
This is expected with the current signing setup, and it is *not* a sign that the download is
corrupted or tampered with. Namae is signed with a personal, self-signed certificate
("namae Local Signing") instead of an Apple Developer ID, because there is no paid Apple
Developer account behind the release. The signature itself is cryptographically valid
(`codesign --verify --deep --strict` passes), but its certificate chain does not anchor to
Apple — and Little Snitch explicitly warns about self-signed certificates. The alert appears when you use **Check for Updates**,
because that is the only feature that connects to `api.github.com` (to ask GitHub whether a
newer release exists — nothing is uploaded).

If you downloaded Namae from the official GitHub Releases page, you can:

- click **Allow** with "Only domain github.com" selected (the rule in your screenshot is
  already scoped correctly), or choose "Once" if you prefer to approve each check, or
- click **Deny** — Namae keeps working fully offline; only the manual update check will
  report that it could not reach GitHub.

The warning goes away permanently only with Developer ID signing + notarization, which the
[Support](#support-namae) section above helps fund.

## Support Namae

Namae is free and open source. If it saves you time, you can support development on Ko-fi, donations go toward getting an **Apple Developer account ($99/year)** so future releases can be Apple-notarized for effortless, warning-free installation:

<a href="https://ko-fi.com/ryadhi">
  <img width="247" height="50" alt="Support Namae on Ko-fi" src="docs/ko-fi-button.png" />
</a>

## License

Namae is an MIT-licensed fork of **[PathBar](https://github.com/editorroshan/PathBar)** by Roshan (editorroshan). See [LICENSE](LICENSE) for full copyright and license details.
