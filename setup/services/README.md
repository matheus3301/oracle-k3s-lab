# Metrics and registry

VictoriaMetrics Single scrapes the API server, kubelet cAdvisor metrics, and advertised Pod and Service endpoints every 30 seconds and retains data for two days. Grafana provisions the `K3s Lab Overview` dashboard and a Prometheus-compatible data source backed by VictoriaMetrics. Grafana and Zot use the private Istio Gateway and DNS-only records. Connect to Tailscale and accept the private VIP subnet route to open either URL.

| Service | Access | PVC request |
| --- | --- | --- |
| VictoriaMetrics | `http://victoria-metrics.monitoring.svc:8428` | 5 GiB |
| Grafana | `https://grafana.javazap.dev/` | 1 GiB |
| Zot | `https://registry.javazap.dev/` | 8 GiB |

The `local-path` volumes share the VM boot filesystem. The PVC requests describe allocation and the filesystem provides the available capacity.

## Prepare namespaces and credentials

Run from the repository root. The credential bootstrap uses Python 3 and Apache `htpasswd`. It creates the Kubernetes Secrets once and reuses them on repeat runs.

```sh
kube() { kubectl --context k3s-lab-01 "$@"; }

kube apply -f kubernetes/manifests/monitoring/monitoring-Namespace.yaml \
  -f kubernetes/manifests/registry/registry-Namespace.yaml
kube apply --server-side -f kubernetes/manifests/monitoring/grafana-overview-ConfigMap.yaml \
  -f kubernetes/manifests/monitoring/grafana-kubernetes-ConfigMap.yaml \
  -f kubernetes/manifests/monitoring/grafana-istio-ConfigMap.yaml \
  -f kubernetes/manifests/monitoring/grafana-shared-postgres-ConfigMap.yaml \
  -f kubernetes/manifests/monitoring/grafana-shared-redis-ConfigMap.yaml
python3 setup/services/bootstrap-secrets.py
```

To enable the personal Zot `admin` login, generate and save a password in your personal Bitwarden vault for `https://registry.javazap.dev/`. Run `python3 setup/services/bootstrap-secrets.py --zot-admin` and enter the password at the prompt. Zot stores a bcrypt hash in `zot-htpasswd`. Running the command again preserves an existing `admin` entry.

## Deploy services and routes

Apply the metrics, exporter, Grafana, and Zot releases to a bootstrapped lab. Apply the routes once the private Istio Gateway, wildcard certificate, and ExternalDNS are ready.

```sh
helmfile -f kubernetes/helmfile.yaml -l name=victoria-metrics -l name=grafana \
  -l name=kube-state-metrics -l name=node-exporter -l name=zot apply
kube apply -f kubernetes/manifests/monitoring/grafana-https-HTTPRoute.yaml \
  -f kubernetes/manifests/registry/zot-https-HTTPRoute.yaml
```

## Advertise metrics

Put `prometheus.io/scrape: "true"` on a Service's metadata or the Pod template's metadata. The same key also works as a label. Set the optional annotations below when the workload uses a different path, scheme, or port name. For Services, `prometheus.io/port` refers to the numeric endpoint `targetPort`. VictoriaMetrics discovers each ready Service endpoint through EndpointSlices. Annotate either the Pod or its Service for the same endpoint to avoid duplicate collection.

```yaml
annotations:
  prometheus.io/scrape: "true"
  prometheus.io/port: "9090"
  prometheus.io/path: /metrics
  prometheus.io/scheme: http
```

