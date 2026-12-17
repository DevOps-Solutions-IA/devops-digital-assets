//! Synthetic provider asset registry. Live network/address metadata is intentionally absent.
use super::money::Asset;
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LabAssetError {
    UnknownProvider,
    UnknownCode,
    NetworkMismatch,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LabAsset {
    pub code: &'static str,
    pub network: &'static str,
    pub asset: Asset,
}
const ASSETS: [LabAsset; 5] = [
    LabAsset {
        code: "USD",
        network: "FIAT",
        asset: Asset::Usd,
    },
    LabAsset {
        code: "COP",
        network: "FIAT",
        asset: Asset::Cop,
    },
    LabAsset {
        code: "USDC",
        network: "ETHEREUM",
        asset: Asset::UsdcEthereum,
    },
    LabAsset {
        code: "USDT",
        network: "ETHEREUM",
        asset: Asset::UsdtEthereum,
    },
    LabAsset {
        code: "USDT",
        network: "TRON",
        asset: Asset::UsdtTron,
    },
];
pub fn resolve_lab(provider: &str, code: &str, network: &str) -> Result<Asset, LabAssetError> {
    if provider != "SYNTHETIC_V1" {
        return Err(LabAssetError::UnknownProvider);
    }
    if !ASSETS.iter().any(|a| a.code == code) {
        return Err(LabAssetError::UnknownCode);
    }
    ASSETS
        .iter()
        .find(|a| a.code == code && a.network == network)
        .map(|a| a.asset)
        .ok_or(LabAssetError::NetworkMismatch)
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn distinguishes_networks() {
        assert_eq!(
            resolve_lab("SYNTHETIC_V1", "USDT", "TRON"),
            Ok(Asset::UsdtTron)
        );
        assert_eq!(
            resolve_lab("SYNTHETIC_V1", "USDT", "ETHEREUM"),
            Ok(Asset::UsdtEthereum)
        );
    }
    #[test]
    fn fails_closed() {
        assert_eq!(
            resolve_lab("COBRE", "USDT", "TRON"),
            Err(LabAssetError::UnknownProvider)
        );
        assert_eq!(
            resolve_lab("SYNTHETIC_V1", "USDC", "TRON"),
            Err(LabAssetError::NetworkMismatch)
        );
        assert_eq!(
            resolve_lab("SYNTHETIC_V1", "BTC", "BITCOIN"),
            Err(LabAssetError::UnknownCode)
        );
    }
}
