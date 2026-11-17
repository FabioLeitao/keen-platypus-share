//! Helpers for `kp-otel` (faithful port of `bin/kp-otel`).

use std::env;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};
use uuid::Uuid;

pub const EXIT_USAGE: i32 = 2;
pub const EXIT_BAD_CONFIG: i32 = 3;

pub const USAGE: &str =
    "uso: [OTEL_EXPORTER_OTLP_ENDPOINT=http://...] kp-otel [--stage N] -- <comando> [args...]";

pub const ENV_OTLP_CERTIFICATE: &str = "OTEL_EXPORTER_OTLP_CERTIFICATE";

#[derive(Debug, Clone)]
pub struct RunEnv {
    pub endpoint: String,
    pub environment: String,
    pub service: String,
    pub use_openlit: bool,
    pub timeout_secs: u64,
    pub scan_id: Option<String>,
    pub otlp_headers: Option<String>,
    pub otlp_certificate: Option<String>,
}

impl RunEnv {
    pub fn from_os() -> Self {
        let endpoint = env::var("OTEL_EXPORTER_OTLP_ENDPOINT")
            .ok()
            .filter(|s| !s.is_empty())
            .or_else(|| env::var("KP_OTEL_ENDPOINT").ok().filter(|s| !s.is_empty()))
            .unwrap_or_default();
        Self {
            endpoint,
            environment: env::var("KP_OTEL_ENVIRONMENT").unwrap_or_else(|_| "kp-local".into()),
            service: env::var("KP_OTEL_SERVICE").unwrap_or_else(|_| "keen-platypus".into()),
            use_openlit: env::var("KP_OTEL_OPENLIT")
                .map(|s| s == "1")
                .unwrap_or(false),
            timeout_secs: env::var("KP_OTEL_TIMEOUT")
                .ok()
                .and_then(|s| s.parse().ok())
                .unwrap_or(10),
            scan_id: env::var("KP_SCAN_ID").ok().filter(|s| !s.is_empty()),
            otlp_headers: env::var("OTEL_EXPORTER_OTLP_HEADERS")
                .ok()
                .filter(|s| !s.is_empty()),
            otlp_certificate: env::var(ENV_OTLP_CERTIFICATE)
                .ok()
                .filter(|s| !s.is_empty()),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedArgs {
    pub stage: Option<String>,
    pub command: Vec<String>,
    pub help: bool,
}

pub fn parse_args(argv: &[String]) -> Result<ParsedArgs, i32> {
    let mut stage: Option<String> = None;
    let mut i = 0;
    while i < argv.len() {
        match argv[i].as_str() {
            "-h" | "--help" => {
                return Ok(ParsedArgs {
                    stage: None,
                    command: Vec::new(),
                    help: true,
                });
            }
            "--stage" => {
                let v = argv.get(i + 1).cloned().unwrap_or_default();
                stage = Some(v);
                i += 2;
            }
            "--" => {
                i += 1;
                let command = argv[i..].to_vec();
                if command.is_empty() {
                    eprintln!("kp-otel: comando obrigatório após --");
                    return Err(EXIT_USAGE);
                }
                return Ok(ParsedArgs {
                    stage,
                    command,
                    help: false,
                });
            }
            other => {
                eprintln!("kp-otel: opção desconhecida: {other} (use -- para separar o comando)");
                return Err(EXIT_USAGE);
            }
        }
    }
    eprintln!("kp-otel: comando obrigatório após --");
    Err(EXIT_USAGE)
}

pub fn is_http_endpoint(url: &str) -> bool {
    url.starts_with("http://") || url.starts_with("https://")
}

pub fn traces_url(endpoint: &str) -> String {
    format!("{}/v1/traces", endpoint.trim_end_matches('/'))
}

pub fn collector_base(traces: &str) -> String {
    traces
        .strip_suffix("/v1/traces")
        .unwrap_or(traces)
        .to_string()
}

/// `tr -cd '[:alnum:]-_'`
pub fn sanitize_scan_id(raw: &str) -> String {
    raw.chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_')
        .collect()
}

pub fn scan_id_from_env(raw: Option<&str>) -> Result<String, i32> {
    if let Some(v) = raw.filter(|s| !s.is_empty()) {
        let id = sanitize_scan_id(v);
        if id.is_empty() {
            eprintln!("kp-otel: KP_SCAN_ID sem caracteres válidos");
            return Err(EXIT_BAD_CONFIG);
        }
        return Ok(id);
    }
    Ok(Uuid::new_v4().to_string())
}

pub fn strip_quotes(s: &str) -> String {
    s.replace('"', "")
}

pub fn cmd_basename(first: &str) -> String {
    strip_quotes(
        Path::new(first)
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or(first),
    )
}

/// Parse `k=v,k=v`. Warns with the key name never the value. Invalid pairs skipped.
pub fn parse_otlp_headers(raw: &str, mut warn: impl FnMut(&str)) -> Vec<(String, String)> {
    let mut out = Vec::new();
    for part in raw.split(',') {
        let pair = part.trim();
        if pair.is_empty() {
            continue;
        }
        if let Some((k, v)) = pair.split_once('=') {
            let key = k.trim();
            if key.is_empty() {
                warn("kp-otel: aviso — header OTLP ignorado (formato esperado k=v)");
                continue;
            }
            out.push((key.to_string(), v.to_string()));
        } else {
            warn("kp-otel: aviso — header OTLP ignorado (formato esperado k=v)");
        }
    }
    out
}

fn random_hex(n: usize) -> String {
    let mut buf = vec![0u8; n];
    getrandom::getrandom(&mut buf).expect("getrandom");
    buf.iter().map(|b| format!("{b:02x}")).collect()
}

pub fn unix_now_nanos() -> String {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos().to_string())
        .unwrap_or_else(|_| "0".into())
}

pub struct SpanFields<'a> {
    pub scan_id: &'a str,
    pub cmd_name: &'a str,
    pub cmd_exit: i32,
    pub stage: Option<&'a str>,
    pub service: &'a str,
    pub environment: &'a str,
    pub start_ns: &'a str,
    pub end_ns: &'a str,
    pub trace_id: &'a str,
    pub span_id: &'a str,
    pub harness_path: Option<&'a str>,
    pub harness_version: Option<&'a str>,
    pub harness_sha256: Option<&'a str>,
}

fn push_string_attr(attrs: &mut Vec<Value>, key: &str, value: Option<&str>) {
    let Some(raw) = value.map(str::trim).filter(|s| !s.is_empty()) else {
        return;
    };
    let clean: String = raw.chars().filter(|c| *c != '\n' && *c != '\r').collect();
    attrs.push(json!({"key": key, "value": {"stringValue": clean}}));
}

pub fn build_payload(f: &SpanFields<'_>) -> String {
    let status = if f.cmd_exit == 0 {
        json!({"code": 1})
    } else {
        json!({"code": 2, "message": format!("exit {}", f.cmd_exit)})
    };
    let mut attrs = vec![
        json!({"key":"scan.id","value":{"stringValue": f.scan_id}}),
        json!({"key":"kp.command","value":{"stringValue": f.cmd_name}}),
        json!({"key":"kp.exit_code","value":{"intValue": f.cmd_exit.to_string()}}),
    ];
    if let Some(st) = f.stage.filter(|s| !s.is_empty()) {
        attrs.push(json!({"key":"kp.stage","value":{"stringValue": strip_quotes(st)}}));
    }
    push_string_attr(&mut attrs, "kp.harness.path", f.harness_path);
    push_string_attr(&mut attrs, "kp.harness.version", f.harness_version);
    push_string_attr(&mut attrs, "kp.harness.sha256", f.harness_sha256);
    json!({
        "resourceSpans": [{
            "resource": {
                "attributes": [
                    {"key":"service.name","value":{"stringValue": strip_quotes(f.service)}},
                    {"key":"deployment.environment","value":{"stringValue": strip_quotes(f.environment)}}
                ]
            },
            "scopeSpans": [{
                "scope": {"name": "kp-otel"},
                "spans": [{
                    "traceId": f.trace_id,
                    "spanId": f.span_id,
                    "name": format!("kp-run {}", f.cmd_name),
                    "kind": 1,
                    "startTimeUnixNano": f.start_ns,
                    "endTimeUnixNano": f.end_ns,
                    "attributes": attrs,
                    "status": status
                }]
            }]
        }]
    })
    .to_string()
}

pub trait Poster {
    fn post_json(
        &self,
        url: &str,
        body: &str,
        headers: &[(String, String)],
        timeout: Duration,
    ) -> Result<u16, String>;
}

/// Human-readable export status — always emitted on stderr (never stdout: JSON tools wrap via dispatch).
fn export_status_line(scan_id: &str, http: u16) -> String {
    format!("kp-otel: span exportado (scan.id={scan_id}, HTTP {http})")
}

fn export_http_fail_line(http: u16) -> String {
    format!("kp-otel: aviso — export OTLP FALHOU (HTTP {http}), run preservado")
}

fn export_transport_fail_line(reason: &str) -> String {
    format!("kp-otel: aviso — export OTLP FALHOU (erro de conexão/TLS: {reason}), run preservado")
}

fn log_export_line(line: &str) {
    eprintln!("{line}");
}

pub fn export_span(
    traces: &str,
    payload: &str,
    headers: &[(String, String)],
    timeout: Duration,
    poster: &impl Poster,
    scan_id: &str,
) {
    match poster.post_json(traces, payload, headers, timeout) {
        Ok(http) if (200..300).contains(&http) => {
            log_export_line(&export_status_line(scan_id, http));
        }
        Ok(http) => {
            log_export_line(&export_http_fail_line(http));
        }
        Err(reason) => {
            log_export_line(&export_transport_fail_line(&reason));
        }
    }
}

/// Build a blocking OTLP HTTP client (rustls + optional private CA PEM).
pub fn build_otlp_http_client(
    timeout: Duration,
    cert_path: Option<&str>,
) -> Result<reqwest::blocking::Client, String> {
    let mut builder = reqwest::blocking::Client::builder()
        .timeout(timeout)
        .use_rustls_tls();
    if let Some(path) = cert_path.filter(|s| !s.is_empty()) {
        let pem = read_ca_pem_file(path)?;
        let cert =
            reqwest::Certificate::from_pem(&pem).map_err(|e| format!("PEM inválido: {e}"))?;
        builder = builder.add_root_certificate(cert);
    }
    builder.build().map_err(|e| e.to_string())
}

fn read_ca_pem_file(path: &str) -> Result<Vec<u8>, String> {
    let meta = std::fs::metadata(path).map_err(|e| format!("arquivo ausente ou ilegível: {e}"))?;
    if !meta.is_file() {
        return Err("não é um arquivo regular".into());
    }
    std::fs::read(path).map_err(|e| format!("arquivo ausente ou ilegível: {e}"))
}

/// Warn when OTEL_EXPORTER_OTLP_CERTIFICATE is set but cannot be loaded (export still attempted).
pub fn warn_otlp_certificate_invalid(path: &str, reason: &str) {
    eprintln!("kp-otel: aviso — {ENV_OTLP_CERTIFICATE}={path} ignorado: {reason}");
}

fn find_openlit(path_override: Option<&str>) -> Option<PathBuf> {
    if let Some(p) = path_override {
        let cand = PathBuf::from(p);
        if cand.is_file() {
            return Some(cand);
        }
        return None;
    }
    env::var_os("PATH").and_then(|paths| {
        env::split_paths(&paths).find_map(|dir| {
            let p = dir.join("openlit-instrument");
            #[cfg(windows)]
            let p_exe = dir.join("openlit-instrument.exe");
            if p.is_file() {
                Some(p)
            } else {
                #[cfg(windows)]
                if p_exe.is_file() {
                    return Some(p_exe);
                }
                None
            }
        })
    })
}

fn command_exit(status: std::process::ExitStatus) -> i32 {
    if let Some(code) = status.code() {
        return code;
    }
    #[cfg(unix)]
    {
        use std::os::unix::process::ExitStatusExt;
        if let Some(sig) = status.signal() {
            return 128 + sig;
        }
    }
    1
}

pub struct HarnessEvidence {
    pub path: String,
    pub version: String,
    pub sha256: String,
}

/// Child processes write `KP_HARNESS_EVIDENCE_FILE` (path/version/sha256 lines).
pub fn read_harness_evidence(text: &str) -> Option<HarnessEvidence> {
    let mut path = String::new();
    let mut version = String::new();
    let mut sha256 = String::new();
    for line in text.lines() {
        if let Some(v) = line.strip_prefix("path=") {
            path = v.to_string();
        } else if let Some(v) = line.strip_prefix("version=") {
            version = v.to_string();
        } else if let Some(v) = line.strip_prefix("sha256=") {
            sha256 = v.to_string();
        }
    }
    if path.is_empty() {
        return None;
    }
    Some(HarnessEvidence {
        path,
        version,
        sha256,
    })
}

fn spawn_wrapped(
    argv: &[String],
    openlit: Option<&Path>,
    scan_id: &str,
    environment: &str,
    service: &str,
    collector: &str,
    evidence_file: &Path,
) -> i32 {
    let mut cmd = if let Some(bin) = openlit {
        let mut c = Command::new(bin);
        c.arg("--otlp_endpoint")
            .arg(collector)
            .arg("--environment")
            .arg(environment)
            .arg("--service_name")
            .arg(service)
            .args(argv)
            .env(
                "OPENLIT_CUSTOM_SPAN_ATTRIBUTES",
                format!(r#"{{"scan.id": "{scan_id}"}}"#),
            );
        c
    } else {
        let mut c = Command::new(&argv[0]);
        c.args(&argv[1..]);
        c
    };
    cmd.env("KP_SCAN_ID", scan_id);
    cmd.env("KP_HARNESS_EVIDENCE_FILE", evidence_file);
    match cmd.status() {
        Ok(st) => command_exit(st),
        Err(e) => {
            eprintln!("{}", spawn_failure_line(&e));
            127
        }
    }
}

fn spawn_failure_line(err: &std::io::Error) -> String {
    match err.raw_os_error() {
        Some(errno) => format!(
            "kp-otel: spawn falhou (kind={:?}, errno={errno}): {err}",
            err.kind()
        ),
        None => format!("kp-otel: spawn falhou (kind={:?}): {err}", err.kind()),
    }
}

/// Run wrapped command + OTLP export. Return value is always the wrapped exit
/// (or config/usage before the command starts).
pub fn run(argv: &[String], env: &RunEnv, poster: &impl Poster, openlit_bin: Option<&str>) -> i32 {
    let parsed = match parse_args(argv) {
        Ok(p) => p,
        Err(c) => return c,
    };
    if parsed.help {
        println!("{USAGE}");
        return 0;
    }
    if env.endpoint.is_empty() {
        eprintln!(
            "kp-otel: OTEL_EXPORTER_OTLP_ENDPOINT/KP_OTEL_ENDPOINT não configurado — sem endpoint, sem telemetria (ver SETUP.md §8)"
        );
        return EXIT_BAD_CONFIG;
    }
    if !is_http_endpoint(&env.endpoint) {
        eprintln!("kp-otel: endpoint OTLP deve ser http(s): {}", env.endpoint);
        return EXIT_BAD_CONFIG;
    }
    let traces = traces_url(&env.endpoint);
    let collector = collector_base(&traces);

    let mut header_warns = Vec::new();
    let headers = env
        .otlp_headers
        .as_deref()
        .map(|raw| parse_otlp_headers(raw, |w| header_warns.push(w.to_string())))
        .unwrap_or_default();
    for w in &header_warns {
        eprintln!("{w}");
    }

    let scan_id = match scan_id_from_env(env.scan_id.as_deref()) {
        Ok(s) => s,
        Err(c) => return c,
    };

    let openlit_path = if env.use_openlit {
        match find_openlit(openlit_bin) {
            Some(p) => Some(p),
            None => {
                eprintln!(
                    "kp-otel: KP_OTEL_OPENLIT=1 mas openlit-instrument não encontrado no PATH"
                );
                return EXIT_BAD_CONFIG;
            }
        }
    } else {
        None
    };

    let cmd_name = cmd_basename(&parsed.command[0]);
    let evidence_path = env::temp_dir().join(format!("kp-harness-{scan_id}.txt"));
    let _ = std::fs::remove_file(&evidence_path);
    let start_ns = unix_now_nanos();
    let cmd_exit = spawn_wrapped(
        &parsed.command,
        openlit_path.as_deref(),
        &scan_id,
        &env.environment,
        &env.service,
        &collector,
        &evidence_path,
    );
    let end_ns = unix_now_nanos();
    let evidence = std::fs::read_to_string(&evidence_path)
        .ok()
        .and_then(|text| read_harness_evidence(&text));
    let _ = std::fs::remove_file(&evidence_path);

    let payload = build_payload(&SpanFields {
        scan_id: &scan_id,
        cmd_name: &cmd_name,
        cmd_exit,
        stage: parsed.stage.as_deref(),
        service: &env.service,
        environment: &env.environment,
        start_ns: &start_ns,
        end_ns: &end_ns,
        trace_id: &random_hex(16),
        span_id: &random_hex(8),
        harness_path: evidence.as_ref().map(|e| e.path.as_str()),
        harness_version: evidence.as_ref().map(|e| e.version.as_str()),
        harness_sha256: evidence.as_ref().map(|e| e.sha256.as_str()),
    });
    export_span(
        &traces,
        &payload,
        &headers,
        Duration::from_secs(env.timeout_secs),
        poster,
        &scan_id,
    );
    cmd_exit
}

pub fn payload_value(payload: &str) -> Value {
    serde_json::from_str(payload).unwrap_or(Value::Null)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;
    use std::io::{Read, Write};
    use std::net::TcpListener;
    use std::sync::mpsc;
    use std::sync::{Mutex, MutexGuard};
    use std::thread;
    use std::time::Duration;

    /// Tests that write an executed stub, or that fork via `Command`, share this
    /// lock. A sibling `fork` while the stub's write fd is still open makes
    /// `execve` return ETXTBSY (rust-lang/rust#114554, keen-platypus#383).
    static PROCESS_SPAWN: Mutex<()> = Mutex::new(());

    fn hold_spawn() -> MutexGuard<'static, ()> {
        PROCESS_SPAWN.lock().unwrap_or_else(|e| e.into_inner())
    }

    struct CapturePoster {
        code: u16,
        bodies: RefCell<Vec<String>>,
        urls: RefCell<Vec<String>>,
        hdrs: RefCell<Vec<Vec<(String, String)>>>,
    }

    impl CapturePoster {
        fn new(code: u16) -> Self {
            Self {
                code,
                bodies: RefCell::new(Vec::new()),
                urls: RefCell::new(Vec::new()),
                hdrs: RefCell::new(Vec::new()),
            }
        }
    }

    impl Poster for CapturePoster {
        fn post_json(
            &self,
            url: &str,
            body: &str,
            headers: &[(String, String)],
            _timeout: Duration,
        ) -> Result<u16, String> {
            self.urls.borrow_mut().push(url.to_string());
            self.bodies.borrow_mut().push(body.to_string());
            self.hdrs.borrow_mut().push(headers.to_vec());
            Ok(self.code)
        }
    }

    struct FailPoster;
    impl Poster for FailPoster {
        fn post_json(
            &self,
            _url: &str,
            _body: &str,
            _headers: &[(String, String)],
            _timeout: Duration,
        ) -> Result<u16, String> {
            Err("connection refused".into())
        }
    }

    fn env_ok() -> RunEnv {
        RunEnv {
            endpoint: "http://127.0.0.1:4318".into(),
            environment: "kp-local".into(),
            service: "keen-platypus".into(),
            use_openlit: false,
            timeout_secs: 2,
            scan_id: Some("scan-test_1".into()),
            otlp_headers: None,
            otlp_certificate: None,
        }
    }

    fn sh_exit(code: i32) -> Vec<String> {
        if cfg!(windows) {
            vec!["cmd".into(), "/C".into(), format!("exit {code}")]
        } else {
            vec!["sh".into(), "-c".into(), format!("exit {code}")]
        }
    }

    #[test]
    fn missing_endpoint_is_exit_3() {
        let mut e = env_ok();
        e.endpoint.clear();
        let code = run(
            &["--".into(), "true".into()],
            &e,
            &CapturePoster::new(200),
            None,
        );
        assert_eq!(code, EXIT_BAD_CONFIG);
    }

    #[test]
    fn invalid_scheme_is_exit_3() {
        let mut e = env_ok();
        e.endpoint = "ftp://collector.example".into();
        let code = run(
            &["--".into(), "true".into()],
            &e,
            &CapturePoster::new(200),
            None,
        );
        assert_eq!(code, EXIT_BAD_CONFIG);
    }

    #[test]
    fn missing_command_is_exit_2() {
        let code = run(&[], &env_ok(), &CapturePoster::new(200), None);
        assert_eq!(code, EXIT_USAGE);
    }

    #[test]
    fn otlp_certificate_valid_pem_builds_client() {
        let pem_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/test-ca.pem");
        let client =
            build_otlp_http_client(Duration::from_secs(2), Some(pem_path.to_str().unwrap()));
        assert!(client.is_ok(), "{}", client.err().unwrap_or_default());
    }

    #[test]
    fn otlp_certificate_missing_file_errors() {
        let err =
            build_otlp_http_client(Duration::from_secs(1), Some("/no/such/ca.pem")).unwrap_err();
        assert!(err.contains("ausente") || err.contains("ilegível"));
    }

    #[test]
    fn otlp_certificate_garbage_pem_errors() {
        let dir = tempfile_dir();
        let bad = dir.join("bad.pem");
        std::fs::write(
            &bad,
            b"-----BEGIN CERTIFICATE-----\nnot-valid-base64\n-----END CERTIFICATE-----\n",
        )
        .unwrap();
        let err = build_otlp_http_client(Duration::from_secs(1), Some(bad.to_str().unwrap()))
            .expect_err("garbage PEM must not build a client");
        assert!(
            err.contains("PEM")
                || err.contains("inválido")
                || err.contains("certificate")
                || err.contains("Certificate")
                || err.contains("builder"),
            "unexpected error: {err}"
        );
    }

    #[test]
    fn export_failure_message_has_no_curl() {
        let line = export_transport_fail_line("timeout");
        assert!(!line.contains("curl_ok"));
        assert!(line.contains("conexão/TLS"));
    }

    #[test]
    fn export_status_lines_are_kp_otel_prefixed() {
        assert!(export_status_line("sid", 200).starts_with("kp-otel:"));
        assert!(export_http_fail_line(500).starts_with("kp-otel:"));
    }

    #[test]
    fn wrapped_exit_preserved_when_export_fails() {
        let _spawn = hold_spawn();
        let mut argv = vec!["--stage".into(), "4".into(), "--".into()];
        argv.extend(sh_exit(7));
        let code = run(&argv, &env_ok(), &FailPoster, None);
        assert_eq!(code, 7);
    }

    #[test]
    fn span_payload_schema_and_stage() {
        let _spawn = hold_spawn();
        let poster = CapturePoster::new(204);
        let mut argv = vec!["--stage".into(), "4".into(), "--".into()];
        argv.extend(sh_exit(0));
        let mut e = env_ok();
        e.scan_id = Some("abc/DEF-1".into());
        let code = run(&argv, &e, &poster, None);
        assert_eq!(code, 0);
        let body = &poster.bodies.borrow()[0];
        let v = payload_value(body);
        let span = &v["resourceSpans"][0]["scopeSpans"][0]["spans"][0];
        assert_eq!(span["kind"], 1);
        assert_eq!(span["status"]["code"], 1);
        assert_eq!(span["name"], "kp-run sh");
        let attrs = span["attributes"].as_array().unwrap();
        let keys: Vec<&str> = attrs.iter().map(|a| a["key"].as_str().unwrap()).collect();
        assert!(keys.contains(&"scan.id"));
        assert!(keys.contains(&"kp.command"));
        assert!(keys.contains(&"kp.exit_code"));
        assert!(keys.contains(&"kp.stage"));
        assert_eq!(
            v["resourceSpans"][0]["resource"]["attributes"][0]["value"]["stringValue"],
            "keen-platypus"
        );
        assert_eq!(poster.urls.borrow()[0], "http://127.0.0.1:4318/v1/traces");
        let scan = attrs.iter().find(|a| a["key"] == "scan.id").unwrap()["value"]["stringValue"]
            .as_str()
            .unwrap();
        assert_eq!(scan, "abcDEF-1");
        let tid = span["traceId"].as_str().unwrap();
        let sid = span["spanId"].as_str().unwrap();
        assert_eq!(tid.len(), 32);
        assert_eq!(sid.len(), 16);
        assert!(tid.chars().all(|c| c.is_ascii_hexdigit()));
    }

    #[test]
    fn error_status_on_nonzero_exit() {
        let _spawn = hold_spawn();
        let poster = CapturePoster::new(200);
        let mut argv = vec!["--".into()];
        argv.extend(sh_exit(3));
        let code = run(&argv, &env_ok(), &poster, None);
        assert_eq!(code, 3);
        let v = payload_value(&poster.bodies.borrow()[0]);
        let st = &v["resourceSpans"][0]["scopeSpans"][0]["spans"][0]["status"];
        assert_eq!(st["code"], 2);
        assert_eq!(st["message"], "exit 3");
    }

    #[test]
    fn headers_parsed_values_not_in_warn_text() {
        let mut warns = Vec::new();
        let h = parse_otlp_headers(
            " Authorization=secret-token-value ,badpair, X-Foo=bar ",
            |w| warns.push(w.to_string()),
        );
        assert_eq!(h.len(), 2);
        assert_eq!(h[0].0, "Authorization");
        assert_eq!(h[0].1, "secret-token-value");
        assert!(warns.iter().all(|w| !w.contains("secret-token-value")));
        assert!(warns.iter().any(|w| w.contains("formato esperado k=v")));
    }

    #[test]
    fn openlit_missing_is_exit_3() {
        let mut e = env_ok();
        e.use_openlit = true;
        let code = run(
            &["--".into(), "true".into()],
            &e,
            &CapturePoster::new(200),
            Some("/no/such/openlit-instrument"),
        );
        assert_eq!(code, EXIT_BAD_CONFIG);
    }

    #[test]
    fn openlit_passthrough_invokes_stub() {
        let _spawn = hold_spawn();
        let dir = tempfile_dir();
        let stub = dir.join("openlit-instrument");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::write(
                &stub,
                "#!/bin/sh\necho OPENLIT_STUB \"$@\"\necho ATTR=$OPENLIT_CUSTOM_SPAN_ATTRIBUTES\nexit 0\n",
            )
            .unwrap();
            let mut p = std::fs::metadata(&stub).unwrap().permissions();
            p.set_mode(0o755);
            std::fs::set_permissions(&stub, p).unwrap();
        }
        #[cfg(windows)]
        {
            let stub = dir.join("openlit-instrument.cmd");
            std::fs::write(&stub, "@echo OPENLIT_STUB %*\r\nexit /b 0\r\n").unwrap();
            let mut e = env_ok();
            e.use_openlit = true;
            let argv = vec![
                "--".into(),
                "cmd".into(),
                "/C".into(),
                "echo".into(),
                "ok".into(),
            ];
            let code = run(
                &argv,
                &e,
                &CapturePoster::new(200),
                Some(stub.to_str().unwrap()),
            );
            assert_eq!(code, 0);
            return;
        }
        let mut e = env_ok();
        e.use_openlit = true;
        e.scan_id = Some("sid42".into());
        let argv = vec!["--".into(), "true".into()];
        let code = run(
            &argv,
            &e,
            &CapturePoster::new(200),
            Some(stub.to_str().unwrap()),
        );
        assert_eq!(code, 0);
    }

