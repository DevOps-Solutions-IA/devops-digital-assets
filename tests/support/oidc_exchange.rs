use digital_assets_lab::adapters::login_attempt::LoginAttempt;
use serde_json::{Value, json};
use std::{
    env,
    io::Write,
    process::{Command, Stdio},
};

// Test-only synthetic client: no PKCE values or credentials in command arguments.
pub fn exchange(attempt: &LoginAttempt, elevated: bool) -> Value {
    let mut command = Command::new("python3");
    command
        .env_clear()
        .env("DDA_MFA", if elevated { "1" } else { "0" })
        .arg("scripts/local_oidc_exchange.py")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    for key in ["PATH", "DDA_PIN", "DDA_PASSWORD", "DDA_SECOND"] {
        command.env(
            key,
            env::var_os(key).expect("required local test configuration"),
        );
    }
    let mut child = command.spawn().expect("local test client");
    let payload = json!({
        "state": attempt.state(), "nonce": attempt.nonce(),
        "verifier": attempt.verifier(), "challenge": attempt.challenge().expect("challenge")
    });
    child
        .stdin
        .take()
        .expect("stdin")
        .write_all(payload.to_string().as_bytes())
        .expect("local pipe");
    let result = child.wait_with_output().expect("local test exchange");
    assert!(
        result.status.success(),
        "local OIDC exchange failed (details suppressed)"
    );
    serde_json::from_slice(&result.stdout).expect("local OIDC result")
}
