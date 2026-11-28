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
