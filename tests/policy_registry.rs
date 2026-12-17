use digital_assets_lab::{
    adapters::policy_store::{Error, ModelInput, PolicyStore},
    domain::{acceptance_model::Observation, financial_policy::TaxPolicy},
};
use std::path::PathBuf;
const A: &str = "00000000-0000-0000-0000-000000000001";
const B: &str = "00000000-0000-0000-0000-000000000002";
#[test]
#[ignore = "isolated PostgreSQL policy registry"]
fn durable_policy_and_model() {
    let p = PathBuf::from(std::env::var("DDA_LAB_SOCKET").unwrap());
    let mut store = PolicyStore::connect_local(&p, 55491, "lab_fin_a").unwrap();
    let tax = TaxPolicy {
        version: 1,
        effective_from: 10,
        effective_until: 20,
        vat_bps: 1900,
        local_tax_bps: 100,
        debit_tax_bps: 40,
        income_tax_bps: 3500,
    };
    assert!(store.add_tax(A, tax).unwrap());
    assert!(!store.add_tax(A, tax).unwrap());
    let mut conflict = tax;
    conflict.income_tax_bps = 2000;
    assert!(store.add_tax(A, conflict).is_err());
    conflict.version = 2;
    assert!(store.add_tax(A, conflict).is_err());
    assert_eq!(store.tax_at(A, 20), Err(Error::Missing));
    assert!(store.tax_at(B, 15).is_err());
    let row = |id, epoch, fee_bps, accepted| Observation {
        id,
        epoch,
        fee_bps,
        accepted,
    };
    let input = ModelInput {
        version: 1,
        cutoff: 10,
        rates: vec![160, 210],
        minimum_samples: 2,
        training: vec![
            row(1, 1, 160, true),
            row(2, 2, 160, true),
            row(3, 3, 210, false),
            row(4, 4, 210, false),
        ],
        holdout: vec![row(5, 10, 160, true), row(6, 11, 210, false)],
    };
    let expected = input.evaluate().unwrap();
    assert!(store.save_model(A, input.clone()).unwrap());
    assert!(!store.save_model(A, input.clone()).unwrap());
    let mut bad = input.clone();
    bad.holdout[0].accepted = false;
    assert!(store.save_model(A, bad).is_err());
    let mut leaked = input;
    leaked.version = 2;
    leaked.holdout[0].id = 1;
    assert_eq!(store.save_model(A, leaked), Err(Error::Invalid));
    drop(store);
    let mut store = PolicyStore::connect_local(&p, 55491, "lab_fin_a").unwrap();
    assert_eq!(store.tax_at(A, 15).unwrap(), tax);
    assert_eq!(store.load_model(A, 1).unwrap(), expected);
    let mut other = PolicyStore::connect_local(&p, 55491, "lab_fin_b").unwrap();
    assert_eq!(other.tax_at(B, 15), Err(Error::Missing));
    assert_eq!(other.load_model(B, 1), Err(Error::Missing));
    println!(
        "PASS: durable versioned scenario and reproducible model; replay, conflict, overlap, holdout leakage and tenant isolation"
    );
}
