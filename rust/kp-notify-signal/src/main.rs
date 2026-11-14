use std::env;
use std::process::ExitCode;
use std::time::Duration;

use kp_notify_signal::{
    apply_stage, join_url, maybe_autostart, parse_recipients, payload_json, SignalApi,
    EXIT_API_DOWN, EXIT_BAD_CONFIG, EXIT_EMPTY_MESSAGE, EXIT_FAIL,
};

struct ReqwestApi;

impl SignalApi for ReqwestApi {
    fn health(&self, url: &str, timeout: Duration) -> bool {
        let client = reqwest::blocking::Client::builder()
            .timeout(timeout)
            .use_rustls_tls()
            .build();
        let Ok(client) = client else {
            return false;
        };
        client.get(url).send().is_ok()
    }

    fn send(&self, url: &str, body: &str, timeout: Duration) -> Result<u16, String> {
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

fn usage() {
    println!(
        "uso: KP_SIGNAL_NUMBER=+55... KP_SIGNAL_RECIPIENTS=+55... kp-notify-signal [--stage N] \"mensagem\""
    );
}

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    if kp_buildstamp::wants_stamp(&args) {
        println!("{}", kp_buildstamp::embedded_line());
        return ExitCode::SUCCESS;
    }
    match run(args, &ReqwestApi) {
        Ok(()) => ExitCode::SUCCESS,
        Err(code) => ExitCode::from(code as u8),
    }
}

fn run(argv: Vec<String>, api: &impl SignalApi) -> Result<(), i32> {
    let mut stage: Option<String> = None;
    let mut msg = String::new();
    let mut i = 0;
    while i < argv.len() {
        match argv[i].as_str() {
            "-h" | "--help" => {
                usage();
                return Ok(());
            }
            "--stage" => {
                if i + 1 >= argv.len() {
                    eprintln!("kp-notify-signal: --stage exige um valor");
                    return Err(EXIT_EMPTY_MESSAGE);
                }
                stage = Some(argv[i + 1].clone());
                i += 2;
            }
            other => {
                msg = other.to_string();
                i += 1;
            }
        }
    }
    if msg.is_empty() {
        eprintln!("kp-notify-signal: mensagem vazia");
        return Err(EXIT_EMPTY_MESSAGE);
    }
    let api_url = env::var("KP_SIGNAL_API_URL").unwrap_or_else(|_| "http://127.0.0.1:8080".into());
    let number = env::var("KP_SIGNAL_NUMBER").unwrap_or_default();
    let recipients_raw = env::var("KP_SIGNAL_RECIPIENTS").unwrap_or_default();
    let autostart = env::var("KP_SIGNAL_AUTOSTART").unwrap_or_else(|_| "0".into()) == "1";
    let timeout_secs: u64 = env::var("KP_SIGNAL_TIMEOUT")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(15);
    if number.is_empty() {
        eprintln!(
            "kp-notify-signal: KP_SIGNAL_NUMBER não configurado — BYO-credentials, nada hardcoded (ver SETUP.md §6)"
        );
        return Err(EXIT_BAD_CONFIG);
    }
    if recipients_raw.is_empty() {
        eprintln!(
            "kp-notify-signal: KP_SIGNAL_RECIPIENTS não configurado — BYO-credentials, nada hardcoded (ver SETUP.md §6)"
        );
        return Err(EXIT_BAD_CONFIG);
    }
    let msg = apply_stage(&msg, stage.as_deref());
    let health_url = join_url(&api_url, "/v1/health");
    if !api.health(&health_url, Duration::from_secs(5)) {
        if autostart {
            let _ = maybe_autostart(true, &api_url, api);
        }
        if !api.health(&health_url, Duration::from_secs(5)) {
            eprintln!(
                "kp-notify-signal: API inacessível em {api_url} — suba o signal-api (ou KP_SIGNAL_AUTOSTART=1) e tente de novo"
            );
            return Err(EXIT_API_DOWN);
        }
    }
    let recipients = parse_recipients(&recipients_raw);
    let payload = payload_json(&msg, &number, &recipients);
    let send_url = join_url(&api_url, "/v2/send");
    match api.send(&send_url, &payload, Duration::from_secs(timeout_secs)) {
        Ok(201) => {
            println!("kp-notify-signal: entregue via {api_url}");
            Ok(())
        }
        Ok(code) => {
            eprintln!("kp-notify-signal: FALHOU (HTTP {code} em {send_url})");
            Err(EXIT_FAIL)
        }
        Err(_) => {
            eprintln!("kp-notify-signal: FALHOU (HTTP 000 em {send_url})");
            Err(EXIT_FAIL)
        }
    }
}

#[cfg(test)]
mod cli_tests {
    use super::*;
    use std::time::Duration;

    struct DownApi;
    impl SignalApi for DownApi {
        fn health(&self, _url: &str, _timeout: Duration) -> bool {
            false
        }
        fn send(&self, _url: &str, _body: &str, _timeout: Duration) -> Result<u16, String> {
            Ok(201)
        }
    }

    #[test]
    fn empty_message_is_exit_2() {
        let err = run(vec![], &DownApi).unwrap_err();
        assert_eq!(err, EXIT_EMPTY_MESSAGE);
    }
}
