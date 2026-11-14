//! Live HTTPS check (ignored by default — needs network).
//!
//!   cargo test -p kp-notify-webhook -- --ignored --nocapture
//!
//! Confirms rustls actually completes TLS to a public echo endpoint.

use std::time::Duration;

use kp_notify_webhook::Poster;

struct ReqwestPoster;

impl Poster for ReqwestPoster {
    fn post_json(&self, url: &str, body: &str, timeout: Duration) -> Result<u16, String> {
        let client = reqwest::blocking::Client::builder()
            .timeout(timeout)
            .use_rustls_tls()
            .build()
            .map_err(|e| e.to_string())?;
        let resp = client
            .post(url)
            .header("Content-Type", "application/json")
            .body(body.to_string())
            .send()
            .map_err(|e| e.to_string())?;
        Ok(resp.status().as_u16())
    }
}

#[test]
#[ignore]
fn httpbin_https_post_via_rustls() {
    let poster = ReqwestPoster;
    let code = poster
        .post_json(
            "https://httpbin.org/post",
            r#"{"text":"kp-notify-webhook live","content":"kp-notify-webhook live","source":"keen-platypus"}"#,
            Duration::from_secs(30),
        )
        .expect("https://httpbin.org/post must be reachable for this ignored test");
    assert!((200..300).contains(&code), "httpbin POST HTTP {code}");
}
