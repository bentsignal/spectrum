//! Window moving from our own title areas. On macOS the top band of a
//! transparent title bar belongs to the system: a press there moves the
//! window and a quick second click zooms it, even over our buttons. The view
//! opts out of that, and only drag areas move the window.
//!
//! On Windows GPUI 0.2.2 hands a press in a caption area (a control area that
//! answers HTCAPTION, HTMINBUTTON, ...) to the view first, and lets Windows act
//! on it only when no element handled it. The workspace tracks focus, which
//! marks every left press handled, so Windows never sees one, and its
//! `start_window_move` does nothing there. This module therefore moves,
//! maximizes, and closes the window itself through Win32.
use gpui::{MouseDownEvent, Window, prelude::*, *};
use gpui_component::{Icon, IconName, Sizable};

/// Room the Windows caption buttons take at the window's top-right corner;
/// title rows there end this much earlier.
pub const CONTROLS_WIDTH: f32 = if cfg!(target_os = "windows") {
    3. * BUTTON_WIDTH
} else {
    0.
};
const BUTTON_WIDTH: f32 = 46.;

/// Minimize, maximize, and close, floating at the window's top-right corner
/// on Windows, where the transparent title bar draws none. Their control
/// areas give the maximize button Windows' Snap Layouts; their clicks are
/// handled here (see the module notes).
pub fn window_controls(window: &Window) -> Option<impl IntoElement> {
    if !cfg!(target_os = "windows") {
        return None;
    }
    let button = |id: &'static str, icon: IconName, area: WindowControlArea| {
        let close = area == WindowControlArea::Close;
        div()
            .id(id)
            .w(px(BUTTON_WIDTH))
            .h(px(32.))
            .flex()
            .items_center()
            .justify_center()
            .text_color(rgb(crate::theme::MUTED))
            .hover(move |el| {
                if close {
                    el.bg(rgb(0xc42b1c)).text_color(rgb(0xffffff))
                } else {
                    el.bg(rgb(crate::theme::HOVER))
                        .text_color(rgb(crate::theme::TEXT))
                }
            })
            .window_control_area(area)
            // Marks the press handled, so GPUI never also forwards it to
            // Windows' own caption buttons and the click acts once.
            .on_mouse_down(MouseButton::Left, |_, window, _| window.prevent_default())
            .on_click(move |_, window, _| match area {
                WindowControlArea::Min => window.minimize_window(),
                WindowControlArea::Max => toggle_maximized(window),
                WindowControlArea::Close => close_window(window),
                WindowControlArea::Drag => {}
            })
            .child(Icon::new(icon).small())
    };
    let (zoom, zoom_icon) = if window.is_maximized() {
        ("restore", IconName::WindowRestore)
    } else {
        ("maximize", IconName::WindowMaximize)
    };
    Some(
        div()
            .absolute()
            .top_0()
            .right_0()
            .flex()
            .child(button(
                "minimize",
                IconName::WindowMinimize,
                WindowControlArea::Min,
            ))
            .child(button(zoom, zoom_icon, WindowControlArea::Max))
            .child(button(
                "close",
                IconName::WindowClose,
                WindowControlArea::Close,
            )),
    )
}

/// Call once on the new window.
pub fn install(window: &Window) {
    #[cfg(target_os = "macos")]
    mac::install(window);
    #[cfg(not(target_os = "macos"))]
    let _ = window;
}

/// A press in a drag area. On macOS this moves the window, or zooms it on a
/// double-click, and returns true; elsewhere the caller waits for movement,
/// then calls [`start_move`].
pub fn press(event: &MouseDownEvent, window: &mut Window) -> bool {
    if event.click_count >= 2 {
        if cfg!(target_os = "macos") {
            window.titlebar_double_click();
        } else {
            toggle_maximized(window);
        }
        return true;
    }
    #[cfg(target_os = "macos")]
    {
        mac::drag();
        true
    }
    #[cfg(not(target_os = "macos"))]
    false
}

/// Moves the window with the held mouse, as a native title bar does.
pub fn start_move(window: &mut Window) {
    #[cfg(target_os = "windows")]
    win::start_move(window);
    #[cfg(not(target_os = "windows"))]
    window.start_window_move();
}

