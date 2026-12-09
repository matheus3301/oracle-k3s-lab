# Securo

Securo runs in the `securo` namespace at `https://securo.javazap.dev/`. The upstream chart routes `/api` to FastAPI and `/` to the frontend through the private Istio Gateway. The HTTP redirect route publishes the gateway's private VIP through ExternalDNS as a DNS-only record. Clients reach the VIP over Tailscale.

| Dependency | Configuration |
| --- | --- |
| PostgreSQL | `securo` database on shared PostgreSQL 18 via Tailscale, owned by the dedicated `securo_app` login. Install `vector` in that database as the database administrator before running the chart. |
| Redis | Chart-managed instance with a persistent volume. Ingress is restricted to Securo pods in the same namespace. Celery uses it for jobs and scheduled syncs. |
| Attachments | Garage bucket `securo-attachments`, path-style S3, region `garage`. Its access key has read and write on that one bucket. The existing S3 HTTP endpoint is reached over Tailscale. |
| Pluggy | `PLUGGY_CLIENT_ID` and `PLUGGY_CLIENT_SECRET` in the `securo-pluggy` Kubernetes Secret. Celery polls hourly once a connection is configured. The webhook is disabled. |

## Prepare the shared PostgreSQL image

The current Coolify resource runs `postgres:18.6` with Debian trixie and `PGDATA=/var/lib/postgresql/18/docker`. The `vector` extension files must be present on the server even with Securo's AI features disabled. The candidate is `pgvector/pgvector:pg18-trixie@sha256:63e9cea029fb69c2afb405eadc3e39e40d0619028d7745d203c04fd3352d3f2d`, which publishes PostgreSQL 18.7 for amd64 and arm64 and uses the same data directory. A disposable ARM64 rehearsal reused an 18.6 data directory and successfully migrated the Securo schema to revision `156` with pgvector 1.0.0.

1. Schedule the shared database restart. Record the effective Coolify image, original digest, volume identity and target, and health of existing clients. Capture a protected logical backup including globals and a recoverable volume snapshot or cold copy. Verify a restore in isolation.
2. Change the image on the existing Coolify resource and redeploy it with the same volume and PostgreSQL configuration. Check the original databases, roles, app connectivity, and the availability of `vector`. Review the 18.7 release notes for any required index maintenance, and take a new full backup if using incremental PostgreSQL backups.
3. If the new image fails validation, stop it and restore the original image and pre-change volume before reopening traffic. Keep clients paused through the validation window so restoring the snapshot preserves the expected data.
4. Once shared clients are healthy, run `CREATE EXTENSION IF NOT EXISTS vector` in the `securo` database as the database administrator. The `securo_app` login and its database are already provisioned, and `DATABASE_URL` is in the `securo-runtime` Secret alongside the two Garage keys. Recheck login as `securo_app` and verify its access is limited to its own database before starting the chart.

## Deploy and verify

Apply the namespace and Redis policy and confirm both Kubernetes Secrets are ready. Run the chart's migration job and check the frontend, backend, worker and scheduler before applying the DNS route.

```sh
kube() { kubectl --context k3s-lab-01 "$@"; }
kube apply --server-side -f kubernetes/manifests/securo/securo-Namespace.yaml \
  -f kubernetes/manifests/securo/securo-data-NetworkPolicy.yaml
kube -n securo get secret securo-runtime securo-pluggy
helmfile -f kubernetes/helmfile.yaml --selector name=securo apply
kube -n securo get jobs,pods,httproutes
kube apply --server-side -f kubernetes/manifests/securo/securo-redirect-HTTPRoute.yaml
curl --fail --silent --show-error https://securo.javazap.dev/api/health
```

Confirm that both HTTPRoutes are accepted on the private gateway and that the hostname resolves to its private VIP. Finish initial administrator setup in Securo from the tailnet, then connect Pluggy through its widget. General registration is disabled. Check attachment upload and download and verify the provider is available before attempting a bank sync.

[Upstream chart](https://artifacthub.io/packages/helm/securo/securo) · [Securo Pluggy setup](https://docs.usesecuro.com/docs/features/bank-sync/pluggy) · [PostgreSQL 18.7 release notes](https://www.postgresql.org/docs/release/18.7/)
