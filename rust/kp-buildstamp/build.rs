include!("src/stamped_commit.rs");

fn main() {
    let raw = std::env::var("KP_BUILD_COMMIT").unwrap_or_else(|_| "unknown".into());
    let commit = stamped_commit(&raw);
    let dirty_raw = std::env::var("KP_BUILD_DIRTY").unwrap_or_else(|_| "false".into());
    let dirty = if dirty_raw == "true" { "true" } else { "false" };
    println!("cargo:rustc-env=KP_BUILD_COMMIT={commit}");
    println!("cargo:rustc-env=KP_BUILD_DIRTY={dirty}");
    println!("cargo:rerun-if-env-changed=KP_BUILD_COMMIT");
    println!("cargo:rerun-if-env-changed=KP_BUILD_DIRTY");
}