    #[test]
    fn spawn_failure_line_names_kind_and_errno() {
        let busy = std::io::Error::from_raw_os_error(26);
        let line = spawn_failure_line(&busy);
        assert!(line.contains("errno=26"), "{line}");
        assert!(line.contains(&format!("kind={:?}", busy.kind())), "{line}");
        let plain = std::io::Error::other("x");
        let plain_line = spawn_failure_line(&plain);
        assert!(!plain_line.contains("errno="), "{plain_line}");
        assert!(plain_line.contains("kind=Other"), "{plain_line}");
        assert!(plain_line.contains('x'), "{plain_line}");
    }

    #[test]
    fn missing_binary_spawn_is_exit_127() {
        let _spawn = hold_spawn();
        let code = run(
            &["--".into(), "/no/such/kp-otel-binary".into()],
            &env_ok(),
            &CapturePoster::new(200),
            None,
        );
        assert_eq!(code, 127);
    }

    /// A kp-otel-test-* dir under the temp dir that goes away with the guard,
    /// also when the test panics (#461).
    struct TestDir(PathBuf);

    impl std::ops::Deref for TestDir {
        type Target = Path;
        fn deref(&self) -> &Path {
            &self.0
        }
    }

    impl Drop for TestDir {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn tempfile_dir() -> TestDir {
        let p = std::env::temp_dir().join(format!("kp-otel-test-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&p).unwrap();
        TestDir(p)
    }

    #[test]
    fn tempfile_dir_is_removed_on_drop() {
        let dir = tempfile_dir();
        std::fs::write(dir.join("f"), b"x").unwrap();
        let path = dir.to_path_buf();
        drop(dir);
        assert!(!path.exists(), "{} left behind (#461)", path.display());
    }

    fn read_http(stream: &mut std::net::TcpStream) -> Vec<u8> {
        let mut buf = Vec::new();
        let mut tmp = [0u8; 2048];
        loop {
            let n = stream.read(&mut tmp).unwrap_or(0);
            if n == 0 {
                break;
            }
            buf.extend_from_slice(&tmp[..n]);
            if let Some(idx) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                let headers = &buf[..idx];
                let cl = headers
                    .split(|&b| b == b'\n')
                    .find_map(|line| {
                        let l = std::str::from_utf8(line).ok()?.trim();
                        let (k, v) = l.split_once(':')?;
                        if k.eq_ignore_ascii_case("content-length") {
                            v.trim().parse::<usize>().ok()
                        } else {
                            None
                        }
                    })
                    .unwrap_or(0);
                let body_start = idx + 4;
                if buf.len() >= body_start + cl {
                    break;
                }
            }
        }
        buf
    }

