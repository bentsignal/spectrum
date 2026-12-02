---
status: todo
priority: high
---
# Windows: an agent editing while the app reads the same document
`cargo test -p spectrum-assets --test concurrent` fails on Windows: publishing renames over a document SQLite holds open (os error 5), or a write waits out the 5 s busy timeout. spectrum-canvas's cache tombstone/eviction tests and `dissolve` fail there for the same reason (os error 32).
