#!/usr/bin/env bash
# Builds the Rust app with `driver.rs` into blood/out/driver/spectrum-rust, on a copy of its source,
# so the Rust version itself never changes. FFmpeg is Homebrew's, as in ci.yml's benchmark.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
source=blood/out/driver/source
rm -rf "$source"
mkdir -p "$source"
git ls-files -z apps crates tools assets third_party packaging Cargo.toml Cargo.lock rust-toolchain.toml |
  tar --null -T - -cf - | tar -xf - -C "$source"
app="$source/apps/spectrum-desktop/src"
cp blood/parity/driver/mac/driver.rs "$app/driver.rs"
python3 - "$app/main.rs" <<'P'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
def swap(old, new):
    global text
    assert text.count(old) == 1, old
    text = text.replace(old, new)
swap("mod edits;", "mod driver;\nmod edits;")
swap("let bounds = Bounds::centered(None, size(px(1280.), px(820.)), cx);",
     """let script = driver::script();
            let (w, h) = script.as_deref().map_or((1280., 820.), driver::size_of);
            let bounds = Bounds::centered(None, size(px(w), px(h)), cx);""")
swap("workspace.read(cx).focus_handle.focus(window);",
     """if let Some(text) = script.clone() {
                        workspace.update(cx, |ws, cx| driver::run(ws, text, window, cx));
                    }
                    workspace.read(cx).focus_handle.focus(window);""")
open(path, "w", encoding="utf-8", newline="\n").write(text)
P
cargo build --profile fast --locked --manifest-path "$source/Cargo.toml" -p spectrum-desktop --target-dir target
cp target/fast/spectrum-desktop blood/out/driver/spectrum-rust
