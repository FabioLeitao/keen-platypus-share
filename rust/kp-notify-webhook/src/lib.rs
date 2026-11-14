//! Pure helpers for `kp-notify-webhook` (faithful port of `bin/kp-notify-webhook`).

use std::fs;
use std::io;
use std::path::Path;
use std::time::Duration;

/// Exit codes matching the bash wrapper.
pub const EXIT_PARTIAL_FAIL: i32 = 1;
pub const EXIT_EMPTY_MESSAGE: i32 = 2;
pub const EXIT_BAD_CONFIG: i32 = 3;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Destination {
    pub index: usize,
    pub url: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DestParseError {
    Empty,
}

/// Split comma-separated webhook URLs the way bash `IFS=',' read -ra` + trim does.
pub fn parse_destinations(raw: &str) -> Result<Vec<Destination>, DestParseError> {
    let mut out = Vec::new();
    let mut index = 0usize;
    for part in raw.split(',') {
        let dest: String = part.chars().filter(|c| !c.is_whitespace()).collect();
        if dest.is_empty() {
            continue;
        }
        index += 1;
        out.push(Destination { index, url: dest });
    }
    if out.is_empty() {
        return Err(DestParseError::Empty);
    }
    Ok(out)
}

/// Load `KP_WEBHOOK_URLS_FILE`: drop `#` comments and blank lines, join with commas.
pub fn load_urls_file(path: &Path) -> io::Result<String> {
    let text = fs::read_to_string(path)?;
    let mut kept = Vec::new();
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        kept.push(trimmed);
    }
    Ok(kept.join(","))
}

pub fn apply_stage(msg: &str, stage: Option<&str>) -> String {
    match stage {
        Some(s) if !s.is_empty() => format!("[KP estágio {s}] {msg}"),
        _ => msg.to_string(),
    }
}

/// JSON object with `text`, `content`, `source` — same fields as the bash+python payload.
/// `ensure_ascii`-style escaping is not required for ASCII messages; quotes and
/// control characters are escaped by serde_json.
pub fn payload_json(msg: &str) -> String {
    serde_json::json!({
        "text": msg,
        "content": msg,
        "source": "keen-platypus",
    })
    .to_string()
}

pub fn is_http_url(url: &str) -> bool {
    url.starts_with("http://") || url.starts_with("https://")
}

/// Host for logs: strip scheme, take up to first `/`. Never print the full URL.
pub fn host_for_log(url: &str) -> &str {
    let rest = url
        .strip_prefix("https://")
        .or_else(|| url.strip_prefix("http://"))
        .unwrap_or(url);
    rest.split('/').next().unwrap_or(rest)
}

pub trait Poster {
    fn post_json(&self, url: &str, body: &str, timeout: Duration) -> Result<u16, String>;
}

#[derive(Debug)]
pub struct FanoutResult {
    pub attempts: usize,
    pub fail: bool,
}

pub fn fan_out(
    dests: &[Destination],
    payload: &str,
    timeout: Duration,
    poster: &impl Poster,
    mut log: impl FnMut(&str, bool),
) -> FanoutResult {
    let mut fail = false;
    let mut attempts = 0usize;
    for d in dests {
        if !is_http_url(&d.url) {
            log(
                &format!(
                    "kp-notify-webhook: destino #{} ignorado (só http/https)",
                    d.index
                ),
                true,
            );
            fail = true;
            continue;
        }
        attempts += 1;
        let host = host_for_log(&d.url);
        match poster.post_json(&d.url, payload, timeout) {
            Ok(code) if (200..300).contains(&code) => {
                log(
                    &format!(
                        "kp-notify-webhook: destino #{} ({host}) entregue (HTTP {code})",
                        d.index
                    ),
                    false,
                );
            }
            Ok(code) => {
                log(
                    &format!(
                        "kp-notify-webhook: destino #{} ({host}) FALHOU (HTTP {code}, curl_ok=1)",
                        d.index
                    ),
                    true,
                );
                fail = true;
            }
            Err(_) => {
                log(
                    &format!(
                        "kp-notify-webhook: destino #{} ({host}) FALHOU (HTTP 000, curl_ok=0)",
                        d.index
                    ),
                    true,
                );
                fail = true;
            }
        }
    }
    FanoutResult { attempts, fail }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;
    use std::time::Duration;

    #[test]
    fn parse_skips_empty_and_strips_space() {
        let d = parse_destinations(" https://a.example , ,http://b.example ").unwrap();
        assert_eq!(d.len(), 2);
        assert_eq!(d[0].index, 1);
        assert_eq!(d[0].url, "https://a.example");
        assert_eq!(d[1].url, "http://b.example");
    }

    #[test]
    fn parse_empty_is_error() {
        assert!(parse_destinations("  , , ").is_err());
        assert!(parse_destinations("").is_err());
    }

    #[test]
    fn payload_escapes_quotes_and_newlines() {
        let j = payload_json("say \"hi\"\nnext");
        assert!(j.contains(r#"say \"hi\"\nnext"#) || j.contains("say \\\"hi\\\""));
        let v: serde_json::Value = serde_json::from_str(&j).unwrap();
        assert_eq!(v["text"], "say \"hi\"\nnext");
        assert_eq!(v["content"], "say \"hi\"\nnext");
        assert_eq!(v["source"], "keen-platypus");
        assert_eq!(v.as_object().unwrap().len(), 3);
    }

    #[test]
    fn stage_prefix() {
        assert_eq!(apply_stage("done", Some("4")), "[KP estágio 4] done");
        assert_eq!(apply_stage("done", None), "done");
    }

    #[test]
    fn host_strips_path_and_userinfo_is_in_host_segment() {
        assert_eq!(
            host_for_log("https://hooks.example/services/secret"),
            "hooks.example"
        );
        assert_eq!(host_for_log("http://127.0.0.1:9/x"), "127.0.0.1:9");
    }

    struct FakePoster {
        codes: RefCell<Vec<Result<u16, String>>>,
    }

    impl Poster for FakePoster {
        fn post_json(&self, _url: &str, _body: &str, _timeout: Duration) -> Result<u16, String> {
            let mut q = self.codes.borrow_mut();
            q.remove(0)
        }
    }

    #[test]
    fn fanout_invalid_scheme_counts_as_fail_not_attempt() {
        let dests = parse_destinations("ftp://nope,https://ok.example").unwrap();
        let poster = FakePoster {
            codes: RefCell::new(vec![Ok(200)]),
        };
        let mut logs = Vec::new();
        let r = fan_out(&dests, "{}", Duration::from_secs(1), &poster, |m, err| {
            logs.push((m.to_string(), err))
        });
        assert_eq!(r.attempts, 1);
        assert!(r.fail);
        assert!(logs.iter().any(|(m, _)| m.contains("ignorado")));
    }

    #[test]
    fn fanout_http_500_is_fail() {
        let dests = parse_destinations("https://ok.example").unwrap();
        let poster = FakePoster {
            codes: RefCell::new(vec![Ok(500)]),
        };
        let r = fan_out(&dests, "{}", Duration::from_secs(1), &poster, |_, _| {});
        assert_eq!(r.attempts, 1);
        assert!(r.fail);
    }
}