/// Maximizes the window, or restores it when it is maximized.
fn toggle_maximized(window: &mut Window) {
    #[cfg(target_os = "windows")]
    win::toggle_maximized(window);
    #[cfg(not(target_os = "windows"))]
    window.zoom_window();
}

/// Closes the window as the system's close button does.
fn close_window(window: &mut Window) {
    #[cfg(target_os = "windows")]
    win::close(window);
    #[cfg(not(target_os = "windows"))]
    window.remove_window();
}

#[cfg(target_os = "windows")]
mod win {
    use gpui::Window;
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    use windows_sys::Win32::{
        Foundation::HWND,
        UI::{
            Input::KeyboardAndMouse::ReleaseCapture,
            WindowsAndMessaging::{
                HTCAPTION, IsZoomed, PostMessageW, SC_MOVE, SW_MAXIMIZE, SW_RESTORE,
                ShowWindowAsync, WM_CLOSE, WM_SYSCOMMAND,
            },
        },
    };

    fn hwnd(window: &Window) -> Option<HWND> {
        let handle = HasWindowHandle::window_handle(window).ok()?;
        match handle.as_raw() {
            RawWindowHandle::Win32(handle) => Some(handle.hwnd.get() as HWND),
            _ => None,
        }
    }

    /// Starts Windows' move loop for the held left button, as a press on a
    /// native caption does (`SC_MOVE | HTCAPTION`, which also restores a
    /// maximized window as it is dragged). Posted, so it runs once GPUI has
    /// finished the event being handled.
    pub fn start_move(window: &Window) {
        let Some(hwnd) = hwnd(window) else { return };
        unsafe {
            ReleaseCapture();
            PostMessageW(hwnd, WM_SYSCOMMAND, (SC_MOVE | HTCAPTION) as usize, 0);
        }
    }

    pub fn toggle_maximized(window: &Window) {
        let Some(hwnd) = hwnd(window) else { return };
        unsafe {
            let show = if IsZoomed(hwnd) != 0 {
                SW_RESTORE
            } else {
                SW_MAXIMIZE
            };
            ShowWindowAsync(hwnd, show);
        }
    }

    /// Asks the window to close, as its system close button does.
    pub fn close(window: &Window) {
        let Some(hwnd) = hwnd(window) else { return };
        unsafe {
            PostMessageW(hwnd, WM_CLOSE, 0, 0);
        }
    }
}

#[cfg(target_os = "macos")]
// objc's macros test a `cargo-clippy` feature this crate does not declare.
#[allow(unexpected_cfgs)]
mod mac {
    use gpui::Window;
    use objc::{
        class, msg_send,
        runtime::{BOOL, NO, Object, Sel, class_addMethod, object_getClass},
        sel, sel_impl,
    };
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};

    extern "C" fn cannot_move_window(_: &Object, _: Sel) -> BOOL {
        NO
    }

    pub fn install(window: &Window) {
        let Ok(handle) = HasWindowHandle::window_handle(window) else {
            return;
        };
        let RawWindowHandle::AppKit(handle) = handle.as_raw() else {
            return;
        };
        unsafe {
            let view = handle.ns_view.as_ptr() as *const Object;
            let class = object_getClass(view) as *mut _;
            let imp: extern "C" fn(&Object, Sel) -> BOOL = cannot_move_window;
            class_addMethod(
                class,
                sel!(mouseDownCanMoveWindow),
                std::mem::transmute::<extern "C" fn(&Object, Sel) -> BOOL, objc::runtime::Imp>(imp),
                c"c@:".as_ptr(),
            );
        }
    }

    /// Hands the mouse-down being handled to AppKit's window drag.
    pub fn drag() {
        unsafe {
            let app: *mut Object = msg_send![class!(NSApplication), sharedApplication];
            let event: *mut Object = msg_send![app, currentEvent];
            if event.is_null() {
                return;
            }
            let window: *mut Object = msg_send![event, window];
            if !window.is_null() {
                let _: () = msg_send![window, performWindowDragWithEvent: event];
            }
        }
    }
}
