//! Local relying-party state, nonce, PKCE S256 and transactional session binding.
//! An admitted OIDC issuer must independently enforce the PKCE exchange.
use super::oidc::{IdentityError, PinnedIssuer};
use aws_lc_rs::{
    digest,
    rand::{SecureRandom, SystemRandom},
};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use postgres::{Client, Config, NoTls};
use std::{
    path::Path,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LoginError {
    Entropy,
    Invalid,
    Identity,
    Database,
    Denied,
}
impl From<IdentityError> for LoginError {
    fn from(_: IdentityError) -> Self {
        Self::Identity
    }
}
fn db_error(e: postgres::Error) -> LoginError {
    if e.code()
        .is_some_and(|c| c.code() == "42501" || c.code() == "23505")
    {
        LoginError::Denied
    } else {
        LoginError::Database
    }
}
fn random_value() -> Result<String, LoginError> {
    let mut bytes = [0u8; 32];
    SystemRandom::new()
        .fill(&mut bytes)
        .map_err(|_| LoginError::Entropy)?;
    Ok(URL_SAFE_NO_PAD.encode(bytes))
}
pub fn s256(verifier: &str) -> Result<String, LoginError> {
    if !(43..=128).contains(&verifier.len())
        || !verifier
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"-._~".contains(&b))
    {
        return Err(LoginError::Invalid);
    }
    Ok(URL_SAFE_NO_PAD.encode(digest::digest(&digest::SHA256, verifier.as_bytes()).as_ref()))
}
pub struct LoginAttempt {
    state: String,
    nonce: String,
    verifier: String,
}
impl LoginAttempt {
    pub fn new() -> Result<Self, LoginError> {
        Ok(Self {
            state: random_value()?,
            nonce: random_value()?,
            verifier: random_value()?,
        })
    }
    pub fn state(&self) -> &str {
        &self.state
    }
    pub fn nonce(&self) -> &str {
        &self.nonce
    }
    pub fn verifier(&self) -> &str {
        &self.verifier
    }
    pub fn challenge(&self) -> Result<String, LoginError> {
        s256(&self.verifier)
    }
}
pub struct SessionBroker {
    client: Client,
}
impl SessionBroker {
    pub fn connect_local(socket: &Path, login: &str, port: u16) -> Result<Self, LoginError> {
        if !socket.is_absolute() || !socket.is_dir() || login != "lab_oidc_broker" || port == 0 {
            return Err(LoginError::Invalid);
        }
        let mut c = Config::new();
        c.host_path(socket)
            .port(port)
            .user(login)
            .dbname("postgres")
            .connect_timeout(Duration::from_secs(3))
            .options("-c statement_timeout=5000");
        Ok(Self {
            client: c.connect(NoTls).map_err(db_error)?,
        })
    }
    pub fn begin(
        &mut self,
        a: &LoginAttempt,
        tenant: &str,
        issuer: &str,
    ) -> Result<(), LoginError> {
        self.client
            .query_one(
                "SELECT identity.begin_login($1,$2,$3,$4)",
                &[&a.state(), &a.nonce(), &tenant, &issuer],
            )
            .map_err(db_error)?;
        Ok(())
    }
    /// Internal callback only. The token must come from the admitted code exchange.
    /// This adapter does not implement the HTTP code exchange itself.
    pub fn finish(
        &mut self,
        a: &LoginAttempt,
        returned_state: &str,
        token: &str,
        issuer: &PinnedIssuer,
    ) -> Result<String, LoginError> {
        if returned_state != a.state() {
            return Err(LoginError::Invalid);
        }
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_err(|_| LoginError::Invalid)?
            .as_secs();
        let identity = issuer.verify(token, a.nonce(), now)?;
        let iat = i64::try_from(identity.issued_at()).map_err(|_| LoginError::Invalid)?;
        let exp = i64::try_from(identity.expires_at()).map_err(|_| LoginError::Invalid)?;
        let mfa = identity
            .mfa_time()
            .map(i64::try_from)
            .transpose()
            .map_err(|_| LoginError::Invalid)?;
        self.client
            .query_one(
                "SELECT identity.consume_login($1,$2,$3,$4,$5,$6,$7)::text",
                &[
                    &a.state(),
                    &a.nonce(),
                    &identity.issuer(),
                    &identity.subject(),
                    &iat,
                    &exp,
                    &mfa,
                ],
            )
            .map_err(db_error)?
            .try_get(0)
            .map_err(db_error)
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rfc7636_vector() {
        assert_eq!(
            s256("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk").unwrap(),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        );
    }
    #[test]
    fn invalid_verifier() {
        assert_eq!(s256("short"), Err(LoginError::Invalid));
        assert_eq!(s256(&" ".repeat(43)), Err(LoginError::Invalid));
    }
    #[test]
    fn independent_random_values() {
        let a = LoginAttempt::new().unwrap();
        let b = LoginAttempt::new().unwrap();
        assert_eq!(a.state().len(), 43);
        assert_ne!(a.state(), a.nonce());
        assert_ne!(a.verifier(), b.verifier());
        assert_ne!(a.state(), b.state());
        assert_eq!(a.challenge().unwrap().len(), 43);
    }
}
