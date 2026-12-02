//! The Settings page, opened from the button at the foot of Home's sidebar
//! (or the palette). It holds Updates: the installed version, the track it
//! follows, and every release on that track to install, newer or older.
//! Releases are listed once for every track and kept, so switching tracks
//! is instant; Check now lists them again. Spectrum also checks quietly
//! after it opens and every few hours, and says when a newer release is out.
use crate::{
    theme::*,
    updates::{self, Release, Track},
    workspace::{Mode, Workspace},
};
use gpui::{prelude::*, *};
use gpui_component::{
    Disableable, Icon, IconName, Selectable, Sizable, WindowExt,
    button::{Button, ButtonVariants},
    notification::Notification,
    progress::Progress,
};
use std::{collections::HashMap, time::Duration};

const CHECK_EVERY: Duration = Duration::from_secs(6 * 60 * 60);
const ROW_HEIGHT: f32 = 56.;

pub struct Updates {
    track: Track,
    current: Option<String>,
    /// Every track's releases, once listed.
    listed: Option<HashMap<Track, Vec<Release>>>,
    loading: bool,
    /// Why the last listing failed; the releases listed before stay shown.
    failed: Option<String>,
    /// The release downloading, and how far along, from 0 to 100.
    installing: Option<(String, i16)>,
    error: Option<String>,
    workspace: WeakEntity<Workspace>,
}

enum Progressed {
    Step(i16),
    Done(anyhow::Result<updates::Prepared>),
}

impl Updates {
    pub fn new(cx: &mut Context<Workspace>) -> Entity<Self> {
        let workspace = cx.entity().downgrade();
        cx.new(|_| Self {
            track: updates::track(),
            current: updates::current_version(),
            listed: None,
            loading: false,
            failed: None,
            installing: None,
            error: None,
            workspace,
        })
    }

    /// Lists the releases unless they already are.
    pub fn ensure_listed(&mut self, cx: &mut Context<Self>) {
        if self.listed.is_none() {
            self.refresh(cx);
        }
    }

    fn refresh(&mut self, cx: &mut Context<Self>) {
        if self.loading {
            return;
        }
        self.loading = true;
        cx.spawn(async move |this, cx| {
            let listed = cx
                .background_executor()
                .spawn(async { updates::all_releases() })
                .await;
            this.update(cx, |this, cx| this.listed_now(listed, cx)).ok();
        })
        .detach();
        cx.notify();
    }

    fn listed_now(
        &mut self,
        listed: anyhow::Result<Vec<(Track, Vec<Release>)>>,
        cx: &mut Context<Self>,
    ) {
        self.loading = false;
        match listed {
            Ok(listed) => {
                self.listed = Some(listed.into_iter().collect());
                self.failed = None;
            }
            Err(error) => self.failed = Some(format!("{error:#}")),
        }
        cx.notify();
    }

