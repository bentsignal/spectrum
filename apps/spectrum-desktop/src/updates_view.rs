//! The Updates dialog: the installed version, the track it follows, and
//! every release on that track to install, newer or older. Spectrum also
//! checks quietly after it opens and every few hours, and says when a newer
//! release is out.
use crate::{
    theme::*,
    updates::{self, Release, Track},
    workspace::{Mode, Workspace},
};
use gpui::{prelude::*, *};
use gpui_component::{
    Disableable, Sizable, WindowExt,
    button::{Button, ButtonVariants},
    notification::Notification,
};
use std::time::Duration;

const CHECK_EVERY: Duration = Duration::from_secs(6 * 60 * 60);

enum Listing {
    Loading,
    Loaded(Vec<Release>),
    Failed(String),
}

pub struct Updates {
    track: Track,
    current: Option<String>,
    listing: Listing,
    /// The release downloading, and how far along, from 0 to 100.
    installing: Option<(String, i16)>,
    error: Option<String>,
    workspace: WeakEntity<Workspace>,
}

enum Progress {
    Step(i16),
    Done(anyhow::Result<updates::Prepared>),
}

impl Updates {
    pub fn new(cx: &mut Context<Workspace>) -> Entity<Self> {
        let workspace = cx.entity().downgrade();
        cx.new(|_| Self {
            track: updates::track(),
            current: updates::current_version(),
            listing: Listing::Loading,
            installing: None,
            error: None,
            workspace,
        })
    }

    fn refresh(&mut self, cx: &mut Context<Self>) {
        self.listing = Listing::Loading;
        let track = self.track;
        cx.spawn(async move |this, cx| {
            let listed = cx
                .background_executor()
                .spawn(async move { updates::releases(track) })
                .await;
            this.update(cx, |this, cx| {
                if this.track == track {
                    this.listing = match listed {
                        Ok(releases) => Listing::Loaded(releases),
                        Err(error) => Listing::Failed(format!("{error:#}")),
                    };
                    cx.notify();
                }
            })
            .ok();
        })
        .detach();
        cx.notify();
    }

    fn choose_track(&mut self, track: Track, cx: &mut Context<Self>) {
        if self.track != track {
            self.track = track;
            updates::set_track(track);
            self.refresh(cx);
        }
    }

    fn install(&mut self, release: Release, window: &mut Window, cx: &mut Context<Self>) {
        if self.installing.is_some() {
            return;
        }
        self.installing = Some((release.tag.clone(), 0));
        self.error = None;
        let (sender, receiver) = std::sync::mpsc::channel();
        let track = self.track;
        std::thread::spawn(move || {
            let (steps, done) = (sender.clone(), sender);
            let (progress, forward) = std::sync::mpsc::channel();
            let relay = std::thread::spawn(move || {
                for step in forward {
                    let _ = steps.send(Progress::Step(step));
                }
            });
            let result = updates::download(&release, track, progress);
            let _ = relay.join();
            let _ = done.send(Progress::Done(result));
        });
        cx.spawn_in(window, async move |this, cx| {
            loop {
                cx.background_executor()
                    .timer(Duration::from_millis(150))
                    .await;
                let mut finished = None;
                while let Ok(message) = receiver.try_recv() {
                    match message {
                        Progress::Step(step) => {
                            this.update(cx, |this, cx| {
                                if let Some((_, progress)) = &mut this.installing {
                                    *progress = step;
                                }
                                cx.notify();
                            })
                            .ok();
                        }
                        Progress::Done(result) => finished = Some(result),
                    }
                }
                let Some(result) = finished else {
                    continue;
                };
                match result {
                    Ok(prepared) => {
                        // Leave any editor so its waiting edits save, then
                        // give the saves a moment before the app is replaced.
                        this.update_in(cx, |this, window, cx| {
                            this.workspace
                                .update(cx, |workspace, cx| {
                                    workspace.go_home(Mode::Projects, window, cx)
                                })
                                .ok();
                        })
                        .ok();
                        cx.background_executor()
                            .timer(Duration::from_millis(1500))
                            .await;
                        if let Err(error) = prepared.apply_and_restart() {
                            this.update(cx, |this, cx| {
                                this.installing = None;
                                this.error = Some(format!("{error:#}"));
                                cx.notify();
                            })
                            .ok();
                        }
                    }
                    Err(error) => {
                        this.update(cx, |this, cx| {
                            this.installing = None;
                            this.error = Some(format!("{error:#}"));
                            cx.notify();
                        })
                        .ok();
                    }
                }
                return;
            }
        })
        .detach();
        cx.notify();
    }

