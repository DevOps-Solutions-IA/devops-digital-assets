//! Disposable laboratory BIP-322 signer. Prints address, then signs one stdin message.
use bitcoin::{Address, CompressedPublicKey, Network, PrivateKey};
use std::{
    env,
    io::{self, Read, Write},
    process,
};

fn network(name: &str) -> Option<Network> {
    match name {
        "mainnet" => Some(Network::Bitcoin),
        "testnet" => Some(Network::Testnet),
        "signet" => Some(Network::Signet),
        _ => None,
    }
}

fn entropy(out: &mut [u8]) -> io::Result<()> {
    std::fs::File::open("/dev/urandom")?.read_exact(out)
}

fn main() {
    let Some(net) = network(env::args().nth(1).as_deref().unwrap_or("testnet")) else {
        eprintln!("unsupported laboratory network");
        process::exit(2);
    };
    let mut bytes = [0u8; 32];
    if entropy(&mut bytes).is_err() {
        process::exit(2);
    }
    let Ok(secret) = bitcoin::secp256k1::SecretKey::from_slice(&bytes) else {
        process::exit(2);
    };
    let secp = bitcoin::secp256k1::Secp256k1::new();
    let key = PrivateKey::new(secret, net);
    let Ok(compressed) = CompressedPublicKey::from_private_key(&secp, &key) else {
        process::exit(2);
    };
    let address = Address::p2wpkh(&compressed, net);
    println!("{address}");
    let _ = io::stdout().flush();
    let mut message = Vec::new();
    if io::stdin().read_to_end(&mut message).is_err() || message.is_empty() {
        process::exit(2);
    }
    let Ok(proof) = bip322::sign_simple(&address, &message, &[key], None) else {
        process::exit(2);
    };
    println!("{proof}");
}
