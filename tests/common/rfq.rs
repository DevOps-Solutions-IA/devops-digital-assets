use digital_assets_lab::domain::{
    money::{Amount, Asset},
    quote::FeePolicy,
    routing::{
        AcceptanceCurve, AcceptancePoint, LabProvider, Offer, RiskPolicy, RouteRequest, Selection,
        SyntheticSigner, TrustedSyntheticSources, select,
    },
};
pub fn selected_route(now: u64, offer_id: &str) -> Selection {
    let curve = AcceptanceCurve::new(
        1,
        vec![
            AcceptancePoint {
                fee_bps: 160,
                probability_bps: 9000,
            },
            AcceptancePoint {
                fee_bps: 210,
                probability_bps: 8500,
            },
        ],
    )
    .unwrap();
    with_curve(now, offer_id, &curve)
}
pub fn with_curve(now: u64, offer_id: &str, curve: &AcceptanceCurve) -> Selection {
    let usd = |n| Amount::new(Asset::Usd, n);
    let usdt = |n| Amount::new(Asset::UsdtTron, n);
    let p = LabProvider::Hashflow;
    let signer = SyntheticSigner::new(p, &[7; 32]).unwrap();
    let offer = signer
        .sign(Offer {
            provider: p,
            id: offer_id.into(),
            principal: usd(100_000_000),
            delivery: usdt(1_000_000_000_000),
            capacity: usd(200_000_000),
            execution_cost: usd(100_000),
            network_cost: usd(50_000),
            other_cost: usd(10_000),
            observed_at: now,
            expires_at: now + 240,
            slippage_bps: 10,
            deviation_bps: 10,
            risk_bps: 20,
        })
        .unwrap();
    let mut sources = TrustedSyntheticSources::new();
    sources.add(p, &[7; 32]).unwrap();
    let sel = select(
        &sources,
        &[offer],
        RouteRequest {
            principal: usd(100_000_000),
            target: Asset::UsdtTron,
            risk: RiskPolicy {
                maximum_age_secs: 20,
                max_slippage_bps: 20,
                max_deviation_bps: 20,
                max_risk_bps: 100,
                max_cost: usd(200_000),
                min_delivery: usdt(1_000_000_000_000),
            },
            fee: FeePolicy {
                version: 1,
                minimum_bps: 100,
                standard_bps: 160,
                maximum_bps: 300,
            },
            curve,
            now,
        },
    )
    .unwrap();
    assert_eq!(sel.client_terms().bps, 210);
    sel
}
