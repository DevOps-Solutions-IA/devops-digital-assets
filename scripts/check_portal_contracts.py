#!/usr/bin/env python3
"""Compatibility checks among portal contracts, BFF routes and frontend clients."""
import json, re
from pathlib import Path
root = Path(__file__).resolve().parents[1]
bff = (root / "scripts/frontend_identity_http.py").read_text()
native_client = (root / "apps/enterprise-web/src/native-wallets.ts").read_text()
docs_client = (root / "apps/enterprise-web/src/documents.ts").read_text()
portal_client = (root / "apps/enterprise-web/src/portal.ts").read_text()
required = {
    "/portal-api/client/native-wallets",
    "/portal-api/admin/native-wallets",
    "/portal-api/admin/native-wallets/historical-audit",
    "/portal-api/client/documents",
    "/portal-api/client/overview",
    "/portal-api/client/orders",
}
contracts = {
    "native": json.loads((root / "contracts/frontend-portal-native-wallets-v1.json").read_text()),
    "documents": json.loads((root / "contracts/frontend-portal-documents-v1.json").read_text()),
    "portal": json.loads((root / "contracts/frontend-portal-openapi-v1.json").read_text()),
    "wallets": json.loads((root / "contracts/frontend-portal-wallets-v1.json").read_text()),
    "quotes": json.loads((root / "contracts/frontend-portal-quotes-v1.json").read_text()),
    "read": json.loads((root / "contracts/frontend-portal-read-v1.json").read_text()),
    "registration": json.loads((root / "contracts/frontend-portal-wallet-registration-v1.json").read_text()),
    "order_wallet": json.loads((root / "contracts/frontend-portal-order-wallet-v1.json").read_text()),
}
for name, spec in contracts.items():
    assert spec.get("openapi", "").startswith("3."), name
    assert "paths" in spec and spec["paths"], name
portal_paths = set(contracts["portal"]["paths"])
assert required <= portal_paths, sorted(required - portal_paths)
native_paths = set(contracts["native"]["paths"])
assert "/portal-api/admin/native-wallets/historical-audit" in native_paths
audit = contracts["native"]["paths"]["/portal-api/admin/native-wallets/historical-audit"]
assert "get" in audit and "post" in audit
assert "NATIVE_AUDIT" in bff and "nativeHistoricalAuditRecord" in bff
assert 'method:\'POST\'' in native_client.replace(" ", "") or 'method:"POST"' in native_client
assert "/portal-api/admin/native-wallets/historical-audit" in native_client
assert "original_amount" in docs_client and "corrected" in docs_client
assert "orders/" in docs_client and "/history" in docs_client
for path in (
    "/portal-api/client/native-wallets",
    "/portal-api/admin/native-wallets/historical-audit",
    "/portal-api/client/documents",
):
    assert path.split("/portal-api/")[1].split("{")[0][:12] in bff or path in json.dumps(list(portal_paths))
# Every portal OpenAPI path must appear as a literal or compiled route fragment in the BFF.
for path in portal_paths:
    token = path.replace("/portal-api", "").split("{")[0].rstrip("/")
    assert token in bff or token.replace("/client", "").replace("/admin", "") in bff, path
# Registration/verification/renewal/revocation remain versioned.
for path in (
    "/portal-api/client/wallet-registrations",
    "/portal-api/client/native-wallets/{wallet_ref}/renew",
    "/portal-api/admin/native-wallets/{wallet_ref}/revoke",
    "/portal-api/client/orders/{order_id}/history",
):
    assert path in portal_paths, path
history = contracts["documents"]["components"]["schemas"]["History"]
assert "statements" in history["properties"]
stmt = contracts["documents"]["components"]["schemas"]["Statement"]
assert set(stmt["required"]) >= {"kind", "status", "amount", "original_amount", "corrected"}
print("PASS portal contract compatibility", len(portal_paths), "paths")
