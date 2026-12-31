//! Strict Ed25519 proof verification for externally supplied keys.
use curve25519_dalek::edwards::CompressedEdwardsY;
use ed25519_dalek::{Signature, VerifyingKey};

fn key(public_key: &[u8]) -> Option<VerifyingKey> {
    let bytes: &[u8; 32] = public_key.try_into().ok()?;
    let point = CompressedEdwardsY(*bytes).decompress()?;
    // Require a canonical, non-identity, prime-subgroup public key.
    if point.compress().to_bytes() != *bytes || point.is_small_order() || !point.is_torsion_free() {
        return None;
    }
    VerifyingKey::from_bytes(bytes).ok()
}
pub fn valid_ed25519_key(public_key: &[u8]) -> bool {
    key(public_key).is_some()
}
pub fn verify_ed25519(public_key: &[u8], message: &[u8], signature: &[u8]) -> bool {
    let Some(key) = key(public_key) else {
        return false;
    };
    let Ok(signature) = Signature::from_slice(signature) else {
        return false;
    };
    key.verify_strict(message, &signature).is_ok()
}
#[cfg(test)]
mod tests {
    use super::*;
    use aws_lc_rs::{
        rand::SystemRandom,
        signature::{Ed25519KeyPair, KeyPair},
    };
    #[test]
    fn reject_small_order_and_noncanonical_keys() {
        let mut identity = [0u8; 32];
        identity[0] = 1;
        let mut forgery = [0u8; 64];
        forgery[0] = 1;
        assert!(!valid_ed25519_key(&identity));
        assert!(!verify_ed25519(&identity, b"challenge", &forgery));
        assert!(!valid_ed25519_key(&[0; 32]));
        let mut noncanonical = [0xff; 32];
        noncanonical[0] = 0xee;
        noncanonical[31] = 0x7f;
        assert!(!valid_ed25519_key(&noncanonical));
        let pair = Ed25519KeyPair::from_pkcs8(
            Ed25519KeyPair::generate_pkcs8(&SystemRandom::new())
                .unwrap()
                .as_ref(),
        )
        .unwrap();
        let signature = pair.sign(b"challenge");
        assert!(valid_ed25519_key(pair.public_key().as_ref()));
        assert!(verify_ed25519(
            pair.public_key().as_ref(),
            b"challenge",
            signature.as_ref()
        ));
        assert!(!verify_ed25519(
            pair.public_key().as_ref(),
            b"changed",
            signature.as_ref()
        ));
        assert!(!verify_ed25519(
            pair.public_key().as_ref(),
            b"challenge",
            &forgery
        ));
    }
}
