use std::io::{self, Write};
use std::process::ExitCode;
use std::time::Duration;

use kp_otel::{build_otlp_http_client, run, warn_otlp_certificate_invalid, Poster, RunEnv, USAGE};

struct ReqwestPoster {
    cert_path: Option<String>,
}

impl ReqwestPoster {
    fn from_env(env: &RunEnv) -> Self {
        Self {
            cert_path: env.otlp_certificate.clone(),
        }
    }

    fn client(&self, timeout: Duration) -> Result<reqwest::blocking::Client, String> {
        match build_otlp_http_client(timeout, self.cert_path.as_deref()) {
            Ok(c) => Ok(c),
            Err(reason) => {
                if let Some(path) = self.cert_path.as_deref() {
                    warn_otlp_certificate_invalid(path, &reason);
                }
                build_otlp_http_client(timeout, None)
            }
        }
    }
}

impl Poster for ReqwestPoster {
    fn post_json(
        &self,
        url: &str,
        body: &str,
        headers: &[(String, String)],
        timeout: Duration,
    ) -> Result<u16, String> {
        let client = self.client(timeout)?;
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

fn main() -> ExitCode {
    let argv: Vec<String> = std::env::args().skip(1).collect();
    if kp_buildstamp::wants_stamp(&argv) {
        println!("{}", kp_buildstamp::embedded_line());
        return ExitCode::SUCCESS;
    }
    if argv.iter().any(|a| a == "-h" || a == "--help") && !argv.iter().any(|a| a == "--") {
        println!("{USAGE}");
        return ExitCode::SUCCESS;
    }
    let env = RunEnv::from_os();
    let poster = ReqwestPoster::from_env(&env);
    let code = run(&argv, &env, &poster, None);
    let _ = io::stderr().flush();
    ExitCode::from(code as u8)
}