    fn choose_track(&mut self, track: Track, cx: &mut Context<Self>) {
        if self.track != track {
            self.track = track;
            updates::set_track(track);
            cx.notify();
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
                    let _ = steps.send(Progressed::Step(step));
                }
            });
            let result = updates::download(&release, track, progress);
            let _ = relay.join();
            let _ = done.send(Progressed::Done(result));
        });
        cx.spawn_in(window, async move |this, cx| {
            loop {
                cx.background_executor()
                    .timer(Duration::from_millis(150))
                    .await;
                let mut finished = None;
                while let Ok(message) = receiver.try_recv() {
                    match message {
                        Progressed::Step(step) => {
                            this.update(cx, |this, cx| {
                                if let Some((_, progress)) = &mut this.installing {
                                    *progress = step;
                                }
                                cx.notify();
                            })
                            .ok();
                        }
                        Progressed::Done(result) => finished = Some(result),
                    }
                }
                let Some(result) = finished else {
                    continue;
                };
                let failed = match result {
                    Ok(prepared) => {
                        // Close any editor so its waiting edits save, then
                        // give the saves a moment before the app is replaced.
                        this.update_in(cx, |this, window, cx| {
                            this.workspace
                                .update(cx, |workspace, cx| {
                                    workspace.go_home(Mode::Settings, window, cx)
                                })
                                .ok();
                        })
                        .ok();
                        cx.background_executor()
                            .timer(Duration::from_millis(1500))
                            .await;
                        prepared.apply_and_restart().err()
                    }
                    Err(error) => Some(error),
                };
                if let Some(error) = failed {
                    this.update(cx, |this, cx| {
                        this.installing = None;
                        this.error = Some(format!("{error:#}"));
                        cx.notify();
                    })
                    .ok();
                }
                return;
            }
        })
        .detach();
        cx.notify();
    }

    fn summary(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let name = spectrum_library::app_name();
        let (headline, note) = match &self.current {
            Some(version) => (
                format!("{name} {version}"),
                if updates::tracks().len() > 1 {
                    format!("Following {}", self.track.label())
                } else {
                    "Following dev builds of open pull requests".into()
                },
            ),
            None => (
                format!("{name}, built from source"),
                "Only an installed copy can update itself.".into(),
            ),
        };
        let mut card = card().child(
            div()
                .px_4()
                .py_3p5()
                .flex()
                .items_center()
                .gap_3()
                .child(
                    div()
                        .flex_1()
                        .min_w_0()
                        .flex()
                        .flex_col()
                        .gap_0p5()
                        .child(div().font_weight(FontWeight::MEDIUM).child(headline))
                        .child(div().text_xs().text_color(rgb(MUTED)).child(note)),
                )
                .child(
                    Button::new("check-now")
                        .ghost()
                        .small()
                        .icon(crate::icons::icon("refresh-cw"))
                        .label(if self.loading {
                            "Checking…"
                        } else {
                            "Check now"
                        })
                        .disabled(self.loading)
                        .on_click(cx.listener(|this, _, _, cx| this.refresh(cx))),
                ),
        );
        if updates::tracks().len() > 1 {
            card = card.child(
                div()
                    .px_4()
                    .py_3p5()
                    .flex()
                    .items_center()
                    .gap_4()
                    .border_t_1()
                    .border_color(rgb(BORDER))
                    .child(
                        div()
                            .flex_1()
                            .min_w_0()
                            .flex()
                            .flex_col()
                            .gap_0p5()
                            .child(div().text_sm().child("Track"))
                            .child(
                                div()
                                    .text_xs()
                                    .text_color(rgb(MUTED))
                                    .whitespace_normal()
                                    .child(
                                        "Stable gets releases first tested as nightlies. \
                                         Nightly gets new builds sooner.",
                                    ),
                            ),
                    )
                    .child(self.track_picker(cx)),
            );
        }
        card
    }

    /// Stable and Nightly side by side, the chosen one raised.
    fn track_picker(&self, cx: &mut Context<Self>) -> impl IntoElement {
        updates::tracks().iter().fold(
            div()
                .flex_shrink_0()
                .flex()
                .p(px(3.))
                .gap(px(2.))
                .rounded_lg()
                .bg(rgb(BACKGROUND))
                .border_1()
                .border_color(rgb(BORDER)),
            |row, &track| {
                let on = track == self.track;
                row.child(
                    div()
                        .id(track.name())
                        .h(px(26.))
                        .px_3()
                        .flex()
                        .items_center()
                        .rounded_md()
                        .text_sm()
                        .text_color(rgb(if on { TEXT } else { MUTED }))
                        .when(on, |el| el.bg(rgb(SELECTED)))
                        .when(!on, |el| el.hover(|el| el.text_color(rgb(TEXT))))
                        .child(track.label())
                        .on_click(cx.listener(move |this, _, _, cx| this.choose_track(track, cx))),
                )
            },
        )
    }

    fn releases(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let shown = self
            .listed
            .as_ref()
            .map(|listed| listed.get(&self.track).cloned().unwrap_or_default());
        let rows: Vec<AnyElement> = match (shown, &self.failed) {
            (Some(releases), _) if releases.is_empty() => {
                vec![note_row("No releases on this track yet.").into_any_element()]
            }
            (Some(releases), _) => releases
                .iter()
                .enumerate()
                .map(|(index, release)| self.release_row(index, release, cx).into_any_element())
                .collect(),
            (None, Some(_)) => {
                vec![
                    note_row("Spectrum could not reach GitHub to list releases.")
                        .into_any_element(),
                ]
            }
            // Placeholders the size of real rows, so the list does not jump.
            (None, None) => (0..3)
                .map(|_| placeholder_row().into_any_element())
                .collect(),
        };
        let count = rows.len();
        let mut list = card();
        for (index, row) in rows.into_iter().enumerate() {
            list = list.child(
                div()
                    .when(index + 1 < count, |el| {
                        el.border_b_1().border_color(rgb(BORDER))
                    })
                    .child(row),
            );
        }
        list
    }

    fn release_row(
        &self,
        index: usize,
        release: &Release,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let installed = self.current.as_deref() == Some(release.version.as_str());
        let newer = updates::is_newer(release, self.current.as_deref());
        let (title, detail) = match self.track {
            Track::Dev => (
                pull_request_title(&release.title),
                format!("{} · {}", release.version, long_date(&release.date)),
            ),
            _ => (
                format!("Version {}", release.version),
                long_date(&release.date),
            ),
        };
        let action: AnyElement = match &self.installing {
            Some((tag, progress)) if *tag == release.tag => div()
                .flex()
                .items_center()
                .gap_2()
                .text_xs()
                .text_color(rgb(MUTED))
                .child(if *progress >= 100 {
                    "Restarting…".to_string()
                } else {
                    format!("{progress}%")
                })
                .child(
                    div()
                        .w(px(96.))
                        .child(Progress::new().value(f32::from(*progress))),
                )
                .into_any_element(),
            _ if installed => div()
                .flex()
                .items_center()
                .gap_1p5()
                .text_xs()
                .text_color(rgb(MUTED))
                .child(Icon::new(IconName::Check).small())
                .child("Installed")
                .into_any_element(),
            _ => {
                let chosen = release.clone();
                let button = Button::new(("install", index))
                    .small()
                    .label(if newer { "Update" } else { "Install" })
                    .disabled(self.installing.is_some() || self.current.is_none())
                    .on_click(cx.listener(move |this, _, window, cx| {
                        this.install(chosen.clone(), window, cx)
                    }));
                if newer {
                    button.primary()
                } else {
                    button.outline()
                }
                .into_any_element()
            }
        };
        div()
            .h(px(ROW_HEIGHT))
            .px_4()
            .flex()
            .items_center()
            .justify_between()
            .gap_3()
            .child(
                div()
                    .flex_1()
                    .min_w_0()
                    .flex()
                    .flex_col()
                    .gap_0p5()
                    .child(div().text_sm().truncate().child(title))
                    .child(div().text_xs().text_color(rgb(MUTED)).child(detail)),
            )
            .child(action)
    }
}

