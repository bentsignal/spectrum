//! The library's storage format, which covers the index and every document
//! in it. A library is never wiped: an older format is upgraded in place,
//! after a backup of what the upgrade may rewrite, and a newer one is
//! refused unless the person explicitly opens it anyway.
use anyhow::{Context, Result};
use rusqlite::Connection;
use std::{
    path::{Path, PathBuf},
    sync::atomic::{AtomicBool, Ordering},
};

/// The format this Spectrum writes. Raise it with every change to how the
/// index or documents are stored, and add the upgrade from the previous one
/// to [`UPGRADES`].
pub const FORMAT: i64 = 1;

/// One step from `to - 1` to `to`: given the library root and its index,
/// rewrites whatever changed.
pub struct Upgrade {
    pub to: i64,
    pub run: fn(&Path, &Connection) -> Result<()>,
}

/// Every upgrade, oldest first; together they take format 1 to [`FORMAT`].
pub const UPGRADES: &[Upgrade] = &[];

/// A library written by a newer Spectrum than this one.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NewerLibrary {
    pub found: i64,
    pub supported: i64,
}

impl std::fmt::Display for NewerLibrary {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(
            f,
            "this library was saved by a newer Spectrum (format {}); this version reads format {}. \
             Update Spectrum, or open it anyway at your own risk",
            self.found, self.supported
        )
    }
}

impl std::error::Error for NewerLibrary {}

static OPEN_NEWER: AtomicBool = AtomicBool::new(false);

/// Opens a newer library anyway for the rest of this process. Its format is
/// left as it is; what this Spectrum writes may not read back correctly in
/// the newer one.
pub fn open_newer_anyway() {
    OPEN_NEWER.store(true, Ordering::Relaxed);
}

/// The newer-library error behind `error`, if that is what it is.
pub fn newer_library(error: &anyhow::Error) -> Option<NewerLibrary> {
    error
        .chain()
        .find_map(|cause| cause.downcast_ref().copied())
}

/// The library's format; a new or unstamped index counts as the current one.
pub fn stored(db: &Connection) -> Result<i64> {
    let format: i64 = db.query_row("PRAGMA user_version", [], |row| row.get(0))?;
    Ok(if format == 0 { FORMAT } else { format })
}

/// Brings an existing index at `index` to `current`: refuses a newer one,
/// and upgrades an older one after backing it up.
pub(crate) fn prepare(root: &Path, current: i64, upgrades: &[Upgrade]) -> Result<()> {
    let index = root.join("library.sqlite");
    if !index.exists() {
        return Ok(());
    }
    let db = Connection::open(&index)?;
    let found = stored(&db)?;
    if found > current {
        if OPEN_NEWER.load(Ordering::Relaxed) {
            return Ok(());
        }
        return Err(NewerLibrary {
            found,
            supported: current,
        }
        .into());
    }
    if found == current {
        return Ok(());
    }
    // Fold the write-ahead log into the index so the backup is whole.
    db.execute_batch("PRAGMA wal_checkpoint(TRUNCATE);")?;
    let backup = back_up(root, found)?;
    eprintln!(
        "Spectrum is upgrading your library from format {found} to {current}; a backup is at {}",
        backup.display()
    );
    for step in upgrades
        .iter()
        .filter(|step| step.to > found && step.to <= current)
    {
        (step.run)(root, &db)
            .with_context(|| format!("could not upgrade the library to format {}", step.to))?;
        db.pragma_update(None, "user_version", step.to)?;
    }
    let reached = stored(&db)?;
    anyhow::ensure!(
        reached == current,
        "no upgrade takes the library from format {reached} to {current}; the backup is at {}",
        backup.display()
    );
    Ok(())
}

/// Copies the library beside itself, except imported media (which never
/// change) and caches (which rebuild). Copies share storage where the file
/// system can clone (APFS, ReFS), so most backups take no extra space.
fn back_up(root: &Path, format: i64) -> Result<PathBuf> {
    let name = root
        .file_name()
        .context("library path has no name")?
        .to_string_lossy();
    let stamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)?
        .as_secs();
    let backup = root.with_file_name(format!("{name} backup (format {format}, {stamp})"));
    copy_tree(root, &backup, true)
        .with_context(|| format!("could not back up the library to {}", backup.display()))?;
    Ok(backup)
}

fn copy_tree(from: &Path, to: &Path, top: bool) -> Result<()> {
    std::fs::create_dir_all(to)?;
    for entry in std::fs::read_dir(from)? {
        let entry = entry?;
        let name = entry.file_name();
        let skip = name == ".cache" || (top && (name == "media" || name == "previews"));
        if skip {
            continue;
        }
        let kind = entry.file_type()?;
        if kind.is_dir() {
            copy_tree(&entry.path(), &to.join(&name), false)?;
        } else if kind.is_file() {
            std::fs::copy(entry.path(), to.join(&name))?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn library_at(format: i64) -> tempfile::TempDir {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("Library");
        std::fs::create_dir_all(root.join("images")).unwrap();
        std::fs::create_dir_all(root.join("media/.cache")).unwrap();
        std::fs::write(root.join("images/a.spectrum"), b"document").unwrap();
        std::fs::write(root.join("media/clip.mov"), b"footage").unwrap();
        let db = Connection::open(root.join("library.sqlite")).unwrap();
        db.execute_batch("CREATE TABLE notes(text TEXT); INSERT INTO notes VALUES('old');")
            .unwrap();
        db.pragma_update(None, "user_version", format).unwrap();
        dir
    }

    fn rename_notes(_: &Path, db: &Connection) -> Result<()> {
        db.execute_batch("UPDATE notes SET text = 'new';")?;
        Ok(())
    }

    #[test]
    fn a_newer_library_is_refused_and_left_alone() {
        let dir = library_at(3);
        let root = dir.path().join("Library");
        let error = prepare(&root, 2, &[]).unwrap_err();
        assert_eq!(
            newer_library(&error),
            Some(NewerLibrary {
                found: 3,
                supported: 2
            })
        );
        let db = Connection::open(root.join("library.sqlite")).unwrap();
        assert_eq!(stored(&db).unwrap(), 3);
        assert!(root.join("images/a.spectrum").exists());
    }

    #[test]
    fn an_older_library_is_backed_up_then_upgraded() {
        let dir = library_at(1);
        let root = dir.path().join("Library");
        let upgrades = [Upgrade {
            to: 2,
            run: rename_notes,
        }];
        prepare(&root, 2, &upgrades).unwrap();
        let db = Connection::open(root.join("library.sqlite")).unwrap();
        assert_eq!(stored(&db).unwrap(), 2);
        let text: String = db
            .query_row("SELECT text FROM notes", [], |row| row.get(0))
            .unwrap();
        assert_eq!(text, "new");

        let backup = std::fs::read_dir(dir.path())
            .unwrap()
            .map(|entry| entry.unwrap().path())
            .find(|path| path.to_string_lossy().contains("backup (format 1"))
            .expect("a backup beside the library");
        assert!(backup.join("images/a.spectrum").exists());
        assert!(!backup.join("media").exists(), "media never change");
        let old = Connection::open(backup.join("library.sqlite")).unwrap();
        let text: String = old
            .query_row("SELECT text FROM notes", [], |row| row.get(0))
            .unwrap();
        assert_eq!(text, "old");
    }

    #[test]
    fn a_missing_upgrade_fails_without_losing_the_library() {
        let dir = library_at(1);
        let root = dir.path().join("Library");
        assert!(prepare(&root, 2, &[]).is_err());
        assert!(root.join("images/a.spectrum").exists());
    }
}
