//! Helpers for `kp-notify-signal` (faithful port of `bin/kp-notify-signal`).

use std::process::Command;
use std::thread;
use std::time::Duration;

pub const EXIT_FAIL: i32 = 1;
pub const EXIT_EMPTY_MESSAGE: i32 = 2;
pub const EXIT_BAD_CONFIG: i32 = 3;
pub const EXIT_API_DOWN: i32 = 4;

/// Hub index digest for tag `0.100` (same index as `latest` on 2026-09-19).
/// Pin by digest so a retagged `:latest` cannot change what we run (#186).
pub const SIGNAL_CLI_REST_API_IMAGE: &str = concat!(
    "bbernhard/signal-cli-rest-api:0.100@",
    "sha256:2399d449123cdad56c4d859277e3b9127e1a00c4d2ab4601c239882609286cf8",
);

/// Loopback only — `8080:8080` would publish 0.0.0.0 (#186).
pub const SIGNAL_CLI_REST_API_PUBLISH: &str = "127.0.0.1:8080:8080";

pub fn apply_stage(msg: &str, stage: Option<&str>) -> String {
    match stage {
        Some(s) if !s.is_empty() => format!("[KP estágio {s}] {msg}"),
        _ => msg.to_string(),
    }
}

pub fn parse_recipients(raw: &str) -> Vec<String> {
    raw.split(',')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .collect()
}

pub fn payload_json(message: &str, number: &str, recipients: &[String]) -> String {
    serde_json::json!({
        "message": message,
        "number": number,
        "recipients": recipients,
    })
    .to_string()
}

pub fn join_url(base: &str, path: &str) -> String {
    format!("{}{}", base.trim_end_matches('/'), path)
}

pub trait SignalApi {
    fn health(&self, url: &str, timeout: Duration) -> bool;
    fn send(&self, url: &str, body: &str, timeout: Duration) -> Result<u16, String>;
}

pub fn maybe_autostart(autostart: bool, api_url: &str, api: &impl SignalApi) -> Result<(), i32> {
    if !autostart {
        return Err(EXIT_API_DOWN);
    }
    let runtime = if command_exists("podman") {
        "podman"
    } else if command_exists("docker") {
        "docker"
    } else {
        eprintln!("kp-notify-signal: API fora do ar e sem podman/docker para cold-start");
        return Err(EXIT_API_DOWN);
    };
    let names = Command::new(runtime)
        .args(["ps", "--format", "{{.Names}}"])
        .output();
    let running = names
        .ok()
        .map(|o| {
            String::from_utf8_lossy(&o.stdout)
                .lines()
                .any(|l| l.trim() == "signal-api")
        })
        .unwrap_or(false);
    if !running {
        eprintln!("kp-notify-signal: subindo container signal-api (cold-standby)...");
        let status = Command::new(runtime)
            .args([
                "run",
                "-d",
                "--rm",
                "--name",
                "signal-api",
                "-p",
                SIGNAL_CLI_REST_API_PUBLISH,
                SIGNAL_CLI_REST_API_IMAGE,
            ])
            .status();
        if !status.map(|s| s.success()).unwrap_or(false) {
            return Err(EXIT_API_DOWN);
        }
    }
    for _ in 0..24 {
        if api.health(&join_url(api_url, "/v1/health"), Duration::from_secs(5)) {
            return Ok(());
        }
        thread::sleep(Duration::from_secs(5));
    }
    eprintln!("kp-notify-signal: signal-api não respondeu após cold-start");
    Err(EXIT_API_DOWN)
}

fn command_exists(name: &str) -> bool {
    Command::new(name).arg("--version").output().is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stage_prefix() {
        assert_eq!(apply_stage("done", Some("4")), "[KP estágio 4] done");
        assert_eq!(apply_stage("done", None), "done");
    }

    #[test]
    fn recipients_split_and_trim() {
        let r = parse_recipients(" +5511 , , +5522 ");
        assert_eq!(r, vec!["+5511".to_string(), "+5522".to_string()]);
    }

    #[test]
    fn payload_shape() {
        let j = payload_json("hi", "+5500", &["+5511".into()]);
        let v: serde_json::Value = serde_json::from_str(&j).unwrap();
        assert_eq!(v["message"], "hi");
        assert_eq!(v["number"], "+5500");
        assert_eq!(v["recipients"][0], "+5511");
    }

    #[test]
    fn join_strips_slash() {
        assert_eq!(
            join_url("http://127.0.0.1:8080/", "/v2/send"),
            "http://127.0.0.1:8080/v2/send"
        );
    }

    #[test]
    fn cold_start_binds_loopback_and_pins_digest() {
        assert!(SIGNAL_CLI_REST_API_PUBLISH.starts_with("127.0.0.1:"));
        assert!(!SIGNAL_CLI_REST_API_PUBLISH.starts_with("8080:"));
        assert!(SIGNAL_CLI_REST_API_IMAGE.contains("@sha256:"));
        assert!(!SIGNAL_CLI_REST_API_IMAGE.contains(":latest"));
    }
}
