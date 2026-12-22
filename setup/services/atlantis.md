# Atlantis

The bootstrap release runs one Atlantis ARM64 pod. A 2 GiB local-path claim stores working directories and Atlantis locks. Terraform infrastructure state belongs in each project's configured remote backend. The pilot accepts version and plan commands, disables automatic plans and fork PRs, and uses Kubernetes port-forwarding for its UI.

## Start the bootstrap release

Apply the namespace and NetworkPolicy first. The policy permits CoreDNS and outbound HTTPS to public IPv4 addresses. The pod runs without a service-account token. The GitHub user and token use the dummy values from the official GitHub App setup flow. A random web UI password and webhook secret stay in Kubernetes. [GitHub App bootstrap](https://www.runatlantis.io/docs/access-credentials#github-app)

```sh
kube() { kubectl --context k3s-lab-01 "$@"; }
kube apply --server-side -f kubernetes/manifests/atlantis/atlantis-Namespace.yaml
kube apply --server-side -f kubernetes/manifests/atlantis/atlantis-bootstrap-NetworkPolicy.yaml

python3 - <<'PY'
import json
import secrets
import subprocess

kube = ["kubectl", "--context", "k3s-lab-01", "-n", "atlantis"]
name = "atlantis-bootstrap"
existing = subprocess.check_output(
    [*kube, "get", "secret", name, "--ignore-not-found", "-o", "name"], text=True
)
if not existing.strip():
    secret = {
        "apiVersion": "v1",
        "kind": "Secret",
        "metadata": {"name": name},
        "stringData": {
            "github_token": "fake",
            "github_secret": secrets.token_urlsafe(32),
            "web_password": secrets.token_urlsafe(32),
        },
    }
    subprocess.run([*kube, "create", "-f", "-"], input=json.dumps(secret), text=True, check=True)
PY

helmfile -f kubernetes/helmfile.yaml -l name=atlantis diff
helmfile -f kubernetes/helmfile.yaml -l name=atlantis apply
kube -n atlantis rollout status statefulset/atlantis
kube -n atlantis port-forward statefulset/atlantis 4141:4141
```

Open `http://127.0.0.1:4141` while the tunnel is running. The UI username is `atlantis` and the password is stored in the `web_password` key of the bootstrap Secret. Use `/healthz` for the unauthenticated health check over the same loopback port.

## Connect GitHub and a Terraform project

Install a dedicated GitHub App for selected repositories and replace the bootstrap VCS settings with its App ID and Secret references. Keep the UI private. GitHub.com needs a reachable HTTPS webhook endpoint. Route only `POST /events` to Atlantis and verify webhook signatures. Keep the public pilot free of cloud credentials. [Atlantis security](https://www.runatlantis.io/docs/security) · [Webhook setup](https://www.runatlantis.io/docs/configuring-webhooks)

Use a private repository for runs with cloud permissions and scope runner credentials by trust boundary. Set up a remote Terraform backend with locking per stack. The existing OCI root uses workstation-local state. Its first production run requires a reviewed state migration and a verified plan that recognizes the existing resources. Roll out apply permissions separately with server-controlled PR requirements. [Terraform state requirements](https://www.runatlantis.io/docs/requirements#terraform-state) · [Command requirements](https://www.runatlantis.io/docs/command-requirements)
