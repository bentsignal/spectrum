//! Runs an input script in the Rust app and takes pictures of it, to compare
//! with the Blood app running the same script. Built only for that: see
//! `blood/parity/driver/build.sh`, which adds this file for one build.
use crate::workspace::{Open, Workspace};
use gpui::{prelude::*, *};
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
    let words = script
        .lines()
        .find_map(|line| line.strip_prefix("size "))
        .unwrap_or("1280 820");
    let mut numbers = words.split_whitespace().filter_map(|n| n.parse().ok());
    (numbers.next().unwrap_or(1280.), numbers.next().unwrap_or(820.))
}

fn modifiers(words: &[&str]) -> Modifiers {
    Modifiers {
        control: words.contains(&"ctrl"),
        shift: words.contains(&"shift"),
        alt: words.contains(&"alt"),
        ..Default::default()
    }
}

fn button(words: &[&str]) -> MouseButton {
    if words.contains(&"right") {
        MouseButton::Right
    } else if words.contains(&"middle") {
        MouseButton::Middle
    } else {
        MouseButton::Left
    }
}

pub fn run(ws: &mut Workspace, text: String, window: &mut Window, cx: &mut Context<Workspace>) {
    let _ = ws;
    cx.spawn_in(window, async move |this, cx| {
        let wait = async |cx: &mut AsyncWindowContext, ms: u64| {
            cx.background_executor().timer(Duration::from_millis(ms)).await;
        };
        wait(cx, 1500).await;
        for (number, line) in text.lines().enumerate() {
            let line = line.trim();
            let words: Vec<&str> = line.split_whitespace().collect();
            let Some(name) = words.first().copied() else { continue };
            if name.starts_with('#') || name == "size" {
                continue;
            }
            let n = |i: usize| -> f32 {
                words
                    .get(i)
                    .and_then(|w| w.parse().ok())
                    .unwrap_or_else(|| panic!("line {}: {line}", number + 1))
            };
            let send = |cx: &mut AsyncWindowContext, event: PlatformInput| {
                cx.update(|window, cx| {
                    window.dispatch_event(event, cx);
                    window.refresh();
                })
                .ok();
            };
            let mods = modifiers(&words);
            let press = button(&words);
            let at = |x: f32, y: f32| point(px(x), px(y));
            let moved = |x: f32, y: f32, held: bool| {
                PlatformInput::MouseMove(MouseMoveEvent {
                    position: at(x, y),
                    pressed_button: held.then_some(press),
                    modifiers: mods,
                })
            };
            let down = |x: f32, y: f32, count: usize| {
                PlatformInput::MouseDown(MouseDownEvent {
                    button: press,
                    position: at(x, y),
                    modifiers: mods,
                    click_count: count,
                    first_mouse: false,
                })
            };
            let up = |x: f32, y: f32, count: usize| {
                PlatformInput::MouseUp(MouseUpEvent {
                    button: press,
                    position: at(x, y),
                    modifiers: mods,
                    click_count: count,
                })
            };
            match name {
                "project" => {
                    let id = words[1].parse().expect("a project id");
                    this.update_in(cx, |ws, window, cx| ws.enter_project(id, window, cx)).ok();
                    wait(cx, 600).await;
                }
                "open" => {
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
                "move" => send(cx, moved(n(1), n(2), false)),
                "drag" => send(cx, moved(n(1), n(2), true)),
                "down" => send(cx, down(n(1), n(2), 1)),
                "up" => send(cx, up(n(1), n(2), 1)),
                "click" | "double" => {
                    send(cx, moved(n(1), n(2), false));
                    wait(cx, 30).await;
                    send(cx, down(n(1), n(2), 1));
                    send(cx, up(n(1), n(2), 1));
                    if name == "double" {
                        send(cx, down(n(1), n(2), 2));
                        send(cx, up(n(1), n(2), 2));
                    }
                    wait(cx, 120).await;
                }
                "wheel" => send(
                    cx,
                    PlatformInput::ScrollWheel(ScrollWheelEvent {
                        position: at(n(1), n(2)),
                        delta: ScrollDelta::Pixels(at(n(3), n(4))),
                        modifiers: mods,
                        touch_phase: TouchPhase::Moved,
                    }),
                ),
                "hold" => send(
                    cx,
                    PlatformInput::ModifiersChanged(ModifiersChangedEvent {
                        modifiers: mods,
                        capslock: Capslock::default(),
                    }),
                ),
                "key" => {
                    let stroke = Keystroke::parse(words[1]).expect("a key");
                    cx.update(|window, cx| {
                        window.dispatch_keystroke(stroke, cx);
                        window.refresh();
                    })
                    .ok();
                    wait(cx, 60).await;
                }
                "text" => {
                    for c in line["text ".len()..].chars() {
                        let stroke = Keystroke {
                            key: c.to_lowercase().to_string(),
                            key_char: Some(c.to_string()),
                            ..Default::default()
                        };
                        cx.update(|window, cx| {
                            window.dispatch_keystroke(stroke, cx);
                        })
                        .ok();
                    }
                    cx.update(|window, _| window.refresh()).ok();
                    wait(cx, 60).await;
                }
                "wait" => wait(cx, n(1) as u64).await,
                "shot" => {
                    cx.update(|window, _| window.refresh()).ok();
                    wait(cx, 250).await;
                    let path = words[1].to_owned();
                    cx.update(|window, _| shot(window, &path)).ok();
                    println!("shot {path}");
                }
                other => panic!("line {}: no command {other}", number + 1),
            }
            wait(cx, 16).await;
        }
        cx.update(|_, cx| cx.quit()).ok();
    })
    .detach();
}

/// Writes the inside of the window to a PNG.
fn shot(window: &Window, path: &str) {
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    let Ok(handle) = HasWindowHandle::window_handle(window) else { return };
    let RawWindowHandle::Win32(handle) = handle.as_raw() else { return };
    let hwnd = handle.hwnd.get();
    unsafe {
        let mut rect = [0i32; 4];
        GetClientRect(hwnd, rect.as_mut_ptr());
        let (w, h) = (rect[2], rect[3]);
        let screen = GetDC(0);
        let dc = CreateCompatibleDC(screen);
        // A 32-bit picture, top row first.
        let mut header = [0u32; 11];
        header[0] = 40;
        header[1] = w as u32;
        header[2] = (-h) as u32;
        header[3] = 1 | (32 << 16);
        let mut bits: *mut u8 = std::ptr::null_mut();
        let bitmap = CreateDIBSection(dc, header.as_ptr().cast(), 0, &mut bits, 0, 0);
        SelectObject(dc, bitmap);
        PrintWindow(hwnd, dc, 3);
        GdiFlush();
        let raw = std::slice::from_raw_parts(bits, (w * h * 4) as usize);
        let rgb: Vec<u8> = raw.chunks_exact(4).flat_map(|p| [p[2], p[1], p[0]]).collect();
        image::RgbImage::from_raw(w as u32, h as u32, rgb)
            .expect("a whole picture")
            .save(path)
            .expect("could not write the picture");
        DeleteDC(dc);
        DeleteObject(bitmap);
        ReleaseDC(0, screen);
    }
}

#[link(name = "user32")]
unsafe extern "system" {
    fn GetClientRect(hwnd: isize, rect: *mut i32) -> i32;
    fn GetDC(hwnd: isize) -> isize;
    fn ReleaseDC(hwnd: isize, dc: isize) -> i32;
    fn PrintWindow(hwnd: isize, dc: isize, flags: u32) -> i32;
}
#[link(name = "gdi32")]
unsafe extern "system" {
    fn CreateCompatibleDC(dc: isize) -> isize;
    fn CreateDIBSection(
        dc: isize,
        info: *const u8,
        usage: u32,
        bits: *mut *mut u8,
        section: isize,
        offset: u32,
    ) -> isize;
    fn SelectObject(dc: isize, object: isize) -> isize;
    fn GdiFlush() -> i32;
    fn DeleteDC(dc: isize) -> i32;
    fn DeleteObject(object: isize) -> i32;
}
