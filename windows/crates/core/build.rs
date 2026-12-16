// ufbx and the small bridge are shared with the Mac app (mac/Vendor).
fn main() {
    let vendor = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../mac/Vendor");
    cc::Build::new()
        .file(vendor.join("ufbx/ufbx.c"))
        .file(vendor.join("fbx/tumble_fbx.c"))
        .include(vendor.join("ufbx"))
        .opt_level(2)
        .warnings(false)
        .compile("tumble_fbx");
    println!("cargo:rerun-if-changed={}", vendor.join("fbx").display());
}
