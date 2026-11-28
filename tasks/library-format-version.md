---
status: todo
priority: urgent
---

# Library format version; never wipe a library

The user does real work in Spectrum now (2026-11-28), so a library must never
be wiped. Today the library records no format version at all.

- Record a format version in the library. Every format change ships with an
  upgrade step from the previous version, tested on a real older library.
- Before upgrading, keep a restorable copy of what the upgrade rewrites, on
  macOS and Windows (media files never change and need no copy).
- An older app refuses a newer library with a clear message, and offers an
  explicit, warned escape hatch.
- Update [Direction](../docs/DIRECTION.md) and the agent guide to match.