    #[test]
    fn harness_evidence_lines_become_span_attributes() {
        let text = "path=/usr/bin/zero\nversion=zero 0.9.0\nsha256=abc\n";
        let ev = read_harness_evidence(text).unwrap();
        assert_eq!(ev.path, "/usr/bin/zero");
        let payload = build_payload(&SpanFields {
            scan_id: "s",
            cmd_name: "kp-review",
            cmd_exit: 0,
            stage: None,
            service: "kp",
            environment: "kp-local",
            start_ns: "1",
            end_ns: "2",
            trace_id: "aa",
            span_id: "bb",
            harness_path: Some(&ev.path),
            harness_version: Some(&ev.version),
            harness_sha256: Some(&ev.sha256),
        });
        let v = payload_value(&payload);
        let attrs = v["resourceSpans"][0]["scopeSpans"][0]["spans"][0]["attributes"]
            .as_array()
            .unwrap();
        let keys: Vec<&str> = attrs.iter().map(|a| a["key"].as_str().unwrap()).collect();
        assert!(keys.contains(&"kp.harness.path"));
        assert!(keys.contains(&"kp.harness.sha256"));
        assert!(read_harness_evidence("version=only\n").is_none());
    }

    #[test]
    fn live_mock_http_export() {
        let _spawn = hold_spawn();
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let (tx, rx) = mpsc::channel::<Vec<u8>>();
        thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let req = read_http(&mut stream);
            let _ = stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n");
            let _ = tx.send(req);
        });
        struct Real;
        impl Poster for Real {
            fn post_json(
                &self,
                url: &str,
                body: &str,
                headers: &[(String, String)],
                timeout: Duration,
            ) -> Result<u16, String> {
                let client = reqwest::blocking::Client::builder()
                    .timeout(timeout)
                    .use_rustls_tls()
                    .build()
                    .map_err(|e| e.to_string())?;
                let mut req = client
                    .post(url)
                    .header("Content-Type", "application/json")
                    .body(body.to_string());
                for (k, v) in headers {
                    req = req.header(k.as_str(), v.as_str());
                }
                let resp = req.send().map_err(|e| e.to_string())?;
                Ok(resp.status().as_u16())
            }
        }
        let mut e = env_ok();
        e.endpoint = format!("http://{addr}");
        e.otlp_headers = Some("X-Kp-Test=nologme".into());
        let mut argv = vec!["--".into()];
        argv.extend(sh_exit(0));
        let code = run(&argv, &e, &Real, None);
        assert_eq!(code, 0);
        let raw = rx.recv_timeout(Duration::from_secs(5)).expect("request");
        let text = String::from_utf8_lossy(&raw);
        let lower = text.to_ascii_lowercase();
        assert!(text.contains("POST") || lower.contains("post"));
        assert!(text.contains("/v1/traces"));
        assert!(text.contains("resourceSpans"));
        assert!(lower.contains("x-kp-test"));
        assert!(text.contains("nologme"));
        assert!(text.contains("scan-test_1"));
    }
}
