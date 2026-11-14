use std::env;
use std::io::{self, Write};
use std::path::Path;
use std::process::ExitCode;
use std::time::Duration;

use kp_notify_webhook::{
    apply_stage, fan_out, load_urls_file, parse_destinations, payload_json, DestParseError, Poster,
    EXIT_BAD_CONFIG, EXIT_EMPTY_MESSAGE, EXIT_PARTIAL_FAIL,
};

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

fn usage() {
    println!("uso: KP_WEBHOOK_URLS=url1,url2 kp-notify-webhook [--stage N] \"mensagem\"");
}

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    if kp_buildstamp::wants_stamp(&args) {
        println!("{}", kp_buildstamp::embedded_line());
        return ExitCode::SUCCESS;
    }
    match run(args, &ReqwestPoster) {
        Ok(()) => ExitCode::SUCCESS,
        Err(code) => ExitCode::from(code as u8),
    }
}

fn run(argv: Vec<String>, poster: &impl Poster) -> Result<(), i32> {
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
                let v = argv.get(i + 1).cloned().unwrap_or_default();
                stage = Some(v);
                i += 2;
            }
            other => {
                msg = other.to_string();
                i += 1;
            }
        }
    }

    if msg.is_empty() {
        eprintln!("kp-notify-webhook: mensagem vazia");
        return Err(EXIT_EMPTY_MESSAGE);
    }

    let timeout_secs: u64 = env::var("KP_WEBHOOK_TIMEOUT")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(15);

    let mut urls_raw = env::var("KP_WEBHOOK_URLS").unwrap_or_default();
    if let Ok(path) = env::var("KP_WEBHOOK_URLS_FILE") {
        if !path.is_empty() {
            match load_urls_file(Path::new(&path)) {
                Ok(s) => urls_raw = s,
                Err(_) => {
                    eprintln!("kp-notify-webhook: KP_WEBHOOK_URLS_FILE ilegível: {path}");
                    return Err(EXIT_BAD_CONFIG);
                }
            }
        }
    }
    if urls_raw.trim().is_empty() {
        eprintln!(
            "kp-notify-webhook: KP_WEBHOOK_URLS/KP_WEBHOOK_URLS_FILE não configurado — BYO-credentials, nada hardcoded (ver SETUP.md §7)"
        );
        return Err(EXIT_BAD_CONFIG);
    }

    let dests = match parse_destinations(&urls_raw) {
        Ok(d) => d,
        Err(DestParseError::Empty) => {
            eprintln!("kp-notify-webhook: nenhum destino válido após parsing");
            return Err(EXIT_BAD_CONFIG);
        }
    };

    let msg = apply_stage(&msg, stage.as_deref());
    let payload = payload_json(&msg);
    let timeout = Duration::from_secs(timeout_secs);

    let result = fan_out(&dests, &payload, timeout, poster, |line, err| {
        if err {
            let _ = writeln!(io::stderr(), "{line}");
        } else {
            println!("{line}");
        }
    });

    if result.attempts == 0 {
        eprintln!("kp-notify-webhook: nenhum destino válido após parsing");
        return Err(EXIT_BAD_CONFIG);
    }
    if result.fail {
        eprintln!(
            "kp-notify-webhook: FALHA em >=1 destino ({} tentativa(s))",
            result.attempts
        );
        return Err(EXIT_PARTIAL_FAIL);
    }
    println!(
        "kp-notify-webhook: entregue ({} destino(s))",
        result.attempts
    );
    Ok(())
}

#[cfg(test)]
mod cli_tests {
    use super::*;
    use std::time::Duration;

    struct NoopPoster;
    impl Poster for NoopPoster {
        fn post_json(&self, _url: &str, _body: &str, _timeout: Duration) -> Result<u16, String> {
            Ok(204)
        }
    }

    #[test]
    fn empty_message_is_exit_2() {
        let err = run(vec![], &NoopPoster).unwrap_err();
        assert_eq!(err, EXIT_EMPTY_MESSAGE);
    }
}
