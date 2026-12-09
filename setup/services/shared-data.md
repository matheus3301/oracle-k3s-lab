# Shared data services

The `shared` namespace holds independent Bitnami Helm releases for PostgreSQL and Redis. Each release runs one StatefulSet with a retained local-path volume. The database Services are internal ClusterIP Services. Label client namespaces `k3s-lab-shared-data-client=true` only after provisioning application credentials. In the shared namespace, administrative backup pods use the `k3s-lab-data-access=shared` pod label.

| Service | Address | Administration Secret in `shared` |
| --- | --- | --- |
| PostgreSQL 18.7 with pgvector 1.0.0 | `shared-postgresql.shared.svc.cluster.local:5432` | `shared-postgresql-auth`, key `postgres-password`, login `postgres` |
| Redis 8.10 | `shared-redis-master.shared.svc.cluster.local:6379` | `shared-redis-auth`, key `redis-password`, login `default` |

Create the administrator Secrets before running Helmfile. Keep the passwords in your secret store. Apply the `shared` namespace, StorageClass and ingress NetworkPolicy manifests. The PostgreSQL chart uses the pinned upstream pgvector image and explicitly maps its entrypoint, data directory, security context and probes. Redis saves its ACL file and AOF on the persistent volume.

```sh
helmfile -f kubernetes/helmfile.yaml --selector namespace=shared apply
kubectl -n shared rollout status statefulset/shared-postgresql
kubectl -n shared rollout status statefulset/shared-redis-master
```

## Application onboarding

- Use a stable lowercase application slug with letters, digits, and hyphens. Provision a distinct PostgreSQL database named `<app>` and a distinct login named `<app>-app`. Use the same login naming convention in Redis, with a different password for each service. Quote names that contain hyphens in SQL.
- Provision databases, logins, extensions, and ACLs explicitly for each application. The Helm releases only bootstrap the shared services and administrator credentials. Restrict access to those credentials to cluster operators. Generate a separate password for each login, store it in the secret manager, and inject it into the application namespace. Use [External Secrets](../external-secrets/) where configured. Keep passwords out of values files, shell history, Deployment manifests, and logs. Coordinate rotation with the application rollout and verify that it reconnects with the new credential.
- Use the internal Service DNS names. Add the client namespace label only for approved applications. Keep PostgreSQL and Redis off public Gateways, LoadBalancers, and NodePorts. Revoke a departing application's credentials and remove its network access when it is no longer needed.

## PostgreSQL isolation and limits

- One database per application in the shared instance. The `<app>-app` login can own its database when the application needs to run migrations. It has no cluster administrator privileges: no superuser, database creation, role creation, replication, bypass of row-level security, or membership in broad roles such as `pg_read_all_data`. For applications that can separate migrations, use a separate migration owner and give the runtime login only the schema, table, sequence, and function privileges it needs.
- Revoke `PUBLIC` access to each application database before opening it for connections. Review the default `postgres` and template database privileges, schema grants, and default privileges for future objects. Verify that the application login can use its own database and is denied access to other application databases and the administrator database. An administrator installs any extensions that require elevated privileges.
- Set an explicit `CONNECTION LIMIT` per login. Start with 20 for a small workload and budget against the sum of pools and overflow across replicas, workers, and jobs. Leave capacity for backups, migrations, and administration. Set client connection and query timeouts, and use a database-scoped idle-in-transaction timeout. Review longer timeouts separately for migrations and backup jobs.

Example provisioning from the administrative database as `postgres`. Set the password interactively with `\password` so it stays out of the SQL file and history.

```sql
CREATE ROLE "example-app" LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE
  NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 20;
\password example-app
CREATE DATABASE "example" OWNER "example-app" ALLOW_CONNECTIONS false;
REVOKE ALL ON DATABASE "example" FROM PUBLIC;
GRANT CONNECT ON DATABASE "example" TO "example-app";
ALTER ROLE "example-app" IN DATABASE "example"
  SET idle_in_transaction_session_timeout = '60s';
ALTER DATABASE "example" ALLOW_CONNECTIONS true;
```

On a fresh instance, close `PUBLIC` access to `postgres` and `template1` after checking existing client grants. On a running shared instance, audit the database ACLs before changing them. Verify isolation by trying to connect with the new login to its database and at least one other database. Monitor connection use, long transactions, slow queries, and storage. [PostgreSQL role options](https://www.postgresql.org/docs/18/sql-createrole.html) · [PostgreSQL privileges](https://www.postgresql.org/docs/18/ddl-priv.html)

## Redis isolation and limits

- Use a separate `<app>-app` ACL login. Reserve `~<app>:*` keys and `&<app>:*` Pub/Sub channels for that application. Redis logical database numbers share instance resources and do not enforce tenant isolation. Configure library-generated cache, queue, result, lock, and channel names with the same prefix. Document any required compatibility prefixes and reserve them for one application.
- Start at `-@all` and allow only the commands and subcommands the client uses. Keep administration and dangerous operations such as `ACL`, `CONFIG`, `FLUSHALL`, `FLUSHDB`, and `SHUTDOWN` restricted to operators. Keep key-enumeration commands such as `SCAN`, `KEYS`, and `RANDOMKEY` restricted to operators because they can expose other applications' key names. Avoid `+@all`, broad key patterns, and shared application passwords. Validate an allowed key, a denied key in another key prefix, an allowed or denied channel when applicable, and denial of an administrative command using `ACL DRYRUN` or the application login. Save the ACL with `ACL SAVE` and verify it persists across restarts.
- Budget a bounded Redis client pool per process, including replicas, workers, and blocking consumers. `maxclients` applies to the instance. Redis ACLs do not enforce a per-user connection limit or per-application memory quota. Monitor clients, memory, key growth, and command latency. Use expirations for disposable keys, bound queue growth, and use dedicated instances when a workload needs hard resource isolation or a different eviction or durability policy.

[Redis ACL rules and persistence](https://redis.io/docs/latest/operate/oss_and_stack/management/security/acl/) · [Redis client limits](https://redis.io/docs/latest/develop/reference/clients/)

## PostgreSQL backup

The `shared-postgresql-backup` CronJob runs every day at 03:00 America/Fortaleza. It takes a custom-format logical dump of the database configured in the `shared-postgresql-backup` Secret, checks that `pg_restore` can read the archive, and copies it to `backups.postgresql_snapshots` in the configured off-cluster PostgreSQL database. The receiver verifies SHA-256 before accepting the row. Each run appends an archive, with no automatic pruning.

Provision a dedicated source login with read access to the database and the destination login with insert access to the archive table. Store connection details in the backup Secret. Use the owner of the off-cluster database to retrieve an archive for restoration. Restore into a separate database, verify the extension versions and table data, then point the application to the restored database if needed. Monitor the age of the last successful backup and review remote storage growth. Add each application database to the backup plan explicitly.

The persistent volumes are tied to the K3s node. Protect the administrator and application credentials separately from the data volumes, and test restoring the external archives periodically.
