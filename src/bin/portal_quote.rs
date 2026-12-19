//! F02 laboratory-only private quote worker, never bound to an HTTP port.
fn main() {
    digital_assets_lab::institutional_api::run_portal_quotes();
}
