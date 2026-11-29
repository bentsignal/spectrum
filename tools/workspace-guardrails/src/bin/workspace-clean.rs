//! Keeps Rust build output from filling the disk. Run it daily (see
//! `docs/DEVELOPMENT.md`) and after merging:
//!
//!     cargo run -p workspace-guardrails --bin workspace-clean -- [--dry-run] [--days N]
//!
//! For each Git worktree of this repository it removes `target/` when the
//! worktree's branch is already in `origin/main` (its pull request merged),
//! or when nothing was built there for `--days` (default 3). In the build
//! directories it keeps, it removes incremental caches unused for as long.
//! It never touches source, only `target/`.
use std::{
    path::{Path, PathBuf},
    process::Command,
    time::{Duration, SystemTime},
};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut dry_run = false;
    let mut days = 3u64;
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--dry-run" => dry_run = true,
            "--days" => days = args.next().ok_or("--days needs a number")?.parse()?,
            other => return Err(format!("unknown argument {other}").into()),
        }
    }
    let stale = Duration::from_secs(days * 24 * 60 * 60);
    let root = workspace_guardrails::project_docs::workspace_root();
    let _ = git(&root, &["fetch", "--quiet", "origin", "main"]);
    let mut reclaimed = 0u64;
    for (worktree, branch) in worktrees(&root)? {
        let target = worktree.join("target");
        if !target.is_dir() {
            continue;
        }
        let size = size_of(&target);
        let merged = branch.as_deref().is_some_and(|branch| {
            branch != "main"
                && git(
                    &root,
                    &["merge-base", "--is-ancestor", branch, "origin/main"],
                )
                .is_ok()
        });
        let idle = newest_change(&target).is_some_and(|time| older_than(time, stale));
        let why = if merged {
            Some("its branch is merged")
        } else if idle {
            Some("nothing was built there recently")
        } else {
            None
        };
        if let Some(why) = why {
            println!("{}: remove {} ({why})", target.display(), gib(size));
            if !dry_run {
                std::fs::remove_dir_all(&target)?;
            }
            reclaimed += size;
            continue;
        }
        // Kept: drop incremental caches nothing has used lately.
        for profile in std::fs::read_dir(&target)?.flatten() {
            let incremental = profile.path().join("incremental");
            let Ok(entries) = std::fs::read_dir(&incremental) else {
                continue;
            };
            for entry in entries.flatten() {
                let path = entry.path();
                if newest_change(&path).is_some_and(|time| older_than(time, stale)) {
                    let size = size_of(&path);
                    println!("{}: remove {}", path.display(), gib(size));
                    if !dry_run {
                        std::fs::remove_dir_all(&path)?;
                    }
                    reclaimed += size;
                }
            }
        }
        println!("{}: keep {}", target.display(), gib(size_of(&target)));
    }
    println!(
        "{} {}",
        if dry_run {
            "Would reclaim"
        } else {
            "Reclaimed"
        },
        gib(reclaimed)
    );
    Ok(())
}

fn git(root: &Path, args: &[&str]) -> Result<String, String> {
    let output = Command::new("git")
        .arg("-C")
        .arg(root)
        .args(args)
        .output()
        .map_err(|error| error.to_string())?;
    if !output.status.success() {
        return Err(String::from_utf8_lossy(&output.stderr).into());
    }
    Ok(String::from_utf8_lossy(&output.stdout).into())
}

/// Every worktree and its branch, from `git worktree list --porcelain`.
fn worktrees(root: &Path) -> Result<Vec<(PathBuf, Option<String>)>, String> {
    let mut found = Vec::new();
    for block in git(root, &["worktree", "list", "--porcelain"])?.split("\n\n") {
        let mut path = None;
        let mut branch = None;
        for line in block.lines() {
            if let Some(rest) = line.strip_prefix("worktree ") {
                path = Some(PathBuf::from(rest));
            } else if let Some(rest) = line.strip_prefix("branch refs/heads/") {
                branch = Some(rest.to_string());
            }
        }
        if let Some(path) = path {
            found.push((path, branch));
        }
    }
    Ok(found)
}

fn older_than(time: SystemTime, age: Duration) -> bool {
    SystemTime::now()
        .duration_since(time)
        .is_ok_and(|elapsed| elapsed > age)
}

/// When anything directly inside `path` last changed. A build touches its
/// profile's directories, so this is when something was last built there.
fn newest_change(path: &Path) -> Option<SystemTime> {
    let own = std::fs::metadata(path)
        .and_then(|meta| meta.modified())
        .ok();
    std::fs::read_dir(path)
        .ok()?
        .flatten()
        .filter_map(|entry| entry.metadata().and_then(|meta| meta.modified()).ok())
        .chain(own)
        .max()
}

fn size_of(path: &Path) -> u64 {
    let Ok(meta) = std::fs::symlink_metadata(path) else {
        return 0;
    };
    if !meta.is_dir() {
        return meta.len();
    }
    std::fs::read_dir(path)
        .map(|entries| entries.flatten().map(|entry| size_of(&entry.path())).sum())
        .unwrap_or(0)
}

fn gib(bytes: u64) -> String {
    format!("{:.1} GiB", bytes as f64 / (1u64 << 30) as f64)
}
