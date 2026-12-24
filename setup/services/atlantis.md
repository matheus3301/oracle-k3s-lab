# Atlantis

Atlantis runs as one ARM64 pod. Its 2 GiB local-path claim stores working directories and PR locks. The release requests 100m CPU and 384 MiB of memory, with limits of 1 CPU and 1.5 GiB.

## Terraform state

The Oracle K3s Lab root in `terraform/` uses database `atlantis` and schema `oracle_k3s_lab` on Coolify `shared-postgres`. Supply `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD`, and `PGSSLMODE` from private workstation configuration. The existing service uses Tailscale transport and runs PostgreSQL with TLS disabled, so this deployment uses `PGSSLMODE=disable`. The canonical state is in PostgreSQL. For a checkout with prior backend metadata, switch with `terraform init -reconfigure` after saving the old local state privately. Regenerate saved plans from before the backend migration. [Terraform PostgreSQL backend](https://developer.hashicorp.com/terraform/language/backend/pg)

Reuse the database for stacks in the same trust boundary. Give every independent Terraform root its own `schema_name`. Each schema contains a `states` table with one row per Terraform workspace, including the `default` workspace used here. By default Terraform creates its backend objects during initialization. If an administrator restricts schema creation, provision the schema and grants before initializing that stack. Use a dedicated database or scoped roles for stronger isolation. Terraform's PostgreSQL advisory locks protect concurrent operations on the same state.

Atlantis reads each project's Terraform backend. One Atlantis installation can run projects backed by PostgreSQL or S3. For an S3-backed stack, configure the bucket, a unique key, and locking for that stack. [Terraform S3 backend](https://developer.hashicorp.com/terraform/language/backend/s3)

## Activate the GitHub App

Install the private GitHub App `Atlantis Matheus` on `matheus3301/oracle-k3s-lab` and `matheus3301/infra`. Configure the public repository webhook at `https://atlantis-events.javazap.dev/events` with issue comment and pull request events. The private repository uses its own signed webhook and isolated runner. The gateway serves only `POST /events`, and Atlantis validates every webhook signature. Store the PEM, webhook secret, App ID, and slug in the `atlantis-unified-github-app` Secret as `key.pem`, `github_secret`, `ATLANTIS_GH_APP_ID`, and `ATLANTIS_GH_APP_SLUG`. The `atlantis-ui` Secret holds the UI password in `web_password`. [GitHub App setup](https://www.runatlantis.io/docs/access-credentials#github-app)

Deploy after the App has been installed in GitHub and both Secrets exist.

```sh
kubectl --context k3s-lab-01 apply --server-side -f kubernetes/manifests/atlantis
helmfile -f kubernetes/helmfile.yaml -l name=atlantis diff
helmfile -f kubernetes/helmfile.yaml -l name=atlantis apply
kubectl --context k3s-lab-01 -n atlantis rollout status statefulset/atlantis
```

Comment `atlantis help` on a pull request to verify webhook delivery and the App's ability to reply. The repository owner can run `atlantis plan -p oracle-k3s-lab` from an owner-authored same-repository PR targeting `main`. GitHub shows the plan check. Atlantis suppresses plan details in public comments. Automatic plans, fork PRs, and repository-defined workflows are disabled. The plan identity has read-only access to OCI and to the Oracle Terraform state. [Atlantis security](https://www.runatlantis.io/docs/security)

The workstation administers the runner identity from `bootstrap/atlantis-oci`. Its Terraform state uses the separate `oracle_atlantis_iam` schema. The server reads `atlantis-oracle-oci`, `atlantis-oracle-inputs`, and `atlantis-oracle-postgres` in namespace `atlantis`. Keep the OCI signing key, Terraform inputs, and PostgreSQL login in those Secrets. The login can use advisory locks and read the lab state table. It has no access to the IAM bootstrap state. Run applies with the established workstation identity.

To open the UI, run `kubectl --context k3s-lab-01 -n atlantis port-forward statefulset/atlantis 4141:4141` and visit `http://127.0.0.1:4141`. Sign in as `atlantis` with the UI Secret. The local health endpoint is `/healthz`.
