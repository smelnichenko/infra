#!/usr/bin/env bash
# paca-once.sh - the Secrets Paca's chart reads (existingSecret), made once in namespace paca: random values, passed
# to kubectl on stdin and printed nowhere. Run after paca-database has made CloudNativePG's paca-postgres-app.
#
#   paca-secrets  JWT_SECRET ADMIN_PASSWORD ENCRYPTION_KEY POSTGRES_PASSWORD STORAGE_ACCESS_KEY_ID
#                 STORAGE_SECRET_ACCESS_KEY DATABASE_URL VALKEY_PASSWORD REDIS_URL INTERNAL_API_KEY
#   paca-rustfs   RUSTFS_ACCESS_KEY RUSTFS_SECRET_KEY (the bundled store's own keys)
#
# Skipped when paca-secrets exists: its ENCRYPTION_KEY encrypts what is stored, a new one would make that unreadable.
set -euo pipefail
ns=paca
if kubectl -n "$ns" get secret paca-secrets >/dev/null 2>&1; then echo "paca-secrets exists: skipped"; exit 0; fi
for _ in $(seq 60); do kubectl -n "$ns" get secret paca-postgres-app >/dev/null 2>&1 && break; sleep 5; done
uri=$(kubectl -n "$ns" get secret paca-postgres-app -o jsonpath='{.data.uri}' | base64 -d)
[ -n "$uri" ] || { echo "paca-postgres-app has no uri" >&2; exit 1; }
hex() { openssl rand -hex "$1"; }
valkey=$(hex 24)
python3 -I - "$ns" "$uri" "$valkey" "$(hex 32)" "$(hex 16)" "$(hex 32)" "$(hex 32)" "$(hex 10)" "$(hex 24)" <<'PY' | kubectl apply -f - >/dev/null
import json, sys
ns, uri, valkey, jwt, admin, enc, internal, s3id, s3key = sys.argv[1:]
def secret(name, data):
    return {"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
            "metadata": {"name": name, "namespace": ns}, "stringData": data}
print(json.dumps({"apiVersion": "v1", "kind": "List", "items": [
    secret("paca-secrets", {
        "JWT_SECRET": jwt, "ADMIN_PASSWORD": admin, "ENCRYPTION_KEY": enc, "POSTGRES_PASSWORD": "",
        "STORAGE_ACCESS_KEY_ID": "", "STORAGE_SECRET_ACCESS_KEY": "", "DATABASE_URL": uri,
        "VALKEY_PASSWORD": valkey, "REDIS_URL": f"redis://:{valkey}@paca-valkey:6379/0", "INTERNAL_API_KEY": internal}),
    secret("paca-rustfs", {"RUSTFS_ACCESS_KEY": s3id, "RUSTFS_SECRET_KEY": s3key}),
]}))
PY
echo "paca-secrets and paca-rustfs made"

# CloudNativePG leaves PUBLIC without CONNECT on the database it makes; Paca's plugins log in as migration roles Paca
# makes itself, which then cannot connect ("permission denied for database", com.paca.gitea's install, 2026-12-28).
# PostgreSQL's default, given back:
kubectl -n "$ns" exec paca-postgres-1 -c postgres -- psql -U postgres -d paca --set=ON_ERROR_STOP=1 --quiet \
  -c "GRANT CONNECT ON DATABASE paca TO PUBLIC"
