//! Gives the Windows executable its icon: Spectrum's, or Spectrum Dev's when
//! `SPECTRUM_FLAVOR=dev`.

fn main() {
    println!("cargo:rerun-if-env-changed=SPECTRUM_FLAVOR");
    #[cfg(windows)]
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        let dev = std::env::var("SPECTRUM_FLAVOR").as_deref() == Ok("dev");
        let (name, title) = if dev {
            ("SpectrumDev", "Spectrum Dev")
        } else {
            ("Spectrum", "Spectrum")
        };
        let icon = format!("../../assets/branding/windows/{name}.ico");
        println!("cargo:rerun-if-changed={icon}");
        let mut resource = winresource::WindowsResource::new();
        resource.set_icon(&icon);
        resource.set("ProductName", title);
        resource.set("FileDescription", title);
        resource
            .compile()
            .expect("could not embed the Windows icon");
    }
}
