# Securo

Securo runs in the `securo` namespace at `https://securo.javazap.dev/`. The upstream chart routes `/api` to FastAPI and `/` to the frontend through the private Istio Gateway. The HTTP redirect route publishes the gateway's private VIP through ExternalDNS as a DNS-only record. Clients reach the VIP over Tailscale.

| Dependency | Configuration |
| --- | --- |
| PostgreSQL | `securo` on `shared-postgresql.shared.svc.cluster.local:5432`, owned by `securo_app`. The administrator installs `pgcrypto` and `vector` 1.0.0 in that database. `securo-runtime-local` supplies the application URL. |
| Redis | `shared-redis-master.shared.svc.cluster.local:6379`. The `securo_app` ACL permits Securo's application keys and the native Celery/Kombu keys and channels. `securo-redis-local` supplies the application and Celery URLs. |
| Attachments | Garage bucket `securo-attachments`, path-style S3, region `garage`. Its access key has read and write on that one bucket. The existing S3 HTTP endpoint is reached over Tailscale. |
| Pluggy | External Secrets Operator syncs `securo-pluggy-client-id` and `securo-pluggy-client-secret` from the `oracle-k3s-lab` Bitwarden Secrets Manager project into the `securo-pluggy` Secret. Celery polls hourly once a connection is configured. The webhook is disabled. |

Securo's existing `securo_app` logins predate the `<app>-app` convention in the shared services runbook. Keep their connection Secrets and Redis ACL aligned when rotating or migrating them.

## Off-cluster recovery

The [shared data services](shared-data.md) run next to the application. The nightly backup sends an independently verified logical archive to `securo_backup` on the Hetzner VPS running Coolify. The original `securo` database and Redis keys on that VPS are a point-in-time fallback. Reconcile writes made on the in-cluster services before switching the application back to the old `securo-runtime` and `securo-redis` Secrets.

### Historical Coolify PostgreSQL image preparation

The Coolify resource was migrated from `postgres:18.6` to `pgvector/pgvector:pg18-trixie@sha256:63e9cea029fb69c2afb405eadc3e39e40d0619028d7745d203c04fd3352d3f2d` on the existing data volume. The image ships PostgreSQL 18.7 and pgvector 1.0.0 on Debian trixie with `PGDATA=/var/lib/postgresql/18/docker`. The `vector` extension files must be present on the server even with Securo's AI features disabled.

1. Schedule the shared database restart. Record the effective Coolify image, original digest, volume identity and target, and health of existing clients. Capture a protected logical backup including globals and a recoverable volume snapshot or cold copy. Verify a restore in isolation.
2. Change the image on the existing Coolify resource and redeploy it with the same volume and PostgreSQL configuration. Check the original databases, roles, app connectivity, and the availability of `vector`. Review the 18.7 release notes for any required index maintenance, and take a new full backup if using incremental PostgreSQL backups.
3. If the new image fails validation, stop it and restore the original image and pre-change volume before reopening traffic. Keep clients paused through the validation window so restoring the snapshot preserves the expected data.
4. Once shared clients are healthy, run `CREATE EXTENSION IF NOT EXISTS vector` in the `securo` database as the database administrator. The `securo_app` login and its database are already provisioned, and `DATABASE_URL` is in the `securo-runtime` Secret alongside the two Garage keys. Recheck login as `securo_app` and verify its access is limited to its own database before starting the chart.

## Deploy and verify

Complete the [shared data setup](shared-data.md) and [Bitwarden store bootstrap](../external-secrets/), then create the two Pluggy items in that project. Apply the namespace label that grants the application access to the shared data Services. Provision the PostgreSQL database and Redis ACL separately, and create `securo-runtime-local` and `securo-redis-local` in the application namespace. The Redis Secret supplies `REDIS_URL`, `CELERY_BROKER_URL`, and `CELERY_RESULT_BACKEND`. Allow at least 50m CPU of scheduling headroom for the migration Job on the single node. Check the frontend, backend, worker, scheduler and MCP server before applying the DNS route.

```sh
kube() { kubectl --context k3s-lab-01 "$@"; }
kube apply --server-side -f kubernetes/manifests/securo/securo-Namespace.yaml
kube apply --server-side -f kubernetes/manifests/securo/securo-pluggy-ExternalSecret.yaml
kube -n securo wait --for=condition=Ready externalsecret/securo-pluggy --timeout=120s
kube -n securo get secret securo-runtime-local securo-pluggy securo-redis-local
helmfile -f kubernetes/helmfile.yaml --selector name=securo apply
kube -n securo get jobs,pods,httproutes
kube apply --server-side -f kubernetes/manifests/securo/securo-redirect-HTTPRoute.yaml
curl --fail --silent --show-error https://securo.javazap.dev/api/health
```

Confirm that both HTTPRoutes are accepted on the private gateway and that the hostname resolves to its private VIP. Finish initial administrator setup in Securo from the tailnet, then connect Pluggy through its widget. General registration is disabled. Check attachment upload and download and verify the provider is available before attempting a bank sync.

After rotating the Pluggy items in Bitwarden, wait for ESO to sync the updated Secret and restart the Securo backend, worker, and scheduler so they reload their environment.

The in-cluster Redis ACL is saved on its persistent volume. Before changing Redis endpoints, stop application writes and review the Celery queue. Preserve application key scopes and absolute expirations when copying state.

## External MCP access

The chart serves Streamable HTTP at `https://securo.javazap.dev/mcp` through the private Istio Gateway. Keep the signing key in `securo-runtime-local` as `AGENTS_MCP_JWT_SECRET` so the backend and MCP server share it. Securo issues external Bearer tokens for the active workspace under **Agents → Connections → External MCP access**. Tokens created with these values expire after 14 days. The Codex client uses the same Tailnet route.

[Upstream chart](https://artifacthub.io/packages/helm/securo/securo) · [Securo Pluggy setup](https://docs.usesecuro.com/docs/features/bank-sync/pluggy) · [PostgreSQL 18.7 release notes](https://www.postgresql.org/docs/release/18.7/)