impl Render for Updates {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let problem = self.error.clone().or_else(|| {
            self.failed
                .clone()
                .map(|why| format!("Could not list releases: {why}"))
        });
        div()
            .flex()
            .flex_col()
            .gap_3()
            .child(heading(
                "Updates",
                "Spectrum checks for new releases when it opens and every few hours.",
            ))
            .child(self.summary(cx))
            .child(div().pt_4().child(heading(
                "Releases",
                "Install any release on this track, including an older one to go back.",
            )))
            .child(self.releases(cx))
            .children(problem.map(|text| {
                div()
                    .text_xs()
                    .text_color(rgb(DANGER))
                    .whitespace_normal()
                    .child(text)
            }))
    }
}

fn card() -> Div {
    div()
        .flex()
        .flex_col()
        .rounded_lg()
        .border_1()
        .border_color(rgb(BORDER))
        .bg(rgb(SIDEBAR))
}

fn heading(title: &'static str, detail: &'static str) -> impl IntoElement {
    div()
        .flex()
        .flex_col()
        .gap_0p5()
        .child(div().font_weight(FontWeight::MEDIUM).child(title))
        .child(div().text_xs().text_color(rgb(MUTED)).child(detail))
}

fn note_row(text: &'static str) -> impl IntoElement {
    div()
        .h(px(ROW_HEIGHT))
        .px_4()
        .flex()
        .items_center()
        .text_sm()
        .text_color(rgb(MUTED))
        .child(text)
}

