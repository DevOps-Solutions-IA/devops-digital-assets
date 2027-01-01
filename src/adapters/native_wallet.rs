//! Native address control verification, offline and without custody.
//! An authentic signature is not proof of on-chain state, funds, or approval to settle.
use crate::domain::key_control::{valid_ed25519_key, verify_ed25519};
use bitcoin::{Address, Network as BitcoinNetwork, address::NetworkUnchecked};
use secp256k1::{
    Message, Secp256k1,
    ecdsa::{RecoverableSignature, RecoveryId},
};
use serde::{Deserialize, Serialize};
use sha3::{Digest, Keccak256};
use std::str::FromStr;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NativeError {
    UnsupportedNetwork,
    InvalidAddress,
    InvalidChallenge,
    InvalidSignature,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Scheme {
    Evm,
    Tron,
    Solana,
    Bitcoin,
}
#[derive(Debug, Clone, Copy)]
pub struct Network {
    pub id: &'static str,
    pub scheme: &'static str,
    pub testnet: bool,
}
pub const NETWORKS: &[Network] = &[
    Network {
        id: "eip155:1",
        scheme: "EIP191_EOA",
        testnet: false,
    },
    Network {
        id: "eip155:137",
        scheme: "EIP191_EOA",
        testnet: false,
    },
    Network {
        id: "eip155:56",
        scheme: "EIP191_EOA",
        testnet: false,
    },
    Network {
        id: "eip155:42161",
        scheme: "EIP191_EOA",
        testnet: false,
    },
    Network {
        id: "eip155:10",
        scheme: "EIP191_EOA",
        testnet: false,
    },
    Network {
        id: "eip155:8453",
        scheme: "EIP191_EOA",
        testnet: false,
    },
    Network {
        id: "eip155:43114",
        scheme: "EIP191_EOA",
        testnet: false,
    },
    Network {
        id: "eip155:11155111",
        scheme: "EIP191_EOA",
        testnet: true,
    },
    Network {
        id: "tron:0x2b6653dc",
        scheme: "TIP191_V2",
        testnet: false,
    },
    Network {
        id: "tron:0x94a9059e",
        scheme: "TIP191_V2",
        testnet: true,
    },
    Network {
        id: "tron:0xcd8690dc",
        scheme: "TIP191_V2",
        testnet: true,
    },
    Network {
        id: "solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp",
        scheme: "ED25519_RAW_MESSAGE",
        testnet: false,
    },
    Network {
        id: "solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1",
        scheme: "ED25519_RAW_MESSAGE",
        testnet: true,
    },
    Network {
        id: "solana:4uhcVJyU9pJkvQyS88uRDiswHXSCkY3z",
        scheme: "ED25519_RAW_MESSAGE",
        testnet: true,
    },
    Network {
        id: "bip122:000000000019d6689c085ae165831e93",
        scheme: "BIP322",
        testnet: false,
    },
    Network {
        id: "bip122:000000000933ea01ad0ee984209779ba",
        scheme: "BIP322",
        testnet: true,
    },
    Network {
        id: "bip122:00000008819873e925422c1ff0f99f7c",
        scheme: "BIP322",
        testnet: true,
    },
];
fn scheme(chain: &str) -> Result<Scheme, NativeError> {
    match NETWORKS.iter().find(|n| n.id == chain).map(|n| n.scheme) {
        Some("EIP191_EOA") => Ok(Scheme::Evm),
        Some("TIP191_V2") => Ok(Scheme::Tron),
        Some("ED25519_RAW_MESSAGE") => Ok(Scheme::Solana),
        Some("BIP322") => Ok(Scheme::Bitcoin),
        _ => Err(NativeError::UnsupportedNetwork),
    }
}
fn bitcoin_network(chain: &str) -> Result<BitcoinNetwork, NativeError> {
    match chain {
        "bip122:000000000019d6689c085ae165831e93" => Ok(BitcoinNetwork::Bitcoin),
        "bip122:000000000933ea01ad0ee984209779ba" => Ok(BitcoinNetwork::Testnet),
        "bip122:00000008819873e925422c1ff0f99f7c" => Ok(BitcoinNetwork::Signet),
        _ => Err(NativeError::UnsupportedNetwork),
    }
}
fn bitcoin_address(chain: &str, address: &str) -> Result<Address, NativeError> {
    if address.starts_with("0x")
        || address.starts_with("0X")
        || address.starts_with('T')
        || !(26..=64).contains(&address.len())
    {
        return Err(NativeError::InvalidAddress);
    }
    let parsed =
        Address::<NetworkUnchecked>::from_str(address).map_err(|_| NativeError::InvalidAddress)?;
    let network = bitcoin_network(chain)?;
    if !parsed.is_valid_for_network(network) {
        return Err(NativeError::InvalidAddress);
    }
    let checked = parsed
        .require_network(network)
        .map_err(|_| NativeError::InvalidAddress)?;
    if checked.to_string() != address {
        return Err(NativeError::InvalidAddress);
    }
    Ok(checked)
}
fn verify_bip322(
    chain: &str,
    address: &str,
    message: &[u8],
    signature: &[u8],
) -> Result<(), NativeError> {
    let checked = bitcoin_address(chain, address)?;
    let text = std::str::from_utf8(signature).map_err(|_| NativeError::InvalidSignature)?;
    if !(8..=4096).contains(&text.len())
        || !text
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'/' | b'='))
    {
        return Err(NativeError::InvalidSignature);
    }
    let report = bip322::Verifier::new()
        .allow_simple(true)
        .allow_full(true)
        .allow_proof_of_funds(false)
        .allow_legacy(false)
        .allow_compat(false)
        .allow_interpreter(false)
        .require_unconstrained(true)
        .verify(&checked, message, text);
    if report.is_valid_unconstrained() {
        Ok(())
    } else {
        Err(NativeError::InvalidSignature)
    }
}
pub fn network_scheme(chain: &str) -> Result<&'static str, NativeError> {
    NETWORKS
        .iter()
        .find(|n| n.id == chain)
        .map(|n| n.scheme)
        .ok_or(NativeError::UnsupportedNetwork)
}
fn hex_decode(s: &str) -> Option<Vec<u8>> {
    if !s.len().is_multiple_of(2) || !s.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    s.as_bytes()
        .chunks_exact(2)
        .map(|p| {
            let h = (p[0] as char).to_digit(16)?;
            let l = (p[1] as char).to_digit(16)?;
            Some(((h << 4) | l) as u8)
        })
        .collect()
}
fn hex_encode(s: &[u8]) -> String {
    const H: &[u8; 16] = b"0123456789abcdef";
    let mut x = String::with_capacity(s.len() * 2);
    for b in s {
        x.push(H[usize::from(b >> 4)] as char);
        x.push(H[usize::from(b & 15)] as char);
    }
    x
}
fn evm_address(address: &str) -> Result<String, NativeError> {
    let s = address
        .strip_prefix("0x")
        .ok_or(NativeError::InvalidAddress)?;
    if s.len() != 40 {
        return Err(NativeError::InvalidAddress);
    }
    let bytes = hex_decode(s).ok_or(NativeError::InvalidAddress)?;
    if bytes.iter().all(|b| *b == 0) {
        return Err(NativeError::InvalidAddress);
    }
    let lower = s.to_ascii_lowercase();
    // Lowercase is explicitly supported as canonical; mixed case requires EIP-55 checksum.
    if s != lower {
        let hash = Keccak256::digest(lower.as_bytes());
        for (i, (ch, l)) in s.bytes().zip(lower.bytes()).enumerate() {
            let nibble = if i % 2 == 0 {
                hash[i / 2] >> 4
            } else {
                hash[i / 2] & 15
            };
            let expect = if l.is_ascii_alphabetic() && nibble >= 8 {
                l.to_ascii_uppercase()
            } else {
                l
            };
            if ch != expect {
                return Err(NativeError::InvalidAddress);
            }
        }
    }
    Ok(format!("0x{lower}"))
}
pub fn canonical_address(chain: &str, address: &str) -> Result<String, NativeError> {
    match scheme(chain)? {
        Scheme::Evm => evm_address(address),
        Scheme::Tron => {
            if address.len() != 34 || !address.starts_with('T') {
                return Err(NativeError::InvalidAddress);
            }
            let data = bs58::decode(address)
                .with_check(Some(0x41))
                .into_vec()
                .map_err(|_| NativeError::InvalidAddress)?;
            if data.len() != 21
                || data[1..].iter().all(|b| *b == 0)
                || bs58::encode(&data).with_check().into_string() != address
            {
                return Err(NativeError::InvalidAddress);
            }
            Ok(address.into())
        }
        Scheme::Solana => {
            if !(32..=44).contains(&address.len()) {
                return Err(NativeError::InvalidAddress);
            }
            let key = bs58::decode(address)
                .into_vec()
                .map_err(|_| NativeError::InvalidAddress)?;
            if !valid_ed25519_key(&key) || bs58::encode(&key).into_string() != address {
                return Err(NativeError::InvalidAddress);
            }
            Ok(address.into())
        }
        Scheme::Bitcoin => {
            bitcoin_address(chain, address)?;
            Ok(address.into())
        }
    }
}
#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct NativeChallenge {
    pub tenant: String,
    pub wallet_ref: String,
    pub case_ref: String,
    pub chain_id: String,
    pub address: String,
    pub nonce: String,
    pub expires_at: u64,
}
fn identifier(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 128
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"_-".contains(&b))
}
impl NativeChallenge {
    pub fn message(&self) -> Result<String, NativeError> {
        if !identifier(&self.tenant)
            || !identifier(&self.wallet_ref)
            || !identifier(&self.case_ref)
            || self.nonce.len() != 43
            || !identifier(&self.nonce)
            || self.expires_at == 0
            || canonical_address(&self.chain_id, &self.address)? != self.address
        {
            return Err(NativeError::InvalidChallenge);
        }
        Ok(format!(
            "DevOps Digital Assets - native wallet control v1\nDomain: http://127.0.0.1:55502\nPurpose: prove key control only; no transaction, transfer, token approval or financial authorization.\nEnvironment: isolated laboratory\nOrganization: {}\nWallet reference: {}\nCompliance case: {}\nNetwork: {}\nAccount: {}\nNonce: {}\nExpires at Unix seconds: {}",
            self.tenant,
            self.wallet_ref,
            self.case_ref,
            self.chain_id,
            self.address,
            self.nonce,
            self.expires_at
        ))
    }
}
fn digest_for(s: Scheme, msg: &[u8]) -> Result<[u8; 32], NativeError> {
    let prefix = match s {
        Scheme::Evm => b"\x19Ethereum Signed Message:\n".as_slice(),
        Scheme::Tron => b"\x19TRON Signed Message:\n".as_slice(),
        Scheme::Solana | Scheme::Bitcoin => return Err(NativeError::UnsupportedNetwork),
    };
    let mut hash = Keccak256::new();
    hash.update(prefix);
    hash.update(msg.len().to_string().as_bytes());
    hash.update(msg);
    Ok(hash.finalize().into())
}
/// Verify only server-reconstructed, domain-bound messages. The durable caller
/// owns challenge expiry, one-time consumption, authorization and review.
pub fn verify_control(
    challenge: &NativeChallenge,
    signature: &[u8],
    now: u64,
) -> Result<(), NativeError> {
    if challenge.expires_at <= now || challenge.expires_at - now > 180 {
        return Err(NativeError::InvalidChallenge);
    }
    let msg = challenge.message()?;
    let s = scheme(&challenge.chain_id)?;
    match s {
        Scheme::Evm | Scheme::Tron => {
            if signature.len() != 65 {
                return Err(NativeError::InvalidSignature);
            }
            let recovery = match signature[64] {
                0 | 27 => RecoveryId::Zero,
                1 | 28 => RecoveryId::One,
                _ => return Err(NativeError::InvalidSignature),
            };
            let sig = RecoverableSignature::from_compact(&signature[..64], recovery)
                .map_err(|_| NativeError::InvalidSignature)?;
            let standard = sig.to_standard();
            let mut normalized = standard;
            normalized.normalize_s();
            if normalized != standard {
                return Err(NativeError::InvalidSignature);
            }
            let message = Message::from_digest(digest_for(s, msg.as_bytes())?);
            let secp = Secp256k1::verification_only();
            let recovered = secp
                .recover_ecdsa(message, &sig)
                .map_err(|_| NativeError::InvalidSignature)?;
            secp.verify_ecdsa(message, &standard, &recovered)
                .map_err(|_| NativeError::InvalidSignature)?;
            let raw = recovered.serialize_uncompressed();
            let hash = Keccak256::digest(&raw[1..]);
            let addr = &hash[12..];
            let actual = if s == Scheme::Evm {
                format!("0x{}", hex_encode(addr))
            } else {
                let mut data = vec![0x41];
                data.extend(addr);
                bs58::encode(data).with_check().into_string()
            };
            if actual != challenge.address {
                return Err(NativeError::InvalidSignature);
            }
        }
        Scheme::Solana => {
            if signature.len() != 64 {
                return Err(NativeError::InvalidSignature);
            }
            let key = bs58::decode(&challenge.address)
                .into_vec()
                .map_err(|_| NativeError::InvalidAddress)?;
            if !verify_ed25519(&key, msg.as_bytes(), signature) {
                return Err(NativeError::InvalidSignature);
            }
        }
        Scheme::Bitcoin => {
            verify_bip322(
                &challenge.chain_id,
                &challenge.address,
                msg.as_bytes(),
                signature,
            )?;
        }
    }
    Ok(())
}
#[cfg(test)]
mod tests {
    use super::*;
    use aws_lc_rs::{
        rand::{SecureRandom, SystemRandom},
        signature::{Ed25519KeyPair, KeyPair},
    };
    use secp256k1::{PublicKey, SecretKey};
    fn challenge(chain: &str, address: String) -> NativeChallenge {
        NativeChallenge {
            tenant: "a".into(),
            wallet_ref: "wallet-1".into(),
            case_ref: "case-1".into(),
            chain_id: chain.into(),
            address,
            nonce: "a".repeat(43),
            expires_at: 1000,
        }
    }
    fn secp_fixture(chain: &str) -> (NativeChallenge, SecretKey) {
        let secp = Secp256k1::new();
        let rng = SystemRandom::new();
        let mut bytes = [0; 32];
        rng.fill(&mut bytes).unwrap();
        let key = SecretKey::from_byte_array(bytes).unwrap();
        let public = PublicKey::from_secret_key(&secp, &key).serialize_uncompressed();
        let h = Keccak256::digest(&public[1..]);
        let address = if chain.starts_with("tron:") {
            let mut payload = vec![0x41];
            payload.extend(&h[12..]);
            bs58::encode(payload).with_check().into_string()
        } else {
            format!("0x{}", hex_encode(&h[12..]))
        };
        (challenge(chain, address), key)
    }
    fn sign(ch: &NativeChallenge, key: &SecretKey) -> Vec<u8> {
        let (rid, sig) = Secp256k1::new()
            .sign_ecdsa_recoverable(
                Message::from_digest(
                    digest_for(
                        scheme(&ch.chain_id).unwrap(),
                        ch.message().unwrap().as_bytes(),
                    )
                    .unwrap(),
                ),
                key,
            )
            .serialize_compact();
        let mut s = sig.to_vec();
        s.push(i32::from(rid) as u8 + 27);
        s
    }
    #[test]
    fn all_explicit_evm_and_tron_capabilities() {
        for n in NETWORKS
            .iter()
            .filter(|n| n.scheme == "EIP191_EOA" || n.scheme == "TIP191_V2")
        {
            let (c, k) = secp_fixture(n.id);
            let sig = sign(&c, &k);
            assert!(verify_control(&c, &sig, 850).is_ok());
            let mut changed = c.clone();
            changed.case_ref = "other".into();
            assert_eq!(
                verify_control(&changed, &sig, 850),
                Err(NativeError::InvalidSignature)
            );
        }
    }
    #[test]
    fn bind_chain_and_tenant_and_nonce_and_expiry() {
        let (c, k) = secp_fixture("eip155:1");
        let sig = sign(&c, &k);
        for v in [
            NativeChallenge {
                chain_id: "eip155:137".into(),
                ..c.clone()
            },
            NativeChallenge {
                tenant: "b".into(),
                ..c.clone()
            },
            NativeChallenge {
                wallet_ref: "other".into(),
                ..c.clone()
            },
            NativeChallenge {
                nonce: "b".repeat(43),
                ..c.clone()
            },
            NativeChallenge {
                expires_at: 1001,
                ..c.clone()
            },
        ] {
            assert!(verify_control(&v, &sig, 850).is_err());
        }
        assert!(verify_control(&c, &sig, 1000).is_err());
        assert!(verify_control(&c, &sig, 819).is_err());
    }
    #[test]
    fn reject_bad_address_and_signature() {
        assert!(
            canonical_address("eip155:1", "0x0000000000000000000000000000000000000000").is_err()
        );
        assert!(
            canonical_address("bip122:000000000019d6689c085ae165831e93", "not-enabled").is_err()
        );
        assert!(
            canonical_address(
                "bip122:000000000019d6689c085ae165831e93",
                "0x52908400098527886E0F7030069857D2E4169EE7"
            )
            .is_err()
        );
        assert!(
            canonical_address(
                "bip122:ffffffffffffffffffffffffffffffff",
                "bc1q9vza2e8x573nczrlzms0wvx3gsqjx7vavgkx0l"
            )
            .is_err()
        );
        assert_eq!(
            canonical_address(
                "bip122:000000000019d6689c085ae165831e93",
                "bc1q9vza2e8x573nczrlzms0wvx3gsqjx7vavgkx0l"
            )
            .unwrap(),
            "bc1q9vza2e8x573nczrlzms0wvx3gsqjx7vavgkx0l"
        );
        assert!(
            canonical_address(
                "bip122:000000000933ea01ad0ee984209779ba",
                "bc1q9vza2e8x573nczrlzms0wvx3gsqjx7vavgkx0l"
            )
            .is_err()
        );
        assert!(
            canonical_address(
                "eip155:999999",
                "0x1111111111111111111111111111111111111111"
            )
            .is_err()
        );
        assert_eq!(
            canonical_address("eip155:1", "0x52908400098527886E0F7030069857D2E4169EE7").unwrap(),
            "0x52908400098527886e0f7030069857d2e4169ee7"
        );
        assert!(
            canonical_address("eip155:1", "0x52908400098527886e0F7030069857D2E4169EE7").is_err()
        );
        let (c, k) = secp_fixture("tron:0x2b6653dc");
        let mut a = c.address.clone();
        a.pop();
        a.push(if c.address.ends_with('A') { 'B' } else { 'A' });
        assert!(canonical_address(&c.chain_id, &a).is_err());
        let mut sig = sign(&c, &k);
        sig[64] = 37;
        assert!(verify_control(&c, &sig, 850).is_err());
    }
    #[test]
    fn solana_real_ed25519_and_wrong_cluster() {
        let k = Ed25519KeyPair::from_pkcs8(
            Ed25519KeyPair::generate_pkcs8(&SystemRandom::new())
                .unwrap()
                .as_ref(),
        )
        .unwrap();
        let address = bs58::encode(k.public_key().as_ref()).into_string();
        let c = challenge("solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp", address);
        let s = k.sign(c.message().unwrap().as_bytes());
        assert!(verify_control(&c, s.as_ref(), 850).is_ok());
        let d = NativeChallenge {
            chain_id: "solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1".into(),
            ..c
        };
        assert!(verify_control(&d, s.as_ref(), 850).is_err());
        assert!(verify_control(&d, &[0; 64], 850).is_err());
    }
    #[test]
    fn small_order_solana_key_signature_denied() {
        let mut key = [0u8; 32];
        key[0] = 1;
        let c = challenge(
            "solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp",
            bs58::encode(key).into_string(),
        );
        let mut sig = [0u8; 64];
        sig[0] = 1;
        assert!(verify_control(&c, &sig, 850).is_err());
    }
    fn bitcoin_fixture(chain: &str) -> (NativeChallenge, bitcoin::PrivateKey) {
        let network = bitcoin_network(chain).unwrap();
        let secp = bitcoin::secp256k1::Secp256k1::new();
        let rng = SystemRandom::new();
        let mut bytes = [0; 32];
        rng.fill(&mut bytes).unwrap();
        let secret = bitcoin::secp256k1::SecretKey::from_slice(&bytes).unwrap();
        let key = bitcoin::PrivateKey::new(secret, network);
        let compressed = bitcoin::CompressedPublicKey::from_private_key(&secp, &key).unwrap();
        let address = Address::p2wpkh(&compressed, network).to_string();
        (challenge(chain, address), key)
    }
    fn bitcoin_sign(challenge: &NativeChallenge, key: &bitcoin::PrivateKey) -> Vec<u8> {
        let parsed = bitcoin_address(&challenge.chain_id, &challenge.address).unwrap();
        bip322::sign_simple(
            &parsed,
            challenge.message().unwrap().as_bytes(),
            &[*key],
            None,
        )
        .unwrap()
        .to_string()
        .into_bytes()
    }
    #[test]
    fn official_bip322_p2wpkh_and_p2tr_vectors() {
        let mainnet = "bip122:000000000019d6689c085ae165831e93";
        let addr = "bc1q9vza2e8x573nczrlzms0wvx3gsqjx7vavgkx0l";
        let hello = "smpAkcwRAIgZRfIY3p7/DoVTty6YZbWS71bc5Vct9p9Fia83eRmw2QCICK/ENGfwLtptFluMGs2KsqoNSk89pO7F29zJLUx9a/sASECx/EgAxlkQpQ9hYjgGu6EBCPMVPwVIVJqO4XCsMvViHI=";
        assert!(verify_bip322(mainnet, addr, b"Hello World", hello.as_bytes()).is_ok());
        assert!(verify_bip322(mainnet, addr, b"Wrong message", hello.as_bytes()).is_err());
        assert!(
            verify_bip322(
                "bip122:000000000933ea01ad0ee984209779ba",
                addr,
                b"Hello World",
                hello.as_bytes()
            )
            .is_err()
        );
        let taproot = "bc1pss0zhytly75awhm6x2hhvd5lnzv3vssgrf9axfheq8ldyzn88ges79fler";
        let unprefixed = "AUCJYOwOjxYAvatTAGYaVlNXBVyFuc4MwNQkOuK2tl8xhfKDONd0NjfYyNSYcRqeCp8hsAnCEPHAVEkO9h6vbQ/R";
        assert!(
            verify_bip322(
                mainnet,
                taproot,
                b"No prefix fallback",
                unprefixed.as_bytes()
            )
            .is_ok()
        );
        assert!(verify_bip322(mainnet, addr, b"", b"not-valid-base64!!!").is_err());
        assert!(verify_bip322(mainnet, addr, b"", b"").is_err());
    }
    #[test]
    fn bitcoin_disposable_p2wpkh_and_negatives() {
        for chain in [
            "bip122:000000000019d6689c085ae165831e93",
            "bip122:000000000933ea01ad0ee984209779ba",
            "bip122:00000008819873e925422c1ff0f99f7c",
        ] {
            let (c, key) = bitcoin_fixture(chain);
            let sig = bitcoin_sign(&c, &key);
            assert!(verify_control(&c, &sig, 850).is_ok());
            let mut wrong_msg = c.clone();
            wrong_msg.case_ref = "other".into();
            assert_eq!(
                verify_control(&wrong_msg, &sig, 850),
                Err(NativeError::InvalidSignature)
            );
            assert!(verify_control(&c, &sig, 1000).is_err());
            assert!(verify_control(&c, &sig, 819).is_err());
            let mut replay = c.clone();
            replay.nonce = "b".repeat(43);
            assert!(verify_control(&replay, &sig, 850).is_err());
        }
        let (c, key) = bitcoin_fixture("bip122:000000000933ea01ad0ee984209779ba");
        let sig = bitcoin_sign(&c, &key);
        let mainnet = NativeChallenge {
            chain_id: "bip122:000000000019d6689c085ae165831e93".into(),
            ..c.clone()
        };
        assert!(verify_control(&mainnet, &sig, 850).is_err());
        let signet = NativeChallenge {
            chain_id: "bip122:00000008819873e925422c1ff0f99f7c".into(),
            ..c.clone()
        };
        assert!(verify_control(&signet, &sig, 850).is_err());
        assert!(canonical_address(&c.chain_id, "tb1qinvalidaddress000000000000000000").is_err());
        assert!(verify_control(&c, b"smpAAAA", 850).is_err());
        let evm = NativeChallenge {
            address: "0x52908400098527886e0f7030069857d2e4169ee7".into(),
            ..c
        };
        assert!(evm.message().is_err());
    }
}
