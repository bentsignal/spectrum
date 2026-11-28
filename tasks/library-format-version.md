---
status: done
priority: urgent
---

# Library format version; never wipe a library

Built 2026-11-28: `spectrum_library::format` upgrades an older library after
a backup, refuses a newer one with a warned "open anyway" (desktop and
`--open-newer-library`), and never sets a library aside.
