//! B08-B10 laboratory RFQ and deterministic expected-margin ranking.
//! Only authenticated synthetic offers are accepted; no live provider or execution path.
use super::{
    money::{Amount, Asset},
    quote::{Candidate, ClientTerms, Conversion, FeePolicy},
};
use aws_lc_rs::hmac;
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, BTreeSet},
    sync::Arc,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum LabProvider {
    Hashflow,
    ZeroX,
    Cow,
    OneInch,
    Otc,
}
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Offer {
    pub provider: LabProvider,
    pub id: String,
    pub principal: Amount,
    pub delivery: Amount,
    pub capacity: Amount,
    pub execution_cost: Amount,
    pub network_cost: Amount,
    pub other_cost: Amount,
    pub observed_at: u64,
    pub expires_at: u64,
    pub slippage_bps: u16,
    pub deviation_bps: u16,
    pub risk_bps: u16,
}
#[derive(Serialize)]
struct Wire<'a> {
    schema: &'static str,
    provider: LabProvider,
    id: &'a str,
    source_asset: &'static str,
    source_units: u64,
    target_asset: &'static str,
    target_units: u64,
    capacity_asset: &'static str,
    capacity_units: u64,
    execution: (&'static str, u64),
    network: (&'static str, u64),
    other: (&'static str, u64),
    observed_at: u64,
    expires_at: u64,
    slippage_bps: u16,
    deviation_bps: u16,
    risk_bps: u16,
}
fn wire(o: &Offer) -> Result<Vec<u8>, RouteError> {
    let a = |m: Amount| (m.asset().code(), m.units());
    serde_json::to_vec(&Wire {
        schema: "DDA_SYNTHETIC_RFQ_V1",
        provider: o.provider,
        id: &o.id,
        source_asset: o.principal.asset().code(),
        source_units: o.principal.units(),
        target_asset: o.delivery.asset().code(),
        target_units: o.delivery.units(),
        capacity_asset: o.capacity.asset().code(),
        capacity_units: o.capacity.units(),
        execution: a(o.execution_cost),
        network: a(o.network_cost),
        other: a(o.other_cost),
        observed_at: o.observed_at,
        expires_at: o.expires_at,
        slippage_bps: o.slippage_bps,
        deviation_bps: o.deviation_bps,
        risk_bps: o.risk_bps,
    })
    .map_err(|_| RouteError::InvalidOffer)
}
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SignedOffer {
    offer: Offer,
    tag: Vec<u8>,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RouteError {
    InvalidOffer,
    InvalidPolicy,
    InvalidCurve,
    ConflictingOffer,
    NoEligibleRoute,
}
pub struct SyntheticSigner {
    provider: LabProvider,
    key: hmac::Key,
}
impl SyntheticSigner {
    pub fn new(provider: LabProvider, secret: &[u8]) -> Result<Self, RouteError> {
        if secret.len() < 32 {
            return Err(RouteError::InvalidPolicy);
        }
        Ok(Self {
            provider,
            key: hmac::Key::new(hmac::HMAC_SHA256, secret),
        })
    }
    pub fn sign(&self, offer: Offer) -> Result<SignedOffer, RouteError> {
        if self.provider != offer.provider {
            return Err(RouteError::InvalidOffer);
        }
        let tag = hmac::sign(&self.key, &wire(&offer)?).as_ref().to_vec();
        Ok(SignedOffer { offer, tag })
    }
}
pub struct TrustedSyntheticSources {
    keys: BTreeMap<LabProvider, hmac::Key>,
}
impl TrustedSyntheticSources {
    pub fn new() -> Self {
        Self {
            keys: BTreeMap::new(),
        }
    }
    pub fn add(&mut self, provider: LabProvider, secret: &[u8]) -> Result<(), RouteError> {
        if secret.len() < 32 || self.keys.contains_key(&provider) {
            return Err(RouteError::InvalidPolicy);
        }
        self.keys
            .insert(provider, hmac::Key::new(hmac::HMAC_SHA256, secret));
        Ok(())
    }
    fn verify<'a>(&self, s: &'a SignedOffer) -> Result<&'a Offer, RouteError> {
        let key = self
            .keys
            .get(&s.offer.provider)
            .ok_or(RouteError::InvalidOffer)?;
        hmac::verify(key, &wire(&s.offer)?, &s.tag).map_err(|_| RouteError::InvalidOffer)?;
        Ok(&s.offer)
    }
}
impl Default for TrustedSyntheticSources {
    fn default() -> Self {
        Self::new()
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RiskPolicy {
    pub maximum_age_secs: u64,
    pub max_slippage_bps: u16,
    pub max_deviation_bps: u16,
    pub max_risk_bps: u16,
    pub max_cost: Amount,
    pub min_delivery: Amount,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct AcceptancePoint {
    pub fee_bps: u16,
    pub probability_bps: u16,
}
pub struct AcceptanceCurve {
    version: u32,
    points: Vec<AcceptancePoint>,
}
impl AcceptanceCurve {
    pub fn new(version: u32, points: Vec<AcceptancePoint>) -> Result<Self, RouteError> {
        if version == 0
            || points.is_empty()
            || points.len() > 101
            || points
                .iter()
                .any(|p| p.fee_bps > 10_000 || p.probability_bps > 10_000)
            || points.windows(2).any(|p| {
                p[0].fee_bps >= p[1].fee_bps || p[0].probability_bps < p[1].probability_bps
            })
        {
            return Err(RouteError::InvalidCurve);
        }
        Ok(Self { version, points })
    }
}
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct ReplayInput {
    principal: Amount,
    target: Asset,
    risk: RiskPolicy,
    fee: FeePolicy,
    curve_version: u32,
    points: Vec<AcceptancePoint>,
    now: u64,
    offers: Vec<SignedOffer>,
    authenticated: Vec<bool>,
    risk_eligible: Vec<bool>,
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Selection {
    provider: LabProvider,
    quote_id: String,
    candidate: Candidate,
    expected_numerator: u128,
    curve_version: u32,
    offer_sha256: String,
    probability_bps: u16,
    replay: Arc<ReplayInput>,
}
impl Selection {
    pub fn client_terms(&self) -> ClientTerms {
        self.candidate.client_terms()
    }
    pub fn provider(&self) -> LabProvider {
        self.provider
    }
    pub fn quote_id(&self) -> &str {
        &self.quote_id
    }
    pub fn expected_margin_minor_units(&self) -> u64 {
        (self.expected_numerator / 10_000) as u64
    }
    pub(crate) fn audit_document(&self) -> serde_json::Value {
        let t = self.client_terms();
        serde_json::json!({
            "schema":"DDA_LAB_ROUTE_EVIDENCE_V1","provider":self.provider,"offer_id":self.quote_id,
            "offer_sha256":self.offer_sha256,"principal_asset":t.principal.asset().code(),
            "principal_units":t.principal.units().to_string(),"delivery_asset":t.delivery.asset().code(),
            "delivery_units":t.delivery.units().to_string(),"fee_units":t.remuneration.units().to_string(),
            "total_units":t.total.units().to_string(),"fee_bps":t.bps,"policy_version":t.policy_version,
            "expires_at":t.expires_at,"curve_version":self.curve_version,"probability_bps":self.probability_bps,
            "cost_units":self.candidate.internal_cost().units().to_string(),
            "margin_units":self.candidate.internal_margin().units().to_string(),
            "expected_numerator":self.expected_numerator.to_string(),
            "replay": &*self.replay
        })
    }
    /// Reauthenticate every recorded input and rerun the versioned selection against
    /// the supplied laboratory trust context; never trust a persisted winner.
    pub fn replay_document(
        sources: &TrustedSyntheticSources,
        document: &serde_json::Value,
    ) -> Result<Self, RouteError> {
        if document.get("schema").and_then(|v| v.as_str()) != Some("DDA_LAB_ROUTE_EVIDENCE_V1") {
            return Err(RouteError::InvalidOffer);
        }
        let input: ReplayInput = serde_json::from_value(
            document
                .get("replay")
                .ok_or(RouteError::InvalidOffer)?
                .clone(),
        )
        .map_err(|_| RouteError::InvalidOffer)?;
        let curve = AcceptanceCurve::new(input.curve_version, input.points.clone())?;
        let result = select(
            sources,
            &input.offers,
            RouteRequest {
                principal: input.principal,
                target: input.target,
                risk: input.risk,
                fee: input.fee,
                curve: &curve,
                now: input.now,
            },
        )?;
        if &result.audit_document() != document {
            return Err(RouteError::InvalidOffer);
        }
        Ok(result)
    }
    pub fn curve_version(&self) -> u32 {
        self.curve_version
    }
}
fn qualifies(
    o: &Offer,
    principal: Amount,
    target: Asset,
    risk: RiskPolicy,
    now: u64,
) -> Option<Amount> {
    if o.id.is_empty()
        || o.id.len() > 128
        || !o
            .id
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || b"_-".contains(&c))
        || o.principal != principal
        || o.delivery.asset() != target
        || o.delivery.units() < risk.min_delivery.units()
        || o.delivery.units() == 0
        || o.capacity.asset() != principal.asset()
        || o.capacity.units() < principal.units()
        || o.observed_at > now
        || o.expires_at <= now
        || now - o.observed_at > risk.maximum_age_secs
        || o.expires_at <= o.observed_at
        || o.slippage_bps > risk.max_slippage_bps
        || o.deviation_bps > risk.max_deviation_bps
        || o.risk_bps > risk.max_risk_bps
    {
        return None;
    }
    let cost = o
        .execution_cost
        .checked_add(o.network_cost)
        .ok()?
        .checked_add(o.other_cost)
        .ok()?;
    if cost.asset() != principal.asset() || cost.units() > risk.max_cost.units() {
        return None;
    }
    Some(cost)
}
pub struct RouteRequest<'a> {
    pub principal: Amount,
    pub target: Asset,
    pub risk: RiskPolicy,
    pub fee: FeePolicy,
    pub curve: &'a AcceptanceCurve,
    pub now: u64,
}
pub fn select(
    sources: &TrustedSyntheticSources,
    offers: &[SignedOffer],
    request: RouteRequest<'_>,
) -> Result<Selection, RouteError> {
    let RouteRequest {
        principal,
        target,
        risk,
        fee,
        curve,
        now,
    } = request;
    if principal.units() == 0
        || principal.asset() == target
        || risk.max_cost.asset() != principal.asset()
        || risk.min_delivery.asset() != target
        || risk.min_delivery.units() == 0
        || risk.maximum_age_secs == 0
        || risk.max_slippage_bps > 10_000
        || risk.max_deviation_bps > 10_000
        || risk.max_risk_bps > 10_000
        || fee.version == 0
        || fee.minimum_bps > fee.standard_bps
        || fee.standard_bps > fee.maximum_bps
        || fee.maximum_bps > 10_000
        || !curve.points.iter().any(|p| p.fee_bps == fee.standard_bps)
        || offers.len() > 100
        || offers
            .iter()
            .any(|s| s.offer.id.len() > 128 || s.tag.len() != 32)
    {
        return Err(RouteError::InvalidPolicy);
    }
    // Canonical order makes evidence stable even if provider responses arrive differently.
    let mut ordered = offers
        .iter()
        .map(|s| serde_json::to_string(s).map(|key| (key, s.clone())))
        .collect::<Result<Vec<_>, _>>()
        .map_err(|_| RouteError::InvalidOffer)?;
    ordered.sort_by(|a, b| a.0.cmp(&b.0));
    let inputs: Vec<_> = ordered.into_iter().map(|(_, s)| s).collect();
    let authenticated = inputs.iter().map(|s| sources.verify(s).is_ok()).collect();
    let risk_eligible = inputs
        .iter()
        .map(|s| {
            sources
                .verify(s)
                .ok()
                .and_then(|o| qualifies(o, principal, target, risk, now))
                .is_some()
        })
        .collect();
    let replay = Arc::new(ReplayInput {
        principal,
        target,
        risk,
        fee,
        curve_version: curve.version,
        points: curve.points.clone(),
        now,
        offers: inputs,
        authenticated,
        risk_eligible,
    });
    let mut seen = BTreeSet::new();
    let mut best: Option<Selection> = None;
    for signed in offers {
        let Ok(o) = sources.verify(signed) else {
            continue;
        };
        if !seen.insert((o.provider, o.id.clone())) {
            return Err(RouteError::ConflictingOffer);
        }
        let Some(cost) = qualifies(o, principal, target, risk, now) else {
            continue;
        };
        for p in &curve.points {
            if p.probability_bps == 0 {
                continue;
            }
            let Ok(c) = Candidate::new(
                fee,
                principal,
                Conversion {
                    target,
                    numerator: o.delivery.units(),
                    denominator: principal.units(),
                },
                p.fee_bps,
                cost,
                now,
                o.expires_at,
            ) else {
                continue;
            };
            let expected = u128::from(c.internal_margin().units()) * u128::from(p.probability_bps);
            let n = Selection {
                provider: o.provider,
                quote_id: o.id.clone(),
                candidate: c,
                expected_numerator: expected,
                curve_version: curve.version,
                offer_sha256: aws_lc_rs::digest::digest(&aws_lc_rs::digest::SHA256, &wire(o)?)
                    .as_ref()
                    .iter()
                    .map(|b| format!("{b:02x}"))
                    .collect(),
                probability_bps: p.probability_bps,
                replay: replay.clone(),
            };
            let better = best.as_ref().is_none_or(|b| {
                let x = n.client_terms();
                let y = b.client_terms();
                n.expected_numerator > b.expected_numerator
                    || (n.expected_numerator == b.expected_numerator
                        && (x.bps < y.bps
                            || (x.bps == y.bps
                                && (x.delivery.units() > y.delivery.units()
                                    || (x.delivery.units() == y.delivery.units()
                                        && (&n.provider, &n.quote_id)
                                            < (&b.provider, &b.quote_id))))))
            });
            if better {
                best = Some(n);
            }
        }
    }
    best.ok_or(RouteError::NoEligibleRoute)
}
#[cfg(test)]
mod tests {
    use super::*;
    fn usd(n: u64) -> Amount {
        Amount::new(Asset::Usd, n)
    }
    fn usdt(n: u64) -> Amount {
        Amount::new(Asset::UsdtTron, n)
    }
    fn fee() -> FeePolicy {
        FeePolicy {
            version: 1,
            minimum_bps: 100,
            standard_bps: 160,
            maximum_bps: 300,
        }
    }
    fn curve() -> AcceptanceCurve {
        AcceptanceCurve::new(
            1,
            vec![
                AcceptancePoint {
                    fee_bps: 100,
                    probability_bps: 10_000,
                },
                AcceptancePoint {
                    fee_bps: 160,
                    probability_bps: 9000,
                },
                AcceptancePoint {
                    fee_bps: 210,
                    probability_bps: 8500,
                },
                AcceptancePoint {
                    fee_bps: 300,
                    probability_bps: 3000,
                },
            ],
        )
        .unwrap()
    }
    fn risk() -> RiskPolicy {
        RiskPolicy {
            maximum_age_secs: 20,
            max_slippage_bps: 20,
            max_deviation_bps: 20,
            max_risk_bps: 100,
            max_cost: usd(200_000),
            min_delivery: usdt(1_000_000_000_000),
        }
    }
    fn offer(p: LabProvider, id: &str) -> Offer {
        Offer {
            provider: p,
            id: id.into(),
            principal: usd(100_000_000),
            delivery: usdt(1_000_000_000_000),
            capacity: usd(200_000_000),
            execution_cost: usd(100_000),
            network_cost: usd(50_000),
            other_cost: usd(10_000),
            observed_at: 10,
            expires_at: 40,
            slippage_bps: 10,
            deviation_bps: 10,
            risk_bps: 20,
        }
    }
    fn sign(o: Offer) -> SignedOffer {
        SyntheticSigner::new(o.provider, &[o.provider as u8 + 1; 32])
            .unwrap()
            .sign(o)
            .unwrap()
    }
    fn sources() -> TrustedSyntheticSources {
        let mut s = TrustedSyntheticSources::new();
        for p in [
            LabProvider::Hashflow,
            LabProvider::ZeroX,
            LabProvider::Cow,
            LabProvider::OneInch,
            LabProvider::Otc,
        ] {
            s.add(p, &[p as u8 + 1; 32]).unwrap();
        }
        s
    }
    fn run(offers: &[SignedOffer], r: RiskPolicy, now: u64) -> Result<Selection, RouteError> {
        select(
            &sources(),
            offers,
            RouteRequest {
                principal: usd(100_000_000),
                target: Asset::UsdtTron,
                risk: r,
                fee: fee(),
                curve: &curve(),
                now,
            },
        )
    }
    #[test]
    fn dynamic_expected_margin_not_highest_fee() {
        let x = run(&[sign(offer(LabProvider::Hashflow, "a"))], risk(), 20).unwrap();
        assert_eq!(x.client_terms().bps, 210);
        assert_eq!(x.expected_margin_minor_units(), 1_649_000);
        assert_eq!(x.client_terms().total, usd(102_100_000));
    }
    #[test]
    fn five_synthetic_adapters_choose_lower_cost() {
        let mut all: Vec<_> = [
            LabProvider::Hashflow,
            LabProvider::ZeroX,
            LabProvider::Cow,
            LabProvider::OneInch,
            LabProvider::Otc,
        ]
        .into_iter()
        .map(|p| offer(p, "a"))
        .collect();
        all[3].execution_cost = usd(50_000);
        let x = run(&all.into_iter().map(sign).collect::<Vec<_>>(), risk(), 20).unwrap();
        assert_eq!(x.provider(), LabProvider::OneInch);
    }
    #[test]
    fn tampered_signature_is_rejected() {
        let mut x = sign(offer(LabProvider::Hashflow, "a"));
        x.offer.network_cost = usd(1);
        assert_eq!(run(&[x], risk(), 20), Err(RouteError::NoEligibleRoute));
    }
    #[test]
    fn expires_and_stale() {
        for now in [9, 31, 40] {
            assert_eq!(
                run(&[sign(offer(LabProvider::Hashflow, "a"))], risk(), now),
                Err(RouteError::NoEligibleRoute)
            );
        }
    }
    #[test]
    fn depth_risk_depeg_slippage_and_delivery() {
        for i in 0..5 {
            let mut x = offer(LabProvider::Hashflow, "a");
            match i {
                0 => x.capacity = usd(1),
                1 => x.risk_bps = 101,
                2 => x.deviation_bps = 21,
                3 => x.slippage_bps = 21,
                _ => x.delivery = usdt(1),
            };
            assert_eq!(
                run(&[sign(x)], risk(), 20),
                Err(RouteError::NoEligibleRoute)
            );
        }
    }
    #[test]
    fn wrong_cost_asset_and_overflow() {
        for cost in [Amount::new(Asset::Cop, 1), usd(u64::MAX)] {
            let mut x = offer(LabProvider::Hashflow, "a");
            x.other_cost = cost;
            assert_eq!(
                run(&[sign(x)], risk(), 20),
                Err(RouteError::NoEligibleRoute)
            );
        }
    }
    #[test]
    fn duplicate_offer_fails_closed() {
        assert_eq!(
            run(
                &[
                    sign(offer(LabProvider::Hashflow, "a")),
                    sign(offer(LabProvider::Hashflow, "a"))
                ],
                risk(),
                20
            ),
            Err(RouteError::ConflictingOffer)
        );
    }
    #[test]
    fn invalid_probability_curve() {
        assert!(
            AcceptanceCurve::new(
                1,
                vec![
                    AcceptancePoint {
                        fee_bps: 160,
                        probability_bps: 4000
                    },
                    AcceptancePoint {
                        fee_bps: 210,
                        probability_bps: 5000
                    }
                ]
            )
            .is_err()
        );
    }
    #[test]
    fn deterministic_tie_independent_of_arrival() {
        let a = run(
            &[
                sign(offer(LabProvider::Otc, "b")),
                sign(offer(LabProvider::Hashflow, "a")),
            ],
            risk(),
            20,
        )
        .unwrap();
        let b = run(
            &[
                sign(offer(LabProvider::Hashflow, "a")),
                sign(offer(LabProvider::Otc, "b")),
            ],
            risk(),
            20,
        )
        .unwrap();
        assert_eq!(a, b);
    }
    #[test]
    fn complete_replay_and_tamper_detection() {
        let mut stale = offer(LabProvider::Cow, "stale");
        stale.expires_at = 19;
        let mut lower = offer(LabProvider::OneInch, "lower");
        lower.execution_cost = usd(50_000);
        let offers = [
            sign(stale),
            sign(lower),
            sign(offer(LabProvider::Otc, "other")),
        ];
        let winner = run(&offers, risk(), 20).unwrap();
        let doc = winner.audit_document();
        assert_eq!(doc["replay"]["offers"].as_array().unwrap().len(), 3);
        assert_eq!(
            Selection::replay_document(&sources(), &doc).unwrap(),
            winner
        );
        for (field, value) in [
            ("fee_bps", serde_json::json!(100)),
            ("expected_numerator", serde_json::json!("0")),
            ("offer_sha256", serde_json::json!("forged")),
        ] {
            let mut altered = doc.clone();
            altered[field] = value;
            assert!(Selection::replay_document(&sources(), &altered).is_err());
        }
        let mut altered = doc.clone();
        altered["replay"]["offers"][0]["offer"]["network_cost"]["units"] = serde_json::json!(1);
        assert!(Selection::replay_document(&sources(), &altered).is_err());
        assert!(Selection::replay_document(&TrustedSyntheticSources::new(), &doc).is_err());
    }
    #[test]
    fn no_implicit_cross_network() {
        let mut x = offer(LabProvider::Hashflow, "a");
        x.delivery = Amount::new(Asset::UsdtEthereum, 1_000_000_000_000);
        assert_eq!(
            run(&[sign(x)], risk(), 20),
            Err(RouteError::NoEligibleRoute)
        );
    }
}
