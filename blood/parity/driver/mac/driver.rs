//! What the comparison on a Mac needs of the Rust app itself: the window's size, and going to a
//! project or an asset by its id. Everything else comes from outside, as from a person: see
//! `real.py` beside this. `build.sh` adds this file for one build.
use crate::workspace::{Open, Workspace};
use gpui::*;
use std::time::Duration;

/// The script file `--script` names.
pub fn script() -> Option<String> {
    let args: Vec<String> = std::env::args().collect();
    let at = args.iter().position(|arg| arg == "--script")?;
    let path = args.get(at + 1)?;
    Some(std::fs::read_to_string(path).unwrap_or_else(|error| panic!("{path}: {error}")))
}

/// The size `size W H` asks for.
pub fn size_of(script: &str) -> (f32, f32) {
    let words = script.lines().find_map(|line| line.strip_prefix("size ")).unwrap_or("1280 820");
    let mut numbers = words.split_whitespace().filter_map(|n| n.parse().ok());
    (numbers.next().unwrap_or(1280.), numbers.next().unwrap_or(820.))
}

pub fn run(_: &mut Workspace, text: String, window: &mut Window, cx: &mut Context<Workspace>) {
    cx.spawn_in(window, async move |this, cx| {
        let wait = async |cx: &mut AsyncWindowContext, ms: u64| {
            cx.background_executor().timer(Duration::from_millis(ms)).await;
        };
        wait(cx, 1500).await;
        for line in text.lines() {
            let words: Vec<&str> = line.split_whitespace().collect();
            match words.first().copied() {
                Some("project") => {
                    let id = words[1].parse().expect("a project id");
                    this.update_in(cx, |ws, window, cx| ws.enter_project(id, window, cx)).ok();
                    wait(cx, 600).await;
                }
                Some("open") => {
                    let id = words[2].parse().expect("an asset id");
                    let open = match words[1] {
                        "image" => Open::Image(id),
                        "canvas" => Open::Canvas(id),
                        "video" => Open::Video(id),
                        _ => Open::Media(id),
                    };
                    this.update_in(cx, |ws, window, cx| ws.open_item(open, window, cx)).ok();
                    wait(cx, 1500).await;
                }
                Some("wait") => wait(cx, words[1].parse().expect("milliseconds")).await,
                _ => {}
            }
        }
    })
    .detach();
}
