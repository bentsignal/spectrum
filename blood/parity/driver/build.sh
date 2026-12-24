#!/usr/bin/env bash
# Builds the Rust app with the script driver into `blood/out/driver/spectrum-rust.exe`, on a copy of
# its source in `blood/out/driver/source`, so the Rust version itself never changes.
set -euo pipefail
cd "$(dirname "$0")/../../.."
source=blood/out/driver/source
mkdir -p "$source"
git ls-files -z apps crates tools assets third_party packaging Cargo.toml Cargo.lock rust-toolchain.toml |
  tar --null -T - -cf - | tar -xf - -C "$source"
app="$source/apps/spectrum-desktop/src"
cp blood/parity/driver/driver.rs "$app/driver.rs"
python - "$app/main.rs" <<'P'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
def swap(old, new):
    global text
    assert text.count(old) == 1, old
    text = text.replace(old, new)
swap("mod edits;", "mod driver;\nmod edits;")
# Off the screen and never in front, so a run disturbs nobody.
swap("let bounds = Bounds::centered(None, size(px(1280.), px(820.)), cx);",
     """let script = driver::script();
            let (w, h) = script.as_deref().map_or((1280., 820.), driver::size_of);
            let mut bounds = Bounds::centered(None, size(px(w), px(h)), cx);
            if script.is_some() {
                bounds.origin = gpui::point(px(-6000.), px(100.));
            }""")
swap("                    ..Default::default()\n                },\n                |window, cx| {",
     "                    focus: script.is_none(),\n                    ..Default::default()\n                },\n                |window, cx| {")
swap("workspace.read(cx).focus_handle.focus(window);",
     """if let Some(text) = script.clone() {
                        workspace.update(cx, |ws, cx| driver::run(ws, text, window, cx));
                    }
                    workspace.read(cx).focus_handle.focus(window);""")
swap("            cx.activate(true);", "            if driver::script().is_none() {\n                cx.activate(true);\n            }")
open(path, "w", encoding="utf-8", newline="\n").write(text)
P
cargo build --profile fast --locked --manifest-path "$source/Cargo.toml" -p spectrum-desktop \
  --target-dir "${DRIVER_TARGET:-target/driver}"
cp "${DRIVER_TARGET:-target/driver}/fast/spectrum-desktop.exe" blood/out/driver/spectrum-rust.exe
