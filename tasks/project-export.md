---
status: todo
priority: normal
---

# Move a project between machines as one file

Export a project, every asset it uses (following library references), their
histories, and their media into one file; importing on another machine adds
only what is missing (media are matched by content hash). Bringing a project
back to a machine with an older copy merges the two revision trees as
branches rather than overwriting. This is a first step toward collaboration
and NAS-hosted libraries, which still need their own design.

So far `spectrum projects export|import` and the Projects view write and read
one `.spectrum` file, a tar of the project's current documents and files.
Histories and merging back into an older copy are still to do.
