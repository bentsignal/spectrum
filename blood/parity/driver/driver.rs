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

/// The button as `MK_*` has it, and the message for pressing it.
fn button(words: &[&str]) -> (usize, u32) {
    if words.contains(&"right") {
        (2, 0x204)
    } else if words.contains(&"middle") {
        (16, 0x207)
    } else {
        (1, 0x201)
    }
}

#[derive(Clone, Copy)]
struct Post {
    message: u32,
    wparam: usize,
    at: (f32, f32),
    screen: bool,
}

impl Post {
    fn send(self, hwnd: isize, scale: f32) {
        let mut at = [(self.at.0 * scale) as i32, (self.at.1 * scale) as i32];
        unsafe {
            if self.screen {
                ClientToScreen(hwnd, at.as_mut_ptr());
            }
            let place = ((at[1] as u32 & 0xffff) << 16) | (at[0] as u32 & 0xffff);
            PostMessageW(hwnd, self.message, self.wparam, place as i32 as isize);
        }
    }
}

/// Tells this thread, and nothing else, which modifier keys are down.
fn hold_keys(mods: &Modifiers) {
    let mut keys = [0u8; 256];
    for (on, codes) in [
        (mods.shift, [0x10, 0xa0]),
        (mods.control, [0x11, 0xa2]),
        (mods.alt, [0x12, 0xa4]),
    ] {
        if on {
            let _ = codes.map(|code| keys[code] = 0x80);
        }
    }
    unsafe {
        SetKeyboardState(keys.as_ptr());
    }
}

/// The key's code on the keyboard, and whether it is one of the added keys.
fn code(key: &str) -> (usize, bool) {
    match key {
        "enter" => (0x0d, false),
        "escape" => (0x1b, false),
        "tab" => (0x09, false),
        "space" => (0x20, false),
        "backspace" => (0x08, false),
        "delete" => (0x2e, true),
        "left" => (0x25, true),
        "up" => (0x26, true),
        "right" => (0x27, true),
        "down" => (0x28, true),
        "home" => (0x24, true),
        "end" => (0x23, true),
        "pageup" => (0x21, true),
        "pagedown" => (0x22, true),
        _ => {
            let letter = key.encode_utf16().next().expect("a key");
            (unsafe { VkKeyScanW(letter) } as usize & 0xff, false)
        }
    }
}

/// Posts a stroke as Windows does for a keyboard: the modifiers and the key go down, or up again.
fn strike(hwnd: isize, stroke: &Keystroke, up: bool) {
    let mods = stroke.modifiers;
    let mut keys = vec![];
    for (on, key) in [(mods.control, 0x11), (mods.shift, 0x10), (mods.alt, 0x12)] {
        if on {
            keys.push((key, false));
        }
    }
    keys.push(code(&stroke.key));
    if up {
        keys.reverse();
    }
    for (key, added) in keys {
        let message = 0x100 + up as u32 + if mods.alt { 4 } else { 0 };
        let scan = unsafe { MapVirtualKeyW(key as u32, 0) } as isize;
        let place = 1 | scan << 16 | (added as isize) << 24 | (mods.alt as isize) << 29;
        let gone = if up { 0xc000_0000 } else { 0 };
        unsafe {
            PostMessageW(hwnd, message, key, place | gone);
        }
    }
}

fn handle(window: &Window) -> Option<isize> {
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    match HasWindowHandle::window_handle(window).ok()?.as_raw() {
        RawWindowHandle::Win32(handle) => Some(handle.hwnd.get()),
        _ => None,
    }
}

