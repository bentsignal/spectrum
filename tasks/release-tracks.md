---
status: todo
priority: high
---

# Release tracks, dev builds, and in-app updates

Decided with the user (2026-11-28). Agents work on a separate machine; the
user tests on a Mac (and Windows) without compiling there.

- **Two apps.** *Spectrum* offers the stable and nightly tracks and uses the
  user's real library. *Spectrum Dev* is a separate app (its own bundle ID,
  name, icon tint, and library) that installs dev builds, one per open pull
  request, so testing never touches the real library.
- **Dev builds** are made by CI for every pull request push, on macOS and
  Windows, with the fast profile and a warm cache (target: 3–5 minutes).
- **Nightly and stable are cut by hand** from GitHub Actions, never on merge.
  Nightly uses full optimization; promoting a nightly to stable republishes
  the same bytes. Both build macOS (signed, notarized) and Windows. Linux
  packages come later, when the user can test them.
- **In the app:** see that an update exists, install it and restart, switch
  tracks, and go back to any earlier version. Velopack is the likely updater.
- Going back respects the [library format version](library-format-version.md):
  older apps refuse a newer library unless the user takes an explicit,
  clearly warned escape hatch.

Windows has no app icon yet: give it one from the same
[artwork](../assets/branding/README.md), and give Spectrum Dev a variant.

## Acceptance criteria

- One manual workflow each for "cut nightly" and "promote to stable", posting
  GitHub Releases.
- Pull request dev builds downloadable from Spectrum Dev's update panel.
- Update, track switch, and rollback tested on the user's Mac and Windows PC.
