use std::path::PathBuf;
#[test]
#[ignore = "isolated U03B PostgreSQL only"]
fn portal_quote_model() {
    let path = PathBuf::from(std::env::var("DDA_LAB_SOCKET").unwrap());
    use digital_assets_lab::{
        adapters::policy_store::{ModelInput, PolicyStore},
        domain::acceptance_model::Observation,
    };
    let port = std::env::var("PGPORT")
        .unwrap_or_else(|_| "55495".into())
        .parse::<u16>()
        .unwrap();
    assert!(matches!(port, 55495 | 55496));
    let mut store = PolicyStore::connect_local(&path, port, "lab_fin_a").unwrap();
    let input = ModelInput {
        version: 1,
        cutoff: 30,
        rates: vec![160, 210],
        minimum_samples: 2,
        training: (1..=26)
            .map(|id| Observation {
                id,
                epoch: id,
                fee_bps: if id <= 8 { 160 } else { 210 },
                accepted: id <= 24,
            })
            .collect(),
        holdout: vec![
            Observation {
                id: 27,
                epoch: 31,
                fee_bps: 160,
                accepted: true,
            },
            Observation {
                id: 28,
                epoch: 32,
                fee_bps: 210,
                accepted: false,
            },
        ],
    };
    assert!(
        store
            .save_model("00000000-0000-0000-0000-000000000001", input)
            .unwrap()
    );
    println!("PASS U03B versioned B15 model persisted through canonical PolicyStore");
}