The defaults are `http` and `/metrics`. If the port annotation is omitted, name the metrics port `metrics`, `http-metrics`, or `prometheus`. The VictoriaMetrics `/targets` endpoint shows the discovered targets and their scrape status. VictoriaMetrics Single uses Kubernetes service discovery directly. Scrape resources such as `VMServiceScrape` are part of the VictoriaMetrics Operator workflow. [VictoriaMetrics discovery](https://docs.victoriametrics.com/victoriametrics/sd_configs/#kubernetes_sd_configs) · [VMServiceScrape](https://docs.victoriametrics.com/operator/resources/vmservicescrape/)

## Shared PostgreSQL and Redis exporters

After the [shared data services](shared-data.md) are available, provision their exporter logins from an operator workstation. The bootstrap reuses the two password Secrets in `monitoring`. It gives the PostgreSQL login `pg_monitor` and access to the `postgres` database for instance-wide metrics, with a connection cap of three and a five-second statement timeout. The Redis ACL permits server information and latency commands and persists on the Redis volume. The exporter skips configuration and slow-log collection so the ACL can deny both as well as reads and writes on keys. [PostgreSQL exporter permissions](https://github.com/prometheus-community/postgres_exporter/blob/v0.21.1/docs/database-permissions.md) · [Redis exporter options](https://github.com/oliver006/redis_exporter/tree/v1.99.0)

```sh
python3 setup/services/bootstrap-secrets.py --shared-exporters
kube apply --server-side \
  -f kubernetes/manifests/monitoring/redis-exporter-ServiceAccount.yaml \
  -f kubernetes/manifests/monitoring/shared-exporter-metrics-NetworkPolicy.yaml \
  -f kubernetes/manifests/shared/shared-postgresql-monitoring-NetworkPolicy.yaml \
  -f kubernetes/manifests/shared/shared-redis-monitoring-NetworkPolicy.yaml
helmfile -f kubernetes/helmfile.yaml -l name=postgres-exporter -l name=redis-exporter apply
```

VictoriaMetrics discovers both ClusterIP Services by their scrape annotations. The NetworkPolicies grant each exporter access to its own database service and grant VictoriaMetrics access to the metrics endpoints. Check that the two targets are healthy and that `pg_up{job="postgres-exporter"}` and `redis_up{job="redis-exporter"}` both return 1. Use `pg_stat_database_numbackends{job="postgres-exporter"}` for connections by database. PostgreSQL 18 checkpoint activity comes from `pg_stat_checkpointer`.

## Dashboard sources

Grafana mounts the ConfigMaps from `kubernetes/manifests/monitoring/`. The Kubernetes dashboards cover cluster, namespaces, nodes, pods, API server, and CoreDNS. They are built from the community Kubernetes Views project at commit `a68e573596d8694c77325e25c1eb32c83a6d588e`. The seven Istio dashboards come from the Istio `1.32.1` sample bundle. The Wasm dashboard populates when workloads report Wasm extension metrics. The ConfigMaps select the VictoriaMetrics datasource, set lab defaults, and add stable UIDs where the source omits them. [Kubernetes dashboard source](https://github.com/dotdc/grafana-dashboards-kubernetes/tree/a68e573596d8694c77325e25c1eb32c83a6d588e) · [Istio dashboard source](https://github.com/istio/istio/blob/1.32.1/samples/addons/grafana.yaml) · [Dashboard license](dashboard-LICENSE.txt)

The shared data folders contain four community dashboards tailored to the metrics collected in this lab.

| Dashboard | Scope | Source |
| --- | --- | --- |
| PostgreSQL Overview | Availability, connections, transactions, I/O, and database size | Grafana 12485 and the size panel from 13494 |
| PostgreSQL Diagnostics | Server settings, long transactions, locks, temporary files, and checkpoints | Grafana 13494 |
| Redis Overview | Memory, CPU, clients, network, cache hits, key expiry, and eviction | Grafana 18345 and the memory panel from 25843 |
| Redis Command Performance | Most frequent and slowest commands, with current and historical views | Grafana 25843 |

Keep one dashboard per operational purpose. Check a proposed dashboard's queries against the existing views before adding it. Each dashboard links to its source and records its revision in the description. The lab versions use VictoriaMetrics and the exporter job labels. Checkpoint panels use the PostgreSQL 18 metrics. Grafana polls the two ConfigMaps and removes provisioned dashboards whose files were removed.

## Browse, publish, and pull images

Grafana opens the overview dashboard as an anonymous Viewer over the tailnet. For administration, select **Sign in** and use `admin`. On macOS, copy the initial password from the Kubernetes Secret and paste it into the login form.

```sh
kube -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' |
  base64 --decode | pbcopy
```

Select **Continue as guest** in the Zot UI to browse images under `labs/` over the tailnet. That repository prefix also allows anonymous pulls. Sign in as `admin` for interactive registry administration, including deleting artifacts. Use the `lab-push` service account for automated publishing and `lab-pull` for automated pulls. Use `linux/arm64` when building for the lab. Zot accepts OCI images and Docker schema 2 manifests. [Zot Docker compatibility](https://zotregistry.dev/v2.1.23/articles/docker/)

```sh
kube -n registry get secret zot-publisher -o jsonpath='{.data.\.dockerconfigjson}' |
  base64 --decode |
  jq -r '.auths["registry.javazap.dev"].auth' |
  base64 --decode |
  cut -d: -f2- |
  docker login registry.javazap.dev --username lab-push --password-stdin
```

Zot's `lab-pull` credential has read access. For images outside `labs/` or to practice authenticated pulls, set `exercise_namespace` to an existing exercise namespace, copy the `zot-pull` Secret there, and reference it under the Pod spec's `imagePullSecrets`. Use `registry.javazap.dev/labs/arm64-smoke:v1` for a pull test.

```sh
exercise_namespace=cka-lab
kube -n registry get secret zot-pull -o json |
  jq --arg ns "$exercise_namespace" '{apiVersion, kind, type, data, metadata: {name: .metadata.name, namespace: $ns}}' |
  kube apply --server-side -f -
```

## Resource budgets

| Container | CPU request / limit | Memory request / limit |
| --- | --- | --- |
| VictoriaMetrics | `150m` / `600m` | `256Mi` / `768Mi` |
| Grafana | `100m` / `400m` | `320Mi` / `512Mi` |
| Grafana volume permissions init | `10m` / `100m` | `16Mi` / `64Mi` |
| Zot | `50m` / `500m` | `128Mi` / `512Mi` |
| kube-state-metrics | `30m` / `200m` | `96Mi` / `256Mi` |
| node-exporter | `30m` / `150m` | `48Mi` / `96Mi` |
| postgres-exporter | `5m` / `100m` | `32Mi` / `96Mi` |
| redis-exporter | `5m` / `100m` | `32Mi` / `96Mi` |

Review CPU and memory requests and limits for every deployed container, including init containers, in `helmfile template` before applying. Check actual CPU and memory with `kubectl top pods --containers` after startup and under representative load.
