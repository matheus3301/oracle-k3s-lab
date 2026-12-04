"""Bootstrap Grafana and Zot credentials on the lab cluster."""

import argparse
import base64
import getpass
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zot-admin", action="store_true", help="Add the personal Zot admin login")
    args = parser.parse_args()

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
