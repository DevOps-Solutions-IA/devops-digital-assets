//! Development-only interoperability harness. Not a portal endpoint or authority.
#![forbid(unsafe_code)]
use digital_assets_lab::adapters::native_wallet::{NETWORKS, NativeChallenge, verify_control};
use serde::Deserialize;
use serde_json::json;
use std::io::{self, Read};
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Probe {
    challenge: NativeChallenge,
    now: u64,
    signature: Option<String>,
}
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut input = String::new();
    io::stdin().take(8193).read_to_string(&mut input)?;
    if input.len() > 8192 {
        return Err("oversized input".into());
    }
    if input.trim() == "networks" {
        println!(
            "{}",
            serde_json::to_string(&NETWORKS.iter().map(|n| n.id).collect::<Vec<_>>())?
        );
        return Ok(());
    }
    let p: Probe = serde_json::from_str(&input)?;
    let Ok(message) = p.challenge.message() else {
        println!("{}", json!({"valid":false}));
        return Ok(());
    };
    if let Some(s) = p.signature {
        let signature =
            if (s.len() == 128 || s.len() == 130) && s.bytes().all(|b| b.is_ascii_hexdigit()) {
                (0..s.len())
                    .step_by(2)
                    .map(|i| u8::from_str_radix(&s[i..i + 2], 16))
                    .collect::<Result<Vec<_>, _>>()?
            } else {
                Vec::new()
            };
        println!(
            "{}",
            json!({"valid":verify_control(&p.challenge, &signature, p.now).is_ok()})
        );
    } else {
        println!("{}", json!({"message":message}));
    }
    Ok(())
}
