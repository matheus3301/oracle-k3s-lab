"""Bootstrap Grafana, Zot, and shared data exporter credentials on the lab cluster."""

import argparse
import base64
import getpass
import hashlib
import hmac
import json
import secrets
import subprocess
import sys


CONTEXT = ["kubectl", "--context", "k3s-lab-01"]
REGISTRY = "registry.javazap.dev"


def read_secret(namespace, name):
    output = subprocess.check_output([
        *CONTEXT, "-n", namespace, "get", "secret", name, "--ignore-not-found", "-o", "json",
    ])
    return json.loads(output) if output.strip() else None


def create_secret(namespace, name, values, secret_type="Opaque"):
    resource = {
        "apiVersion": "v1",
        "kind": "Secret",
        "metadata": {"name": name, "namespace": namespace},
        "type": secret_type,
        "stringData": values,
    }
    subprocess.run([*CONTEXT, "create", "-f", "-"], input=json.dumps(resource), text=True, check=True)


def registry_password(name, username):
    existing = read_secret("registry", name)
    if existing:
        config = json.loads(base64.b64decode(existing["data"][".dockerconfigjson"]))
        auth = config["auths"][REGISTRY]["auth"]
        existing_user, password = base64.b64decode(auth).decode().split(":", 1)
        if existing_user != username or not password:
            raise ValueError(f"Unexpected credentials in registry/{name}")
        return password

    password = secrets.token_urlsafe(32)
    auth = base64.b64encode(f"{username}:{password}".encode()).decode()
    config = json.dumps({"auths": {REGISTRY: {"auth": auth}}})
    create_secret("registry", name, {".dockerconfigjson": config}, "kubernetes.io/dockerconfigjson")
    return password


def htpasswd_entry(username, password):
    return subprocess.check_output(
        ["htpasswd", "-niB", "-C", "10", username], input=password + "\n", text=True,
    ).strip()


def add_zot_admin():
    secret = read_secret("registry", "zot-htpasswd")
    encoded_entries = secret["data"]["htpasswd"]
    entries = base64.b64decode(encoded_entries).decode()
    if any(entry.startswith("admin:") for entry in entries.splitlines()):
        print("Zot admin already exists")
        return

    if sys.stdin.isatty():
        password = getpass.getpass("Zot admin password: ")
    else:
        password = sys.stdin.readline().rstrip("\r\n")
    if not password or len(password.encode()) > 72:
        raise SystemExit("The Zot admin password must contain between 1 and 72 bytes")

    updated_entries = entries.rstrip("\n") + "\n" + htpasswd_entry("admin", password) + "\n"
    patch = [
        {"op": "test", "path": "/data/htpasswd", "value": encoded_entries},
        {"op": "replace", "path": "/data/htpasswd",
         "value": base64.b64encode(updated_entries.encode()).decode()},
    ]
    subprocess.run(
        [*CONTEXT, "-n", "registry", "patch", "secret", "zot-htpasswd",
         "--type=json", "--patch-file=/dev/stdin"],
        input=json.dumps(patch), text=True, check=True,
    )


def exporter_password(name):
    existing = read_secret("monitoring", name)
    if existing:
        return base64.b64decode(existing["data"]["password"]).decode()
    password = secrets.token_urlsafe(40)
    create_secret("monitoring", name, {"password": password})
    return password


def postgres_verifier(password):
    salt = secrets.token_bytes(16)
    iterations = 4096
    salted = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, iterations)
    client_key = hmac.digest(salted, b"Client Key", "sha256")
    stored_key = hashlib.sha256(client_key).digest()
    server_key = hmac.digest(salted, b"Server Key", "sha256")
    salt64, stored64, server64 = (
        base64.b64encode(value).decode() for value in (salt, stored_key, server_key)
    )
    return f"SCRAM-SHA-256${iterations}:{salt64}${stored64}:{server64}"


def bootstrap_shared_exporters():
    password = exporter_password("postgres-exporter-auth")
    verifier = postgres_verifier(password)
    sql = f"""
BEGIN;
DO $$BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'postgres-exporter') THEN
        CREATE ROLE "postgres-exporter";
    END IF;
END$$;
ALTER ROLE "postgres-exporter" LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION
  NOBYPASSRLS CONNECTION LIMIT 3 PASSWORD '{verifier}';
GRANT pg_monitor TO "postgres-exporter";
GRANT CONNECT ON DATABASE postgres TO "postgres-exporter";
ALTER ROLE "postgres-exporter" IN DATABASE postgres SET default_transaction_read_only = on;
ALTER ROLE "postgres-exporter" IN DATABASE postgres SET statement_timeout = '5s';
ALTER ROLE "postgres-exporter" IN DATABASE postgres SET idle_in_transaction_session_timeout = '30s';
COMMIT;
"""
    subprocess.run([
        *CONTEXT, "-n", "shared", "exec", "-i", "statefulset/shared-postgresql", "-c", "postgresql",
        "--", "psql", "-Xqw", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1",
    ], input=sql, text=True, check=True)

    password = exporter_password("redis-exporter-auth")
    password_hash = hashlib.sha256(password.encode()).hexdigest()
    acl = """
export REDISCLI_AUTH="$(cat "$REDIS_PASSWORD_FILE")"
result=$(redis-cli -e --raw -x ACL SETUSER redis-exporter reset on -@all +ping +info \
  '+client|setname' '+client|setinfo' '+latency|latest' '+latency|histogram')
test "$result" = OK
test "$(redis-cli -e --raw ACL SAVE)" = OK
"""
    subprocess.run([
        *CONTEXT, "-n", "shared", "exec", "-i", "statefulset/shared-redis-master", "-c", "redis",
        "--", "bash", "-ec", acl,
    ], input="#" + password_hash, text=True, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--zot-admin", action="store_true", help="Add the personal Zot admin login")
    modes.add_argument("--shared-exporters", action="store_true", help="Provision the shared data exporter logins")
    args = parser.parse_args()

    if args.shared_exporters:
        bootstrap_shared_exporters()
        return

    if not read_secret("monitoring", "grafana-admin"):
        create_secret("monitoring", "grafana-admin", {
            "admin-user": "admin",
            "admin-password": secrets.token_urlsafe(32),
        })

    push_password = registry_password("zot-publisher", "lab-push")
    pull_password = registry_password("zot-pull", "lab-pull")
    if not read_secret("registry", "zot-htpasswd"):
        entries = [
            htpasswd_entry(username, password)
            for username, password in [("lab-push", push_password), ("lab-pull", pull_password)]
        ]
        create_secret("registry", "zot-htpasswd", {"htpasswd": "\n".join(entries) + "\n"})
    if args.zot_admin:
        add_zot_admin()


if __name__ == "__main__":
    main()