pub fn run(ws: &mut Workspace, text: String, window: &mut Window, cx: &mut Context<Workspace>) {
    let _ = ws;
    hide(size_of(&text), window);
    let hwnd = handle(window);
    let scale = window.scale_factor();
    let (w, h) = size_of(&text);
    cx.spawn_in(window, async move |this, cx| {
        let wait = async |cx: &mut AsyncWindowContext, ms: u64| {
            cx.background_executor().timer(Duration::from_millis(ms)).await;
        };
        // GPUI misses a new size that comes while it is busy, as `hide` was: tell it again now.
        if let Some(hwnd) = hwnd {
            place(hwnd, (w + 1., h), scale);
            place(hwnd, (w, h), scale);
        }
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
            let mods = modifiers(&words);
            let press = button(&words);
            // Messages to our own window, as Windows would post them.
            let send = |cx: &mut AsyncWindowContext, posts: Vec<Post>| {
                cx.update(|window, _| {
                    hold_keys(&mods);
                    let Some(hwnd) = handle(window) else { return };
                    let scale = window.scale_factor();
                    for post in posts {
                        post.send(hwnd, scale);
                    }
                })
                .ok();
            };
            let moved = |x: f32, y: f32, held: bool| Post {
                message: 0x200,
                wparam: if held { press.0 } else { 0 },
                at: (x, y),
                screen: false,
            };
            let down = |x: f32, y: f32| Post { message: press.1, wparam: press.0, at: (x, y), screen: false };
            let up = |x: f32, y: f32| Post { message: press.1 + 1, wparam: 0, at: (x, y), screen: false };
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
                "move" => send(cx, vec![moved(n(1), n(2), false)]),
                "drag" => send(cx, vec![moved(n(1), n(2), true)]),
                "down" => send(cx, vec![down(n(1), n(2))]),
                "up" => send(cx, vec![up(n(1), n(2))]),
                "click" | "double" => {
                    send(cx, vec![moved(n(1), n(2), false)]);
                    wait(cx, 30).await;
                    let once = [down(n(1), n(2)), up(n(1), n(2))];
                    let times = if name == "double" { 2 } else { 1 };
                    send(cx, once.repeat(times));
                    // Longer than a double click, so the next one counts as new.
                    wait(cx, 600).await;
                }
                // Notches across and down; positive is away from the person.
                "wheel" => {
                    let turn = |message, notches: f32| Post {
                        message,
                        wparam: (((notches * 120.) as i32 as u32) << 16) as usize,
                        at: (n(1), n(2)),
                        screen: true,
                    };
                    let mut posts = vec![moved(n(1), n(2), false)];
                    if n(3) != 0. {
                        posts.push(turn(0x20e, n(3)));
                    }
                    if n(4) != 0. {
                        posts.push(turn(0x20a, n(4)));
                    }
                    send(cx, posts);
                }
                "hold" => {
                    let message = if mods.modified() { 0x100 } else { 0x101 };
                    send(cx, vec![Post { message, wparam: 0x11, at: (0., 0.), screen: false }]);
                }
                "key" => {
                    let stroke = Keystroke::parse(words[1]).expect("a key");
                    let mods = stroke.modifiers;
                    // The modifiers are up in Windows' own state before their messages say so.
                    for up in [false, true] {
                        cx.update(|window, _| {
                            hold_keys(&if up { Modifiers::default() } else { mods });
                            if let Some(hwnd) = hwnd {
                                strike(hwnd, &stroke, up);
                            }
                            window.refresh();
                        })
                        .ok();
                        wait(cx, 30).await;
                    }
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

/// Moves the window off the screen before it is first shown, never in front.
/// GPUI itself brings a window opened off the screen back onto it.
fn hide((w, h): (f32, f32), window: &Window) {
    let Some(hwnd) = handle(window) else { return };
    let scale = window.scale_factor();
    place(hwnd, (w, h), scale);
    // Shown without activation.
    unsafe { ShowWindow(hwnd, 4) };
    place(hwnd, (w, h), scale);
}

/// Puts the window off the screen with an inside of this size. No activation, no change of order.
fn place(hwnd: isize, (w, h): (f32, f32), scale: f32) {
    unsafe {
        let (mut outer, mut inner) = ([0i32; 4], [0i32; 4]);
        GetWindowRect(hwnd, outer.as_mut_ptr());
        GetClientRect(hwnd, inner.as_mut_ptr());
        let wide = (w * scale) as i32 + outer[2] - outer[0] - inner[2];
        let tall = (h * scale) as i32 + outer[3] - outer[1] - inner[3];
        SetWindowPos(hwnd, 0, -6000, 100, wide, tall, 0x0014);
    }
}

/// Writes the inside of the window to a PNG.
fn shot(window: &Window, path: &str) {
    let Some(hwnd) = handle(window) else { return };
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
    fn VkKeyScanW(letter: u16) -> i16;
    fn MapVirtualKeyW(code: u32, kind: u32) -> u32;
    fn PostMessageW(hwnd: isize, message: u32, wparam: usize, lparam: isize) -> i32;
    fn ClientToScreen(hwnd: isize, at: *mut i32) -> i32;
    fn GetWindowRect(hwnd: isize, rect: *mut i32) -> i32;
    fn SetWindowPos(hwnd: isize, after: isize, x: i32, y: i32, w: i32, h: i32, flags: u32) -> i32;
    fn ShowWindow(hwnd: isize, how: i32) -> i32;
    fn SetKeyboardState(keys: *const u8) -> i32;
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
