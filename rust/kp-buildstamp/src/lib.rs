#[cfg(test)]
mod stamped_commit_tests {
    include!("stamped_commit.rs");
}

/// Line printed by a bare `--version`.
pub fn line(commit: &str, dirty: &str) -> String {
    let commit = if commit.is_empty() { "unknown" } else { commit };
    let dirty = if commit == "unknown" {
        "unknown"
    } else if dirty == "true" {
        "true"
    } else {
        "false"
    };
    format!("kp-build {commit} dirty={dirty}")
}

/// Stamp embedded by `build.rs` from `KP_BUILD_COMMIT` and `KP_BUILD_DIRTY`.
pub fn embedded_line() -> String {
    line(env!("KP_BUILD_COMMIT"), env!("KP_BUILD_DIRTY"))
}

/// A bare `--version` is the build stamp. A following operand is not
/// (`kp-cve-lookup --version 9.6p1` is a product version; the Rust tools
/// use the same rule).
pub fn wants_stamp(args: &[impl AsRef<str>]) -> bool {
    let args: Vec<&str> = args.iter().map(|a| a.as_ref()).collect();
    for (i, a) in args.iter().enumerate() {
        if *a != "--version" {
            continue;
        }
        if let Some(next) = args.get(i + 1) {
            if !next.is_empty() && !next.starts_with('-') {
                continue;
            }
        }
        return true;
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn line_formats_commit_and_dirty() {
        assert_eq!(line("abc123", "false"), "kp-build abc123 dirty=false");
        assert_eq!(line("abc123", "true"), "kp-build abc123 dirty=true");
        assert_eq!(line("", "nope"), "kp-build unknown dirty=unknown");
        assert_eq!(line("unknown", "false"), "kp-build unknown dirty=unknown");
    }

    #[test]
    fn bare_version_only() {
        assert!(wants_stamp(&["--version"]));
        assert!(wants_stamp(&["--product", "OpenSSH", "--version"]));
        assert!(!wants_stamp(&["--version", "9.6p1"]));
        let none: [&str; 0] = [];
        assert!(!wants_stamp(&none));
    }

    #[test]
    fn embedded_line_has_the_prefix() {
        let got = embedded_line();
        assert!(got.starts_with("kp-build "), "{got}");
        assert!(got.contains(" dirty="), "{got}");
    }
}
