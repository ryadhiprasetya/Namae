# Security Policy

## Supported versions

Only the latest release is supported with security fixes. Please reproduce any issue on the
newest version before reporting it.

## Reporting a vulnerability

Please **do not** open a public GitHub issue for security problems.

Report privately through GitHub's
[private vulnerability reporting](https://github.com/ryadhiprasetya/Namae/security/advisories/new)
(a maintainer-only disclosure form; no account content is exposed publicly).

If that form is unavailable, contact the maintainer via the email address on the GitHub profile.

Please include:

- What the issue is, and which part of Namae is affected (app, DMG, or install scripts).
- Steps to reproduce, including macOS version and app version.
- The impact you observed (e.g. unexpected file access, code execution, data loss).

## What to expect

- Acknowledgements within about 7 days.
- A fix or mitigation in a subsequent release for confirmed issues.
- Credit in the release notes if you would like it (let us know either way).
- Please give maintainers a reasonable window to ship a fix before disclosing publicly.

## Scope notes

- Namae has no accounts and no telemetry. It uses the macOS Accessibility API to read and
  edit Save-dialog filename fields. Its only network use is the optional, user-triggered
  "Check for Updates" menu item, which queries the GitHub Releases API for this repository
  and opens the release download page in your browser if you choose to download. Nothing is
  ever checked automatically in the background.
- `install.sh`, `dev.sh`, and the other shell scripts in this repository only build Namae
  from source on your own machine and install it into `~/Applications`. They do not download
  anything, do not use `sudo`, and do not modify anything outside your home directory except
  a temporary build binary under the system temporary directory (dev.sh check builds only).
  Within your home directory they touch only: the app bundle in `~/Applications`, its
  LaunchAgent plist in `~/Library/LaunchAgents`, preferences under its bundle-id defaults
  domain, logs in `~/Library/Logs`, and its signing certificate in your login keychain.
  They are provided so the source build is auditable; most users should simply install the
  DMG.
- Namae is a fork of [PathBar](https://github.com/editorroshan/PathBar) by editorroshan,
  used under the MIT License. Please report upstream-PathBar issues to that repository, and
  issues in the Namae changes here.
