use std::process::Command;

#[test]
fn bare_version_prints_the_build_stamp() {
    let bin = env!("CARGO_BIN_EXE_kp-notify-webhook");
    let out = Command::new(bin)
        .arg("--version")
        .output()
        .expect("run --version");
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    let text = String::from_utf8(out.stdout).expect("utf8");
    let line = text.trim();
    assert!(line.starts_with("kp-build "), "{line}");
    assert!(line.contains(" dirty="), "{line}");
}
