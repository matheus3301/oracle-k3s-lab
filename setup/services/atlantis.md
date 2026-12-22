# Atlantis

Atlantis runs as one ARM64 pod. A 2 GiB local-path claim stores its working directories and PR locks. Terraform state lives in PostgreSQL and uses PostgreSQL advisory locks. The release requests 50m CPU and 256 MiB of memory, with limits of 750m CPU and 1 GiB.

## PostgreSQL

| Stack | Database and schema | Role and execution |
| --- | --- | --- |
| OCI infrastructure | `atlantis.oracle_k3s_lab` | `atlantis_app` from the workstation |
| Public PR pilot | `atlantis_pilot.oracle_k3s_pilot` | `atlantis_pilot_app` from the Atlantis pod |

Both databases belong to the Coolify `shared-postgres` service. Each role may connect only to its own database and has no administrative privileges. Provide `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD`, and `PGSSLMODE` through private configuration. The current host uses a Tailscale connection and PostgreSQL has TLS disabled, so set `PGSSLMODE=disable` for this deployment. Deploy the pilot connection settings in the `atlantis-pilot-postgres` Kubernetes Secret. Keep OCI and authoritative database credentials on the trusted workstation. [Terraform PostgreSQL backend](https://developer.hashicorp.com/terraform/language/backend/pg)

For an existing checkout, preserve the local state as a protected recovery snapshot before switching. Initialize the revised backend in a clean checkout or use `terraform init -reconfigure` if the checkout has prior backend metadata. The production migration already ran. Check the current backend with `terraform state list` before planning. Terraform assigned a new lineage and restarted the destination serial during the migration. Regenerate any saved plans after switching.

## Deploy the public pilot

Apply the namespace, NetworkPolicy, and HTTPRoute. The workload can reach CoreDNS, public HTTPS, and the shared PostgreSQL endpoint over the tailnet. It runs without a Kubernetes service account token. Set the current database IP in the NetworkPolicy if the tailnet address changes.

```sh
kubectl --context k3s-lab-01 apply --server-side -f kubernetes/manifests/atlantis
helmfile -f kubernetes/helmfile.yaml -l name=atlantis diff
helmfile -f kubernetes/helmfile.yaml -l name=atlantis apply
kubectl --context k3s-lab-01 -n atlantis rollout status statefulset/atlantis
```

Register a private GitHub App and install it only on `matheus3301/oracle-k3s-lab`. Configure its webhook at `https://atlantis-events.javazap.dev/events`. The public gateway accepts only `POST /events`, and Atlantis validates the webhook signature. The GitHub App Secret provides the private key, webhook secret, and App ID. Store the UI password in the `web_password` key of the `atlantis-bootstrap` Secret. [GitHub App setup](https://www.runatlantis.io/docs/access-credentials#github-app) · [Atlantis security](https://www.runatlantis.io/docs/security)

On a same-repository PR, comment `atlantis plan -p atlantis-pilot`. The expected proof is one planned `terraform_data.pilot` resource. Automatic plans and fork PRs are disabled. The pilot accepts plan and version commands and has no cloud credentials. Its database role cannot read the OCI state.

The UI is available through `kubectl --context k3s-lab-01 -n atlantis port-forward statefulset/atlantis 4141:4141`. Open `http://127.0.0.1:4141` and sign in as `atlantis` using the UI Secret. The local unauthenticated health endpoint is `/healthz`.

Use an isolated runner and private repository for future stacks that need cloud credentials. Review repository protections and use a separate database role per trust boundary before enabling apply.

## Back up and recover the OCI state

The [Garage backup service](atlantis-backup/) streams a PostgreSQL custom-format dump through CMS encryption and uploads the ciphertext to `s3://atlantis-state-backups/postgres/atlantis/` daily at 06:30 UTC. The VPS service uses the public recipient certificate and a Garage key scoped to this bucket. Keep the decryption key in protected storage outside the VPS. PostgreSQL and Garage share the same VPS. Recovery from VPS loss requires a separate copy of the ciphertext.

Use `systemctl start atlantis-state-backup.service` on the VPS to take a fresh snapshot, and use `journalctl -u atlantis-state-backup.service` to find its object key. Download the encrypted object with the scoped Garage credentials. Decrypt and verify it with `openssl cms -decrypt -inform DER -binary -recip <recipient-certificate> -inkey <recovery-key>`. Restore the resulting dump into a dedicated temporary database with `pg_restore --exit-on-error --no-owner --no-privileges --dbname=<restore-db>` before considering recovery on the active backend. Confirm the resource and output counts and preserve a snapshot of the active state before a production restore.