fn placeholder_row() -> impl IntoElement {
    let bar = |width: f32, height: f32| {
        div()
            .w(px(width))
            .h(px(height))
            .rounded_sm()
            .bg(rgb(SURFACE))
    };
    div()
        .h(px(ROW_HEIGHT))
        .px_4()
        .flex()
        .items_center()
        .justify_between()
        .child(
            div()
                .flex()
                .flex_col()
                .gap_1p5()
                .child(bar(120., 12.))
                .child(bar(84., 10.)),
        )
        .child(bar(64., 24.))
}

/// A dev build's pull request, from its release title
/// ("Spectrum Dev · #12 Title").
fn pull_request_title(title: &str) -> String {
    ["Spectrum Dev · ", "Dev build · "]
        .iter()
        .find_map(|prefix| title.strip_prefix(prefix))
        .unwrap_or(title)
        .to_string()
}

/// `2026-11-30` as "Nov 30, 2026".
fn long_date(date: &str) -> String {
    const MONTHS: [&str; 12] = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ];
    let mut parts = date.split('-').map(|part| part.parse::<usize>().ok());
    match (
        parts.next().flatten(),
        parts.next().flatten(),
        parts.next().flatten(),
    ) {
        (Some(year), Some(month @ 1..=12), Some(day)) => {
            format!("{} {day}, {year}", MONTHS[month - 1])
        }
        _ => date.to_string(),
    }
}

impl Workspace {
    /// Shows the Settings page and lists releases if they are not yet.
    pub fn open_settings(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.mode != Mode::Settings || self.place != crate::workspace::Place::Home {
            self.go_home(Mode::Settings, window, cx);
        }
        self.updates.update(cx, |this, cx| this.ensure_listed(cx));
    }

    pub fn settings_main(&self) -> AnyElement {
        div()
            .id("settings")
            .size_full()
            .overflow_y_scroll()
            .px_6()
            .child(
                div()
                    .w_full()
                    .max_w(px(600.))
                    .mx_auto()
                    .pt_2()
                    .pb_12()
                    .child(self.updates.clone()),
            )
            .into_any_element()
    }

    /// The Settings page's sections; there is one for now.
    pub fn settings_sidebar(&self) -> impl IntoElement {
        div()
            .h(px(34.))
            .px_2p5()
            .flex()
            .items_center()
            .gap_2p5()
            .rounded_md()
            .bg(rgb(SELECTED))
            .text_sm()
            .child(Icon::new(IconName::ArrowDown).small())
            .child("Updates")
    }

    /// The Settings button at the foot of Home's sidebar.
    pub fn settings_button(&self, cx: &mut Context<Self>) -> impl IntoElement {
        Button::new("settings")
            .outline()
            .icon(IconName::Settings)
            .label("Settings")
            .w_full()
            .selected(self.mode == Mode::Settings)
            .on_click(cx.listener(|this, _, window, cx| this.open_settings(window, cx)))
    }

    /// Checks every track after Spectrum opens and every few hours, keeps
    /// what it found for the Settings page, and says when a newer release
    /// is out on the track followed. Copies built from source never check.
    pub fn watch_for_updates(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if crate::benchmark::running() || updates::current_version().is_none() {
            return;
        }
        let view = self.updates.clone();
        cx.spawn_in(window, async move |this, cx| {
            let mut announced = None;
            loop {
                cx.background_executor()
                    .timer(Duration::from_secs(20))
                    .await;
                let listed = cx
                    .background_executor()
                    .spawn(async { updates::all_releases() })
                    .await;
                let track = updates::track();
                let newest = listed.as_ref().ok().and_then(|listed| {
                    listed
                        .iter()
                        .find(|(on, _)| *on == track)
                        .and_then(|(_, releases)| releases.first().cloned())
                });
                if listed.is_ok() {
                    view.update(cx, |view, cx| view.listed_now(listed, cx)).ok();
                }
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
                                    .label("Update…")
                                    .on_click(move |_, window, cx| {
                                        workspace
                                            .update(cx, |this, cx| this.open_settings(window, cx))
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
