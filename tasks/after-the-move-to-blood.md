---
status: todo
priority: normal
---

# After the move to Blood

Spectrum was rewritten from Rust to Blood in December 2026 (#124), matched screen by
screen. Left:

1. **Try for real** what no build machine could: Chinese and Japanese typing on
   both systems; on Windows two monitors of different scale, Snap layouts, and
   opening links and folders; on a Mac the accent menu, a trackpad's momentum, and
   whether sound stays with the picture.
2. **Time it on the user's Mac.** Only GitHub's shared Macs timed it so far. There,
   edits of an already edited photo took 102 to 431 ms (Rust 91 in one run, budget
   180), and resizing text 57 ms against 33.
3. **Video.** On Windows a timeline edit shows in 10.6 ms (Rust 5.1), and scrubbing
   takes 15.9 ms (13.3).
4. **Count storage work.** A Rust test bounded the document opens, disk flushes, and
   hashed bytes of each edit, open, and idle check, so costs that are slow only on
   some systems failed everywhere. Do the same for `sp.assets`.
5. **Linux** has no window layer yet; Rust ran there from source.
