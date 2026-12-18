//! Verify a signed ID token against a locally admitted, pinned issuer key.
use jsonwebtoken::{Algorithm, DecodingKey, Validation, decode, decode_header};
use serde::Deserialize;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IdentityError {
    InvalidConfiguration,
    InvalidToken,
    InvalidClaims,
}

#[derive(Deserialize)]
struct Claims {
    sub: String,
    iss: String,
    aud: String,
    exp: u64,
    iat: u64,
    nonce: String,
    #[serde(default)]
    azp: Option<String>,
    #[serde(default)]
    auth_time: Option<u64>,
    #[serde(default)]
    amr: Vec<String>,
}
#[derive(Debug, PartialEq, Eq)]
pub struct VerifiedIdentity {
    subject: String,
    issuer: String,
    mfa: bool,
    issued_at: u64,
    expires_at: u64,
    mfa_time: Option<u64>,
}
impl VerifiedIdentity {
    pub fn subject(&self) -> &str {
        &self.subject
    }
    pub fn issuer(&self) -> &str {
        &self.issuer
    }
    pub const fn issued_at(&self) -> u64 {
        self.issued_at
    }
    pub const fn expires_at(&self) -> u64 {
        self.expires_at
    }
    pub const fn mfa_time(&self) -> Option<u64> {
        self.mfa_time
    }
    pub const fn mfa(&self) -> bool {
        self.mfa
    }
}
pub struct PinnedIssuer {
    issuer: String,
    client_id: String,
    key_id: String,
    key: DecodingKey,
    previous: Option<(String, DecodingKey, u64)>,
}
impl PinnedIssuer {
    /// Configuration comes from an admitted issuer, never from an untrusted token.
    pub fn new(
        issuer: &str,
        client_id: &str,
        key_id: &str,
        n: &str,
        e: &str,
    ) -> Result<Self, IdentityError> {
        if issuer.is_empty()
            || client_id.is_empty()
            || key_id.is_empty()
            || n.len() < 342
            || n.len() > 1024
            || e.is_empty()
            || e.len() > 16
        {
            return Err(IdentityError::InvalidConfiguration);
        }
        let key = DecodingKey::from_rsa_components(n, e)
            .map_err(|_| IdentityError::InvalidConfiguration)?;
        Ok(Self {
            issuer: issuer.into(),
            client_id: client_id.into(),
            key_id: key_id.into(),
            key,
            previous: None,
        })
    }
    /// Only an explicitly admitted replacement for this client and issuer may overlap.
    pub fn rotate(
        &mut self,
        mut next: Self,
        now: u64,
        retire_at: u64,
    ) -> Result<(), IdentityError> {
        if next.issuer != self.issuer
            || next.client_id != self.client_id
            || next.key_id == self.key_id
            || next.previous.is_some()
            || retire_at <= now
            || retire_at - now > 900
            || self
                .previous
                .as_ref()
                .is_some_and(|(id, _, until)| *until > now || id == &next.key_id)
        {
            return Err(IdentityError::InvalidConfiguration);
        }
        std::mem::swap(self, &mut next);
        self.previous = Some((next.key_id, next.key, retire_at));
        Ok(())
    }
    /// ID token only. Nonce is supplied by the trusted session flow, not by the client.
    /// Issuer-specific MFA semantics must be admitted before sessions are provisioned.
    pub fn verify(
        &self,
        token: &str,
        expected_nonce: &str,
        now: u64,
    ) -> Result<VerifiedIdentity, IdentityError> {
        if token.len() > 16384 || expected_nonce.len() < 16 || expected_nonce.len() > 256 {
            return Err(IdentityError::InvalidToken);
        }
        let h = decode_header(token).map_err(|_| IdentityError::InvalidToken)?;
        if h.alg != Algorithm::RS256 {
            return Err(IdentityError::InvalidToken);
        }
        let key = match (&h.kid, &self.previous) {
            (Some(id), _) if id == &self.key_id => &self.key,
            (Some(id), Some((old, key, until))) if id == old && now < *until => key,
            _ => return Err(IdentityError::InvalidToken),
        };
        let mut v = Validation::new(Algorithm::RS256);
        v.leeway = 0;
        v.validate_nbf = true;
        v.set_issuer(&[&self.issuer]);
        v.set_audience(&[&self.client_id]);
        v.set_required_spec_claims(&["exp", "iss", "aud", "sub"]);
        let c = decode::<Claims>(token, key, &v)
            .map_err(|_| IdentityError::InvalidToken)?
            .claims;
        if c.sub.is_empty()
            || c.sub.len() > 128
            || c.iss != self.issuer
            || c.aud != self.client_id
            || c.nonce != expected_nonce
            || c.azp.as_ref().is_some_and(|a| a != &self.client_id)
            || c.iat > now
            || c.exp <= now
            || c.exp.saturating_sub(c.iat) > 900
            || now.saturating_sub(c.iat) > 900
        {
            return Err(IdentityError::InvalidClaims);
        }
        let mfa = c.amr.iter().any(|a| a == "mfa")
            && c.auth_time
                .is_some_and(|t| t <= c.iat && now.saturating_sub(t) < 900);
        Ok(VerifiedIdentity {
            subject: c.sub,
            issuer: c.iss,
            mfa,
            issued_at: c.iat,
            expires_at: c.exp,
            mfa_time: if mfa { c.auth_time } else { None },
        })
    }
}
