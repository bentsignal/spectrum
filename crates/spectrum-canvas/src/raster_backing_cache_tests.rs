use std::{
    fs::{self, File, OpenOptions},
    io::Write,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU64, Ordering},
        mpsc,
    },
    thread,
    time::Duration,
};

use flate2::{Compression, write::ZlibEncoder};
use fs2::FileExt;
use image::{DynamicImage, ImageFormat, Rgba, RgbaImage};
use spectrum_imaging::{ExactRegionSource, PixelRegion, RegionReadCapability, RegionReadiness};
use tiff::encoder::{Compression as TiffCompression, DeflateLevel, TiffEncoder, colortype};

use crate::{
    DerivedBackingCache, DerivedBackingLimits, PrepareDerivedBacking, inspect_raster_region_source,
};

static TEMPORARY_COUNTER: AtomicU64 = AtomicU64::new(1);

struct TestDirectory(PathBuf);

impl TestDirectory {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "canvas-derived-backing-{label}-{}-{}",
            std::process::id(),
            TEMPORARY_COUNTER.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&path).unwrap();
        Self(path)
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TestDirectory {
    fn drop(&mut self) {
        make_tree_writable(&self.0);
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn make_tree_writable(path: &Path) {
    let Ok(metadata) = fs::metadata(path) else {
        return;
    };
    make_writable(path, &metadata);
    if metadata.is_dir()
        && let Ok(entries) = fs::read_dir(path)
    {
        for entry in entries.flatten() {
            make_tree_writable(&entry.path());
        }
    }
}

#[cfg(unix)]
fn make_writable(path: &Path, metadata: &fs::Metadata) {
    use std::os::unix::fs::PermissionsExt;

    let mut permissions = metadata.permissions();
    permissions.set_mode(permissions.mode() | 0o200);
    let _ = fs::set_permissions(path, permissions);
}

#[cfg(not(unix))]
#[allow(clippy::permissions_set_readonly_false)]
fn make_writable(path: &Path, metadata: &fs::Metadata) {
    let mut permissions = metadata.permissions();
    permissions.set_readonly(false);
    let _ = fs::set_permissions(path, permissions);
}

fn test_pixels(width: u32, height: u32, seed: u8) -> RgbaImage {
    RgbaImage::from_fn(width, height, |x, y| {
        Rgba([
            (x * 31 + y * 7) as u8 ^ seed,
            (x * 5 + y * 29) as u8 ^ seed.rotate_left(2),
            (x * 17 + y * 11) as u8 ^ seed.rotate_right(1),
            71_u8.wrapping_add((x * 13 + y * 19) as u8),
        ])
    })
}

fn cache(root: &Path) -> DerivedBackingCache {
    DerivedBackingCache::new(root, DerivedBackingLimits::default())
}

fn version_root(root: &Path) -> PathBuf {
    root.join("v2")
}

fn entry_path(root: &Path, key: &str) -> PathBuf {
    version_root(root).join(key)
}

fn prepare_ready(cache: &DerivedBackingCache, source: &Path) -> crate::DerivedRasterBacking {
    match cache.prepare(source).unwrap() {
        PrepareDerivedBacking::Ready { backing, .. } => backing,
        PrepareDerivedBacking::InProgress(_) => panic!("test cache unexpectedly busy"),
    }
}

#[test]
fn exact_planes_match_current_jpeg_webp_tiff_and_complex_png_decoders() {
    let directory = TestDirectory::new("decoder-parity");
    let originals = test_pixels(13, 9, 37);
    let sources = [
        (directory.path().join("small.jpg"), ImageFormat::Jpeg),
        (directory.path().join("small.webp"), ImageFormat::WebP),
        (directory.path().join("small.tiff"), ImageFormat::Tiff),
    ];
    for (path, format) in &sources {
        DynamicImage::ImageRgba8(originals.clone())
            .save_with_format(path, *format)
            .unwrap();
    }
    // image-webp's encoder emits lossless WebP, exercising its opaque RGB path.
    let opaque_lossless_webp = directory.path().join("small-opaque-lossless.webp");
    DynamicImage::ImageRgb8(image::RgbImage::from_fn(13, 9, |x, y| {
        let pixel = originals.get_pixel(x, y);
        image::Rgb([pixel[0], pixel[1], pixel[2]])
    }))
    .save_with_format(&opaque_lossless_webp, ImageFormat::WebP)
    .unwrap();
    let adam7 = directory.path().join("small-adam7.png");
    write_adam7_rgba8(&adam7, &originals);
    let adam7_luma = directory.path().join("small-adam7-luma.png");
    let luma = image::GrayImage::from_fn(13, 9, |x, y| image::Luma([(x * 17 + y * 23) as u8]));
    write_adam7_8bit(&adam7_luma, 13, 9, 0, 1, luma.as_raw());
    let adam7_luma_alpha = directory.path().join("small-adam7-luma-alpha.png");
    let luma_alpha = image::GrayAlphaImage::from_fn(13, 9, |x, y| {
        image::LumaA([(x * 7 + y * 19) as u8, (x * 31 + y * 3) as u8])
    });
    write_adam7_8bit(&adam7_luma_alpha, 13, 9, 4, 2, luma_alpha.as_raw());
    let adam7_one_bit = directory.path().join("small-adam7-one-bit.png");
    let one_bit = (0..13 * 9)
        .map(|index| u8::from(index % 3 == 0 || index % 7 == 0))
        .collect::<Vec<_>>();
    write_adam7_1bit(&adam7_one_bit, 13, 9, &one_bit);
    let adam7_four_bit = directory.path().join("small-adam7-four-bit.png");
    let four_bit = (0..13 * 9)
        .map(|index| (index % 16) as u8)
        .collect::<Vec<_>>();
    write_adam7_packed(&adam7_four_bit, 13, 9, 4, 0, &four_bit, None, None);
    let adam7_indexed_transparency = directory.path().join("small-adam7-indexed-trns.png");
    let indexed = (0..13 * 9)
        .map(|index| (index % 4) as u8)
        .collect::<Vec<_>>();
    write_adam7_packed(
        &adam7_indexed_transparency,
        13,
        9,
        2,
        3,
        &indexed,
        Some(&[12, 34, 56, 78, 90, 123, 145, 167, 189, 211, 233, 255]),
        Some(&[255, 173, 61, 0]),
    );
    let cmyk_tiff = directory.path().join("small-cmyk.tiff");
    write_cmyk8_tiff(&cmyk_tiff, 13, 9);
    let compressed_tiff = directory.path().join("incompressible-deflate.tiff");
    write_incompressible_deflate_tiff(&compressed_tiff, 257, 257);

    for path in sources.iter().map(|(path, _)| path).chain([
        &opaque_lossless_webp,
        &adam7,
        &adam7_luma,
        &adam7_luma_alpha,
        &adam7_one_bit,
        &adam7_four_bit,
        &adam7_indexed_transparency,
        &cmyk_tiff,
        &compressed_tiff,
    ]) {
        let expected = image::open(path).unwrap().to_rgba8();
        let cache = cache(&directory.path().join("cache"));
        let backing = prepare_ready(&cache, path);
        let actual = backing
            .read_exact_region(PixelRegion {
                x: 0,
                y: 0,
                width: expected.width(),
                height: expected.height(),
            })
            .unwrap();
        assert_eq!(actual, expected, "backing mismatch for {}", path.display());
        drop(backing);
        assert!(matches!(
            cache.prepare(path).unwrap(),
            PrepareDerivedBacking::Ready { created: false, .. }
        ));
    }
}

#[test]
fn preparation_memory_plan_separates_publication_from_decoder_owned_buffers() {
    let directory = TestDirectory::new("memory-plan");
    let rgb = directory.path().join("rgb.webp");
    DynamicImage::ImageRgb8(image::RgbImage::from_fn(31, 17, |x, y| {
        image::Rgb([(x * 3) as u8, (y * 5) as u8, (x + y) as u8])
    }))
    .save_with_format(&rgb, ImageFormat::WebP)
    .unwrap();
    let cache = cache(&directory.path().join("cache"));
    let identity = cache.identify(&rgb).unwrap();
    let plan = cache.preparation_memory_plan(&identity).unwrap();
    let pixels = 31_u64 * 17;
    assert_eq!(plan.decoded_surface_bytes(), pixels * 3);
    assert_eq!(plan.conversion_row_bytes(), 31 * 4);
    assert_eq!(plan.decoder_scratch_reservation_bytes(), pixels * 4);
    assert_eq!(plan.encoded_input_reservation_bytes(), 0);
    assert_eq!(plan.known_resident_reservation_bytes(), pixels * 7);
    assert_eq!(plan.enforced_peak_bytes(), None);
    assert_eq!(plan.full_plane_copy_bytes(), 0);

    let tiff = directory.path().join("rgba.tiff");
    DynamicImage::ImageRgba8(test_pixels(31, 17, 67))
        .save_with_format(&tiff, ImageFormat::Tiff)
        .unwrap();
    let identity = cache.identify(&tiff).unwrap();
    let plan = cache.preparation_memory_plan(&identity).unwrap();
    assert_eq!(plan.decoded_surface_bytes(), pixels * 4);
    let tiff_scratch = pixels * 10 + 64 * 1_024;
    assert_eq!(plan.decoder_scratch_reservation_bytes(), tiff_scratch);
    assert_eq!(
        plan.known_resident_reservation_bytes(),
        pixels * 4 + tiff_scratch
    );
    drop(prepare_ready(&cache, &tiff));
    let warm_restricted = DerivedBackingCache::new(
        cache.root(),
        DerivedBackingLimits {
            max_known_resident_bytes: 1,
            ..DerivedBackingLimits::default()
        },
    );
    assert!(matches!(
        warm_restricted.prepare(&tiff).unwrap(),
        PrepareDerivedBacking::Ready { created: false, .. }
    ));
    let too_small = DerivedBackingCache::new(
        directory.path().join("tiny-resident-cache"),
        DerivedBackingLimits {
            max_known_resident_bytes: plan.known_resident_reservation_bytes() - 1,
            ..DerivedBackingLimits::default()
        },
    );
    assert!(too_small.prepare(&tiff).is_err());

    let cmyk = directory.path().join("cmyk.tiff");
    write_cmyk8_tiff(&cmyk, 31, 17);
    let identity = cache.identify(&cmyk).unwrap();
    let plan = cache.preparation_memory_plan(&identity).unwrap();
    assert_eq!(identity.descriptor().color_encoding, "rgb8");
    assert_eq!(plan.decoded_surface_bytes(), pixels * 3);
    assert_eq!(plan.conversion_row_bytes(), 31 * 4);
    assert_eq!(plan.decoder_scratch_reservation_bytes(), tiff_scratch);
    assert_eq!(
        plan.known_resident_reservation_bytes(),
        pixels * 3 + tiff_scratch
    );

    let rgba = directory.path().join("rgba-adam7.png");
    write_adam7_rgba8(&rgba, &test_pixels(31, 17, 41));
    let identity = cache.identify(&rgba).unwrap();
    let plan = cache.preparation_memory_plan(&identity).unwrap();
    assert_eq!(plan.decoded_surface_bytes(), pixels * 4);
    assert_eq!(plan.conversion_row_bytes(), 0);
    assert_eq!(plan.decoder_scratch_reservation_bytes(), 0);
    assert_eq!(plan.encoded_input_reservation_bytes(), 0);
    assert_eq!(plan.known_resident_reservation_bytes(), pixels * 4);
    assert_eq!(plan.enforced_peak_bytes(), None);
    assert_eq!(plan.full_plane_copy_bytes(), 0);

    let jpeg = directory.path().join("buffered.jpg");
    DynamicImage::ImageRgb8(image::RgbImage::from_fn(31, 17, |x, y| {
        image::Rgb([(x * 11) as u8, (y * 13) as u8, (x + y * 2) as u8])
    }))
    .save_with_format(&jpeg, ImageFormat::Jpeg)
    .unwrap();
    let identity = cache.identify(&jpeg).unwrap();
    let plan = cache.preparation_memory_plan(&identity).unwrap();
    let encoded_limit = DerivedBackingLimits::default().max_encoded_source_bytes;
    assert_eq!(plan.decoder_scratch_reservation_bytes(), 0);
    assert_eq!(plan.encoded_input_reservation_bytes(), encoded_limit);
    assert_eq!(
        plan.known_resident_reservation_bytes(),
        encoded_limit + pixels * 3
    );
    assert_eq!(plan.enforced_peak_bytes(), None);
}

#[test]
fn process_wide_decode_permit_serializes_different_workers() {
    let _serial = crate::raster_backing_cache::cache_test_serial();
    let (first_acquired_tx, first_acquired_rx) = mpsc::channel();
    let (release_first_tx, release_first_rx) = mpsc::channel();
    let first = thread::spawn(move || {
        crate::raster_backing_cache::prepare::with_full_raster_decode_permit_for_test(|| {
            first_acquired_tx.send(()).unwrap();
            release_first_rx.recv().unwrap();
        });
    });
    first_acquired_rx.recv().unwrap();

    let (second_started_tx, second_started_rx) = mpsc::channel();
    let (second_acquired_tx, second_acquired_rx) = mpsc::channel();
    let second = thread::spawn(move || {
        second_started_tx.send(()).unwrap();
        crate::raster_backing_cache::prepare::with_full_raster_decode_permit_for_test(|| {
            second_acquired_tx.send(()).unwrap();
        });
    });
    second_started_rx.recv().unwrap();
    assert!(
        second_acquired_rx
            .recv_timeout(Duration::from_millis(100))
            .is_err()
    );
    release_first_tx.send(()).unwrap();
    second_acquired_rx
        .recv_timeout(Duration::from_secs(2))
        .unwrap();
    first.join().unwrap();
    second.join().unwrap();
}

#[test]
fn row_seeked_reads_cross_row_boundaries_exactly() {
    let directory = TestDirectory::new("row-boundaries");
    let source = directory.path().join("rows.webp");
    DynamicImage::ImageRgba8(test_pixels(17, 12, 83))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let expected = image::open(&source).unwrap().to_rgba8();
    let backing = prepare_ready(&cache(&directory.path().join("cache")), &source);
    let region = PixelRegion {
        x: 13,
        y: 4,
        width: 3,
        height: 5,
    };
    let actual = backing.read_exact_region(region).unwrap();
    let expected =
        image::imageops::crop_imm(&expected, region.x, region.y, region.width, region.height)
            .to_image();
    assert_eq!(actual, expected);
}

#[test]
fn corrupt_or_truncated_plane_is_rejected_before_use() {
    let directory = TestDirectory::new("corrupt");
    let source = directory.path().join("source.jpg");
    DynamicImage::ImageRgba8(test_pixels(10, 8, 17))
        .save_with_format(&source, ImageFormat::Jpeg)
        .unwrap();
    let cache = cache(&directory.path().join("cache"));
    let identity = cache.identify(&source).unwrap();
    let backing = prepare_ready(&cache, &source);
    let plane = backing.plane_path().to_owned();
    make_writable(&plane, &fs::metadata(&plane).unwrap());
    OpenOptions::new()
        .write(true)
        .truncate(true)
        .open(&plane)
        .unwrap();
    assert!(cache.open_ready(&identity).is_err());
}

#[cfg(unix)]
#[test]
fn ready_provider_keeps_validated_plane_handle_after_path_swap() {
    let directory = TestDirectory::new("retained-handle");
    let source = directory.path().join("source.webp");
    DynamicImage::ImageRgba8(test_pixels(12, 9, 61))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let expected = image::open(&source).unwrap().to_rgba8();
    let cache = cache(&directory.path().join("cache"));
    let backing = prepare_ready(&cache, &source);
    let plane_path = backing.plane_path().to_owned();
    let moved_plane = plane_path.with_extension("validated");
    fs::rename(&plane_path, &moved_plane).unwrap();
    fs::write(&plane_path, vec![0; expected.as_raw().len()]).unwrap();

    let actual = backing
        .read_exact_region(PixelRegion {
            x: 0,
            y: 0,
            width: expected.width(),
            height: expected.height(),
        })
        .unwrap();
    assert_eq!(actual, expected);
}

#[test]
fn source_mutation_changes_the_content_address() {
    let directory = TestDirectory::new("mutation");
    let source = directory.path().join("mutable.webp");
    DynamicImage::ImageRgba8(test_pixels(9, 7, 1))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let cache = cache(&directory.path().join("cache"));
    let first = cache.identify(&source).unwrap();
    DynamicImage::ImageRgba8(test_pixels(9, 7, 211))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let second = cache.identify(&source).unwrap();
    assert_ne!(first.source_sha256(), second.source_sha256());
    assert_ne!(first.key(), second.key());
}

#[test]
fn prepare_identified_rejects_a_source_changed_after_identification() {
    let directory = TestDirectory::new("identified-source-change");
    let source = directory.path().join("mutable.webp");
    DynamicImage::ImageRgba8(test_pixels(9, 7, 1))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let cache = cache(&directory.path().join("cache"));
    let identity = cache.identify(&source).unwrap();
    DynamicImage::ImageRgba8(test_pixels(9, 7, 211))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let error = match cache.prepare_identified(&source, &identity) {
        Ok(_) => panic!("changed source unexpectedly prepared"),
        Err(error) => error,
    };
    assert!(
        error
            .to_string()
            .contains("changed before its derived backing was prepared")
    );
}

#[test]
fn busy_prepare_identified_retry_does_not_rehash_or_reinspect() {
    let directory = TestDirectory::new("identified-busy-retry");
    let source = directory.path().join("source.webp");
    DynamicImage::ImageRgba8(test_pixels(8, 6, 91))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let cache_root = directory.path().join("cache");
    fs::create_dir(&cache_root).unwrap();
    let cache = cache(&cache_root);
    let identity = cache.identify(&source).unwrap();
    let lock = OpenOptions::new()
        .create(true)
        .read(true)
        .write(true)
        .truncate(false)
        .open(cache_root.join(".prepare-lock"))
        .unwrap();
    lock.try_lock_exclusive().unwrap();
    let parked_source = source.with_extension("parked");
    fs::rename(&source, &parked_source).unwrap();
    assert!(matches!(
        cache.prepare_identified(&source, &identity).unwrap(),
        PrepareDerivedBacking::InProgress(returned) if returned == identity
    ));
    fs::rename(&parked_source, &source).unwrap();
    FileExt::unlock(&lock).unwrap();
    assert!(matches!(
        cache.prepare_identified(&source, &identity).unwrap(),
        PrepareDerivedBacking::Ready { created: true, .. }
    ));
}

#[test]
fn derived_capability_is_not_ready_before_atomic_publication() {
    let directory = TestDirectory::new("not-ready");
    let source = directory.path().join("source.jpg");
    DynamicImage::ImageRgba8(test_pixels(8, 6, 53))
        .save_with_format(&source, ImageFormat::Jpeg)
        .unwrap();
    let inspected = inspect_raster_region_source(&source).unwrap();
    assert_eq!(
        inspected.info.capability,
        RegionReadCapability::DerivedBacking
    );
    assert_eq!(inspected.info.readiness, RegionReadiness::NeedsPreparation);
    let cache = cache(&directory.path().join("cache"));
    let identity = cache.identify(&source).unwrap();
    assert!(cache.open_ready(&identity).unwrap().is_none());
}

#[test]
fn prepare_lock_is_nonblocking_and_released_for_the_next_builder() {
    let directory = TestDirectory::new("single-flight");
    let source = directory.path().join("source.webp");
    DynamicImage::ImageRgba8(test_pixels(8, 6, 91))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let cache_root = directory.path().join("cache");
    fs::create_dir(&cache_root).unwrap();
    let lock = OpenOptions::new()
        .create(true)
        .read(true)
        .write(true)
        .truncate(false)
        .open(cache_root.join(".prepare-lock"))
        .unwrap();
    lock.try_lock_exclusive().unwrap();
    match cache(&cache_root).prepare(&source).unwrap() {
        PrepareDerivedBacking::InProgress(identity) => {
            assert_eq!(identity.descriptor().width, 8);
        }
        PrepareDerivedBacking::Ready { .. } => panic!("locked cache unexpectedly prepared"),
    }
    FileExt::unlock(&lock).unwrap();
    assert!(matches!(
        cache(&cache_root).prepare(&source).unwrap(),
        PrepareDerivedBacking::Ready { created: true, .. }
    ));
}

#[test]
fn stale_temporary_planes_are_scavenged_and_do_not_consume_quota() {
    let directory = TestDirectory::new("stale-temporary");
    let source = directory.path().join("source.webp");
    DynamicImage::ImageRgba8(test_pixels(8, 6, 15))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let cache_root = directory.path().join("cache");
    fs::create_dir(&cache_root).unwrap();
    fs::create_dir(version_root(&cache_root)).unwrap();
    let limits = DerivedBackingLimits {
        max_cache_bytes: 2_048,
        ..DerivedBackingLimits::default()
    };
    let cache = DerivedBackingCache::new(&cache_root, limits);
    let identity = cache.identify(&source).unwrap();
    let stale = version_root(&cache_root).join(format!(".tmp-{}-999-1", identity.key()));
    fs::create_dir(&stale).unwrap();
    let stale_plane = File::create(stale.join("pixels.rgba8")).unwrap();
    stale_plane.set_len(1_024).unwrap();
    drop(stale_plane);
    let legacy_stale = cache_root.join(format!(".tmp-{}-999-2", identity.key()));
    fs::create_dir(&legacy_stale).unwrap();
    File::create(legacy_stale.join("pixels.rgba8"))
        .unwrap()
        .set_len(1_024)
        .unwrap();
    let invalid = version_root(&cache_root).join(".tmp-not-a-cache-build");
    fs::create_dir(&invalid).unwrap();
    File::create(invalid.join("pixels.rgba8"))
        .unwrap()
        .set_len(1_024)
        .unwrap();

    assert!(matches!(
        cache.prepare(&source).unwrap(),
        PrepareDerivedBacking::Ready { created: true, .. }
    ));
    assert!(!stale.exists());
    assert!(!legacy_stale.exists());
    assert!(invalid.exists());
}

#[cfg(unix)]
#[test]
fn cache_links_are_rejected_and_scavenging_never_traverses_targets() {
    use std::os::unix::fs::symlink;

    let directory = TestDirectory::new("link-safety");
    let source = directory.path().join("source.webp");
    DynamicImage::ImageRgba8(test_pixels(8, 6, 45))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let cache_root = directory.path().join("cache");
    let cache = cache(&cache_root);
    let identity = cache.identify(&source).unwrap();
    drop(prepare_ready(&cache, &source));

    let plane = entry_path(&cache_root, identity.key()).join("pixels.rgba8");
    let external_plane = directory.path().join("external-plane");
    fs::rename(&plane, &external_plane).unwrap();
    symlink(&external_plane, &plane).unwrap();
    assert!(cache.open_ready(&identity).is_err());

    let external_directory = directory.path().join("external-directory");
    fs::create_dir(&external_directory).unwrap();
    let sentinel = external_directory.join("must-survive");
    fs::write(&sentinel, b"safe").unwrap();
    let stale = version_root(&cache_root).join(format!(".tmp-{}-321-7", identity.key()));
    fs::create_dir(&stale).unwrap();
    symlink(&external_directory, stale.join("outside")).unwrap();
    assert!(cache.prepare(&source).is_ok());
    assert_eq!(fs::read(&sentinel).unwrap(), b"safe");
    assert!(!stale.exists());
}

#[test]
fn ready_and_manifest_metadata_are_bounded_before_parsing() {
    let directory = TestDirectory::new("metadata-limits");
    let source = directory.path().join("source.jpg");
    DynamicImage::ImageRgba8(test_pixels(8, 6, 77))
        .save_with_format(&source, ImageFormat::Jpeg)
        .unwrap();
    let cache = cache(&directory.path().join("cache"));
    let identity = cache.identify(&source).unwrap();
    drop(prepare_ready(&cache, &source));
    let entry = entry_path(cache.root(), identity.key());
    let ready = entry.join("ready");
    make_writable(&ready, &fs::metadata(&ready).unwrap());
    fs::write(&ready, vec![b'a'; 129]).unwrap();
    assert!(cache.open_ready(&identity).is_err());

    drop(prepare_ready(&cache, &source));
    let manifest = entry.join("manifest.json");
    make_writable(&manifest, &fs::metadata(&manifest).unwrap());
    fs::write(&manifest, vec![b' '; 64 * 1_024 + 1]).unwrap();
    assert!(cache.open_ready(&identity).is_err());
}

#[test]
fn noninterlaced_png_stays_sequential_and_adam7_requires_backing() {
    let directory = TestDirectory::new("png-policy");
    let pixels = test_pixels(9, 7, 31);
    let sequential = directory.path().join("sequential.png");
    pixels.save(&sequential).unwrap();
    let adam7 = directory.path().join("adam7.png");
    write_adam7_rgba8(&adam7, &pixels);
    let sequential = inspect_raster_region_source(&sequential).unwrap().info;
    let adam7 = inspect_raster_region_source(&adam7).unwrap().info;
    assert_eq!(
        (sequential.descriptor.width, sequential.descriptor.height),
        (9, 7)
    );
    assert_eq!(sequential.descriptor.color_encoding, "rgba8");
    assert_eq!(
        sequential.capability,
        RegionReadCapability::SequentialBounded
    );
    assert_eq!(sequential.readiness, RegionReadiness::Ready);
    assert_eq!(adam7.capability, RegionReadCapability::DerivedBacking);
    assert_eq!(adam7.readiness, RegionReadiness::NeedsPreparation);
}

#[test]
fn encoded_source_hashing_enforces_the_read_limit() {
    let directory = TestDirectory::new("encoded-limit");
    let source = directory.path().join("source.webp");
    DynamicImage::ImageRgba8(test_pixels(8, 6, 33))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let source_bytes = fs::metadata(&source).unwrap().len();
    let cache = DerivedBackingCache::new(
        directory.path().join("cache"),
        DerivedBackingLimits {
            max_encoded_source_bytes: source_bytes - 1,
            ..DerivedBackingLimits::default()
        },
    );
    assert!(cache.identify(&source).is_err());
}

#[test]
fn high_precision_png_and_tiff_stay_full_decode_only_while_rgba8_tiff_uses_a_backing() {
    let directory = TestDirectory::new("precision-policy");
    let sixteen_bit = directory.path().join("sixteen.png");
    DynamicImage::ImageRgba16(image::ImageBuffer::from_pixel(
        6,
        4,
        image::Rgba([123_u16, 4_567, 32_000, u16::MAX]),
    ))
    .save(&sixteen_bit)
    .unwrap();
    let tiff = directory.path().join("tiles-later.tiff");
    DynamicImage::ImageRgba8(test_pixels(6, 4, 19))
        .save_with_format(&tiff, ImageFormat::Tiff)
        .unwrap();
    let sixteen_bit_tiff = directory.path().join("sixteen.tiff");
    DynamicImage::ImageRgba16(image::ImageBuffer::from_pixel(
        6,
        4,
        image::Rgba([123_u16, 4_567, 32_000, u16::MAX]),
    ))
    .save_with_format(&sixteen_bit_tiff, ImageFormat::Tiff)
    .unwrap();
    let float_tiff = directory.path().join("float.tiff");
    write_rgb32f_tiff(&float_tiff, 6, 4);

    let sixteen_bit = inspect_raster_region_source(&sixteen_bit).unwrap().info;
    assert_eq!(sixteen_bit.capability, RegionReadCapability::FullDecodeOnly);
    assert_eq!(sixteen_bit.readiness, RegionReadiness::Unsupported);
    let tiff = inspect_raster_region_source(&tiff).unwrap().info;
    assert_eq!(tiff.capability, RegionReadCapability::DerivedBacking);
    assert_eq!(tiff.readiness, RegionReadiness::NeedsPreparation);
    for path in [&sixteen_bit_tiff, &float_tiff] {
        let inspected = inspect_raster_region_source(path).unwrap().info;
        assert_eq!(inspected.capability, RegionReadCapability::FullDecodeOnly);
        assert_eq!(inspected.readiness, RegionReadiness::Unsupported);
    }
}

#[test]
fn plane_and_region_limits_are_enforced_before_large_work() {
    let directory = TestDirectory::new("limits");
    let source = directory.path().join("source.webp");
    DynamicImage::ImageRgba8(test_pixels(8, 6, 101))
        .save_with_format(&source, ImageFormat::WebP)
        .unwrap();
    let tiny_plane = DerivedBackingCache::new(
        directory.path().join("tiny-plane-cache"),
        DerivedBackingLimits {
            max_plane_bytes: 64,
            ..DerivedBackingLimits::default()
        },
    );
    assert!(tiny_plane.prepare(&source).is_err());

    let tiny_regions = DerivedBackingCache::new(
        directory.path().join("tiny-region-cache"),
        DerivedBackingLimits {
            max_region_pixels: 4,
            ..DerivedBackingLimits::default()
        },
    );
    let backing = prepare_ready(&tiny_regions, &source);
    assert!(
        backing
            .read_exact_region(PixelRegion {
                x: 0,
                y: 0,
                width: 3,
                height: 2,
            })
            .is_err()
    );
}

fn write_adam7_rgba8(path: &Path, pixels: &RgbaImage) {
    write_adam7_8bit(path, pixels.width(), pixels.height(), 6, 4, pixels.as_raw());
}

fn write_cmyk8_tiff(path: &Path, width: u32, height: u32) {
    let pixels = (0..width * height)
        .flat_map(|index| {
            [
                (index.wrapping_mul(17) % 256) as u8,
                (index.wrapping_mul(31) % 256) as u8,
                (index.wrapping_mul(7) % 256) as u8,
                (index.wrapping_mul(3) % 96) as u8,
            ]
        })
        .collect::<Vec<_>>();
    let file = File::create(path).unwrap();
    TiffEncoder::new(file)
        .unwrap()
        .write_image::<colortype::CMYK8>(width, height, &pixels)
        .unwrap();
}

fn write_incompressible_deflate_tiff(path: &Path, width: u32, height: u32) {
    let mut state = 0x6d2b_79f5_u32;
    let pixels = (0..u64::from(width) * u64::from(height) * 4)
        .map(|_| {
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            state as u8
        })
        .collect::<Vec<_>>();
    let file = File::create(path).unwrap();
    TiffEncoder::new(file)
        .unwrap()
        .with_compression(TiffCompression::Deflate(DeflateLevel::Fast))
        .write_image::<colortype::RGBA8>(width, height, &pixels)
        .unwrap();
}

fn write_rgb32f_tiff(path: &Path, width: u32, height: u32) {
    let pixels = (0..width * height)
        .flat_map(|index| {
            let value = index as f32 / (width * height).max(1) as f32;
            [value, 1.0 - value, value * 0.5]
        })
        .collect::<Vec<_>>();
    let file = File::create(path).unwrap();
    TiffEncoder::new(file)
        .unwrap()
        .write_image::<colortype::RGB32Float>(width, height, &pixels)
        .unwrap();
}

fn write_adam7_1bit(path: &Path, width: u32, height: u32, pixels: &[u8]) {
    write_adam7_packed(path, width, height, 1, 0, pixels, None, None);
}

#[allow(clippy::too_many_arguments)]
fn write_adam7_packed(
    path: &Path,
    width: u32,
    height: u32,
    bit_depth: u8,
    png_color_type: u8,
    pixels: &[u8],
    palette: Option<&[u8]>,
    transparency: Option<&[u8]>,
) {
    let mut filtered = Vec::new();
    for &(start_x, start_y, step_x, step_y) in &[
        (0, 0, 8, 8),
        (4, 0, 8, 8),
        (0, 4, 4, 8),
        (2, 0, 4, 4),
        (0, 2, 2, 4),
        (1, 0, 2, 2),
        (0, 1, 1, 2),
    ] {
        for y in (start_y..height).step_by(step_y) {
            if start_x >= width {
                continue;
            }
            filtered.push(0);
            let mut packed = 0_u8;
            let mut used = 0_u8;
            for x in (start_x..width).step_by(step_x) {
                packed |= (pixels[(y * width + x) as usize] & ((1_u8 << bit_depth) - 1))
                    << (8 - bit_depth - used);
                used += bit_depth;
                if used == 8 {
                    filtered.push(packed);
                    packed = 0;
                    used = 0;
                }
            }
            if used != 0 {
                filtered.push(packed);
            }
        }
    }
    let mut encoder = ZlibEncoder::new(Vec::new(), Compression::default());
    encoder.write_all(&filtered).unwrap();
    let compressed = encoder.finish().unwrap();
    let mut png = Vec::from(&b"\x89PNG\r\n\x1a\n"[..]);
    let mut header = Vec::new();
    header.extend_from_slice(&width.to_be_bytes());
    header.extend_from_slice(&height.to_be_bytes());
    header.extend_from_slice(&[bit_depth, png_color_type, 0, 0, 1]);
    write_png_chunk(&mut png, b"IHDR", &header);
    if let Some(palette) = palette {
        write_png_chunk(&mut png, b"PLTE", palette);
    }
    if let Some(transparency) = transparency {
        write_png_chunk(&mut png, b"tRNS", transparency);
    }
    write_png_chunk(&mut png, b"IDAT", &compressed);
    write_png_chunk(&mut png, b"IEND", &[]);
    fs::write(path, png).unwrap();
}

fn write_adam7_8bit(
    path: &Path,
    width: u32,
    height: u32,
    png_color_type: u8,
    channels: usize,
    pixels: &[u8],
) {
    let mut filtered = Vec::new();
    for &(start_x, start_y, step_x, step_y) in &[
        (0, 0, 8, 8),
        (4, 0, 8, 8),
        (0, 4, 4, 8),
        (2, 0, 4, 4),
        (0, 2, 2, 4),
        (1, 0, 2, 2),
        (0, 1, 1, 2),
    ] {
        for y in (start_y..height).step_by(step_y) {
            if start_x >= width {
                continue;
            }
            filtered.push(0);
            for x in (start_x..width).step_by(step_x) {
                let start = (y as usize * width as usize + x as usize) * channels;
                filtered.extend_from_slice(&pixels[start..start + channels]);
            }
        }
    }
    let mut encoder = ZlibEncoder::new(Vec::new(), Compression::default());
    encoder.write_all(&filtered).unwrap();
    let compressed = encoder.finish().unwrap();
    let mut png = Vec::from(&b"\x89PNG\r\n\x1a\n"[..]);
    let mut header = Vec::new();
    header.extend_from_slice(&width.to_be_bytes());
    header.extend_from_slice(&height.to_be_bytes());
    header.extend_from_slice(&[8, png_color_type, 0, 0, 1]);
    write_png_chunk(&mut png, b"IHDR", &header);
    write_png_chunk(&mut png, b"IDAT", &compressed);
    write_png_chunk(&mut png, b"IEND", &[]);
    fs::write(path, png).unwrap();
}

fn write_png_chunk(output: &mut Vec<u8>, kind: &[u8; 4], data: &[u8]) {
    output.extend_from_slice(&(data.len() as u32).to_be_bytes());
    output.extend_from_slice(kind);
    output.extend_from_slice(data);
    let mut checksum_input = Vec::with_capacity(kind.len() + data.len());
    checksum_input.extend_from_slice(kind);
    checksum_input.extend_from_slice(data);
    output.extend_from_slice(&crc32(&checksum_input).to_be_bytes());
}

fn crc32(bytes: &[u8]) -> u32 {
    let mut crc = u32::MAX;
    for byte in bytes {
        crc ^= u32::from(*byte);
        for _ in 0..8 {
            crc = (crc >> 1) ^ (0xedb8_8320 & (0_u32.wrapping_sub(crc & 1)));
        }
    }
    !crc
}
