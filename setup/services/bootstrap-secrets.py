"""Create the Grafana and Zot credentials on the lab cluster once."""

import base64
import json
import secrets
import subprocess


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


def main():
    if not read_secret("monitoring", "grafana-admin"):
        create_secret("monitoring", "grafana-admin", {
            "admin-user": "admin",
            "admin-password": secrets.token_urlsafe(32),
        })

    push_password = registry_password("zot-publisher", "lab-push")
    pull_password = registry_password("zot-pull", "lab-pull")
    if not read_secret("registry", "zot-htpasswd"):
        entries = [
            subprocess.check_output(["htpasswd", "-niB", "-C", "10", username],
                                    input=password + "\n", text=True).strip()
            for username, password in [("lab-push", push_password), ("lab-pull", pull_password)]
        ]
        create_secret("registry", "zot-htpasswd", {"htpasswd": "\n".join(entries) + "\n"})


if __name__ == "__main__":
    main()
