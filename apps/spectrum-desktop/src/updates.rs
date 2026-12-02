//! Updates from GitHub Releases, installed by Velopack.
//!
//! Spectrum follows the stable or nightly track; Spectrum Dev lists one dev
//! build per open pull request. Every release carries its own feed
//! (`releases.<track>-<os>.json`), so installing any listed release, older
//! ones included, is a check against that release's feed with downgrades
//! allowed. See `docs/DEVELOPMENT.md`, "Releases".
use anyhow::{Context, Result, bail};
use serde_json::Value;
use std::sync::mpsc::Sender;
use velopack::{UpdateCheck, UpdateManager, UpdateOptions, sources::HttpSource};

const REPOSITORY: &str = "bentsignal/spectrum";

/// Which releases this app follows.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Track {
    Stable,
    Nightly,
    /// Spectrum Dev: builds of open pull requests.
    Dev,
}

impl Track {
    pub fn name(self) -> &'static str {
        match self {
            Self::Stable => "stable",
            Self::Nightly => "nightly",
            Self::Dev => "dev",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Stable => "Stable",
            Self::Nightly => "Nightly",
            Self::Dev => "Dev builds",
        }
    }

    fn named(name: &str) -> Option<Self> {
        [Self::Stable, Self::Nightly, Self::Dev]
            .into_iter()
            .find(|track| track.name() == name)
    }

    /// The Velopack channel: the track on this operating system.
    pub fn channel(self) -> String {
        let os = if cfg!(target_os = "macos") {
            "osx"
        } else if cfg!(windows) {
            "win"
        } else {
            "linux"
        };
        format!("{}-{os}", self.name())
    }

    fn feed(self) -> String {
        format!("releases.{}.json", self.channel())
    }
}

/// The tracks this app can follow: Spectrum Dev only follows dev builds.
pub fn tracks() -> &'static [Track] {
    if spectrum_library::is_dev() {
        &[Track::Dev]
    } else {
        &[Track::Stable, Track::Nightly]
    }
}

/// The track chosen in preferences, or the app's first.
pub fn track() -> Track {
    crate::prefs::get("update_track")
        .and_then(|name| Track::named(name.as_str()?))
        .filter(|track| tracks().contains(track))
        .unwrap_or(tracks()[0])
}

pub fn set_track(track: Track) {
    crate::prefs::set("update_track", track.name().into());
}

/// One installable release.
#[derive(Clone, Debug)]
pub struct Release {
    pub tag: String,
    pub title: String,
    pub version: String,
    /// When it was published, as `YYYY-MM-DD`.
    pub date: String,
    /// The folder its files download from.
    base: String,
}

/// The version installed, or `None` when this copy was not installed by
/// Velopack, such as a development build.
pub fn current_version() -> Option<String> {
    UpdateManager::new(velopack::sources::NoneSource {}, None, None)
        .ok()
        .map(|manager| manager.get_current_version_as_string())
}

/// Whether `release` is newer than the version installed.
pub fn is_newer(release: &Release, current: Option<&str>) -> bool {
    let parse = |text: &str| semver::Version::parse(text).ok();
    match (parse(&release.version), current.and_then(parse)) {
        (Some(release), Some(current)) => release > current,
        _ => false,
    }
}

fn get(url: &str) -> Result<String> {
    let mut response = ureq::get(url)
        .header("User-Agent", "Spectrum-updater")
        .header("Accept", "application/vnd.github+json")
        .call()
        .with_context(|| format!("could not reach {url}"))?;
    Ok(response.body_mut().read_to_string()?)
}

/// The releases on every track this app follows, each newest first, from
/// one listing of the repository's releases.
pub fn all_releases() -> Result<Vec<(Track, Vec<Release>)>> {
    let url = format!("https://api.github.com/repos/{REPOSITORY}/releases?per_page=100");
    let listed: Value = serde_json::from_str(&get(&url)?)?;
    let listed = listed.as_array().context("GitHub sent no release list")?;
    Ok(tracks()
        .iter()
        .map(|&track| (track, on_track(listed, track)))
        .collect())
}

/// The listed releases that carry `track`'s feed, newest first.
fn on_track(listed: &[Value], track: Track) -> Vec<Release> {
    let feed = track.feed();
    let candidates: Vec<(String, String, String)> = listed
        .iter()
        .filter(|release| {
            release["draft"] != true
                && release["assets"]
                    .as_array()
                    .is_some_and(|assets| assets.iter().any(|asset| asset["name"] == feed.as_str()))
        })
        .take(30)
        .map(|release| {
            let tag = release["tag_name"].as_str().unwrap_or_default().to_string();
            let title = release["name"].as_str().unwrap_or(&tag).to_string();
            let date = release["published_at"].as_str().unwrap_or_default();
            (tag, title, date.chars().take(10).collect())
        })
        .collect();
    // Each release's feed names its version; read them together.
    let mut found: Vec<Release> = std::thread::scope(|scope| {
        let reads: Vec<_> = candidates
            .into_iter()
            .map(|(tag, title, date)| {
                let feed = &feed;
                scope.spawn(move || {
                    let base = format!("https://github.com/{REPOSITORY}/releases/download/{tag}/");
                    let version = feed_version(&format!("{base}{feed}")).ok()?;
                    Some(Release {
                        tag,
                        title,
                        version,
                        date,
                        base,
                    })
                })
            })
            .collect();
        reads
            .into_iter()
            .filter_map(|read| read.join().ok().flatten())
            .collect()
    });
    found.sort_by(|a, b| {
        let parse = |text: &str| semver::Version::parse(text).ok();
        parse(&b.version).cmp(&parse(&a.version))
    });
    found
}

/// The full release's version in one release's feed.
fn feed_version(url: &str) -> Result<String> {
    let feed: Value = serde_json::from_str(&get(url)?)?;
    feed["Assets"]
        .as_array()
        .into_iter()
        .flatten()
        .find(|asset| asset["Type"] == "Full")
        .and_then(|asset| asset["Version"].as_str())
        .map(str::to_string)
        .context("the release's feed lists no full package")
}

/// Downloads `release` for `track`, reporting progress from 0 to 100, and
/// returns what to apply.
pub fn download(release: &Release, track: Track, progress: Sender<i16>) -> Result<Prepared> {
    let options = UpdateOptions {
        AllowVersionDowngrade: true,
        ExplicitChannel: Some(track.channel()),
        MaximumDeltasBeforeFallback: -1,
    };
    let manager = UpdateManager::new(HttpSource::new(&release.base), Some(options), None).context(
        "this copy of Spectrum was not installed from a release, so it cannot update itself",
    )?;
    let info = match manager.check_for_updates()? {
        UpdateCheck::UpdateAvailable(info) => info,
        UpdateCheck::NoUpdateAvailable => {
            bail!("Spectrum {} is already installed", release.version)
        }
        UpdateCheck::RemoteIsEmpty => bail!("{} has no package for this computer", release.title),
    };
    manager.download_updates(&info, Some(progress))?;
    Ok(Prepared { manager, info })
}

/// A downloaded release, ready to replace this app.
pub struct Prepared {
    manager: UpdateManager,
    info: Box<velopack::UpdateInfo>,
}

impl Prepared {
    /// Replaces the app and starts the new one. Exits this process.
    pub fn apply_and_restart(self) -> Result<()> {
        self.manager.apply_updates_and_restart(&*self.info)?;
        Ok(())
    }
}

/// Handles Velopack's install hooks; run first in `main`. A downloaded
/// update is applied only when the person asks, never on startup.
pub fn startup() {
    velopack::VelopackApp::build()
        .set_auto_apply_on_startup(false)
        .run();
}