    fn render_body(&self, view: &Entity<Self>, cx: &App) -> Div {
        let name = spectrum_library::app_name();
        let headline = match &self.current {
            Some(version) => format!("{name} {version}"),
            None => format!("{name}, built from source"),
        };
        let note = match &self.current {
            Some(_) => format!("Following {}", self.track.label()),
            None => "Only an installed release can update itself.".into(),
        };
        let mut body = div().flex().flex_col().gap_3().child(
            div()
                .flex()
                .flex_col()
                .gap_0p5()
                .child(div().font_weight(FontWeight::MEDIUM).child(headline))
                .child(div().text_xs().text_color(rgb(MUTED)).child(note)),
        );
        if updates::tracks().len() > 1 {
            body = body.child(updates::tracks().iter().fold(
                div().flex().gap_1(),
                |row, &track| {
                    let view = view.clone();
                    let button = Button::new(track.name())
                        .small()
                        .label(track.label())
                        .on_click(move |_, _, cx| {
                            view.update(cx, |this, cx| this.choose_track(track, cx))
                        });
                    row.child(if track == self.track {
                        button.primary()
                    } else {
                        button.ghost()
                    })
                },
            ));
        }
        let list = match &self.listing {
            Listing::Loading => message("Looking for releases…").into_any_element(),
            Listing::Failed(error) => {
                message(&format!("Could not list releases: {error}")).into_any_element()
            }
            Listing::Loaded(releases) if releases.is_empty() => {
                message("No releases on this track yet.").into_any_element()
            }
            Listing::Loaded(releases) => releases
                .iter()
                .enumerate()
                .fold(
                    div()
                        .id("releases")
                        .flex()
                        .flex_col()
                        .max_h(px(300.))
                        .overflow_y_scroll(),
                    |list, (index, release)| list.child(self.release_row(index, release, view, cx)),
                )
                .into_any_element(),
        };
        body = body.child(list);
        if let Some(error) = &self.error {
            body = body.child(
                div()
                    .text_xs()
                    .text_color(rgb(DANGER))
                    .whitespace_normal()
                    .child(error.clone()),
            );
        }
        body
    }

    fn release_row(
        &self,
        index: usize,
        release: &Release,
        view: &Entity<Self>,
        _: &App,
    ) -> impl IntoElement {
        let installed = self.current.as_deref() == Some(release.version.as_str());
        let newer = updates::is_newer(release, self.current.as_deref());
        let action: AnyElement = match &self.installing {
            Some((tag, progress)) if *tag == release.tag => div()
                .text_xs()
                .text_color(rgb(MUTED))
                .child(if *progress >= 100 {
                    "Restarting…".to_string()
                } else {
                    format!("Downloading {progress}%")
                })
                .into_any_element(),
            _ if installed => div()
                .text_xs()
                .text_color(rgb(MUTED))
                .child("Installed")
                .into_any_element(),
            _ => {
                let (view, chosen) = (view.clone(), release.clone());
                let button = Button::new(("install", index))
                    .small()
                    .label(if newer { "Update" } else { "Install" })
                    .disabled(self.installing.is_some() || self.current.is_none())
                    .on_click(move |_, window, cx| {
                        let chosen = chosen.clone();
                        view.update(cx, |this, cx| this.install(chosen, window, cx))
                    });
                if newer {
                    button.primary()
                } else {
                    button.ghost()
                }
                .into_any_element()
            }
        };
        div()
            .flex()
            .items_center()
            .justify_between()
            .gap_3()
            .py_2()
            .border_b_1()
            .border_color(rgb(BORDER))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .min_w_0()
                    .child(div().text_sm().truncate().child(release.title.clone()))
                    .child(
                        div()
                            .text_xs()
                            .text_color(rgb(MUTED))
                            .child(format!("{} · {}", release.version, release.date)),
                    ),
            )
            .child(action)
    }
}

fn message(text: &str) -> Div {
    div()
        .py_4()
        .text_sm()
        .text_color(rgb(MUTED))
        .whitespace_normal()
        .child(text.to_string())
}

impl Workspace {
    /// Opens the Updates dialog and lists the track's releases.
    pub fn open_updates(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let view = self.updates.clone();
        view.update(cx, |this, cx| this.refresh(cx));
        window.open_dialog(cx, move |dialog, _, cx| {
            let body = view.read(cx).render_body(&view, cx);
            dialog.title("Updates").w(px(460.)).child(body)
        });
    }

    /// Checks the track after Spectrum opens and every few hours, and says
    /// when a newer release is out. Copies built from source never check.
    pub fn watch_for_updates(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if crate::benchmark::running() || updates::current_version().is_none() {
            return;
        }
        cx.spawn_in(window, async move |this, cx| {
            let mut announced = None;
            loop {
                cx.background_executor()
                    .timer(Duration::from_secs(20))
                    .await;
                let track = updates::track();
                let newest = cx
                    .background_executor()
                    .spawn(async move { updates::releases(track) })
                    .await
                    .ok()
                    .and_then(|releases| releases.into_iter().next());
                let current = updates::current_version();
                if let Some(release) = newest.filter(|release| {
                    updates::is_newer(release, current.as_deref())
                        && announced.as_ref() != Some(&release.version)
                }) {
                    announced = Some(release.version.clone());
                    let alive = this.update_in(cx, |_, window, cx| {
                        let text = format!(
                            "{} {} is available.",
                            spectrum_library::app_name(),
                            release.version
                        );
                        let workspace = cx.entity();
                        window.push_notification(
                            Notification::info(text).action(move |_, _, _| {
                                let workspace = workspace.clone();
                                Button::new("open-updates")
                                    .ghost()
                                    .label("Updates…")
                                    .on_click(move |_, window, cx| {
                                        workspace
                                            .update(cx, |this, cx| this.open_updates(window, cx))
                                    })
                            }),
                            cx,
                        );
                    });
                    if alive.is_err() {
                        return;
                    }
                }
                cx.background_executor().timer(CHECK_EVERY).await;
            }
        })
        .detach();
    }
}
