# Kubernetes

Place each namespaced manifest in `manifests/<namespace>/` using its `metadata.namespace`. Store a `Namespace` manifest in the directory for the namespace it creates. Store a `ClusterIssuer` in the directory for the cert-manager namespace that holds its account and solver Secrets. Keep one resource per file.

Name each file `<metadata.name>-<kind>.yaml`. Copy the `kind` field exactly, including its capitalization. Examples include `Deployment`, `ConfigMap`, and `PersistentVolumeClaim`.

Review CPU and memory requests and limits for every workload container, including init containers, before applying. Check live usage after rollout and adjust the requests against the observed workload.

```text
kubernetes/
  helmfile.yaml
  external-dns.values.yaml.gotmpl
  manifests/
    hello-public/
      hello-public-Deployment.yaml
    istio-system/
      istio-system-Namespace.yaml
```

## Helm releases

The [Helmfile](helmfile.yaml) pins the chart versions, sets the release values, and orders dependencies. It uses the `k3s-lab-01` context. Helmfile matches the existing releases by name and namespace. Install [Helmfile](https://helmfile.readthedocs.io/en/stable/#installation) and its [Helm Diff plugin](https://github.com/databus23/helm-diff#install) on your workstation.

For a fresh cluster, confirm the K3s Gateway API CRDs are ready and apply the Istio namespace manifest. Complete the [Bitwarden bootstrap](../setup/external-secrets/), [prepare the metrics and registry namespaces and credentials](../setup/services/#prepare-namespaces-and-credentials), and create the [Atlantis bootstrap resources](../setup/services/atlantis.md#start-the-bootstrap-release) before applying all releases.

```sh
kubectl --context k3s-lab-01 wait --for=condition=Established crd/httproutes.gateway.networking.k8s.io --timeout=120s
kubectl --context k3s-lab-01 apply -f kubernetes/manifests/istio-system/istio-system-Namespace.yaml
```

For routine changes on the bootstrapped cluster, export `CLOUDFLARE_ZONE_ID` with the `javazap.dev` zone ID. Run these commands from the repository root.

```sh
helmfile -f kubernetes/helmfile.yaml diff
helmfile -f kubernetes/helmfile.yaml apply
```

The [services runbook](../setup/services/) covers VictoriaMetrics Single, Grafana, and Zot. Follow the [shared data services runbook](../setup/services/shared-data.md) to provision PostgreSQL and Redis, and complete the [Securo prerequisites](../setup/services/securo.md) before applying its release.

The [Atlantis runbook](../setup/services/atlantis.md) covers bootstrap for the Terraform PR runner.

### Istio ambient

The releases install the Istio CRDs, `istiod`, the CNI agent configured for K3s, and ztunnel in that order. Gateways and waypoints can be applied as individual labs require them. [Istio ambient Helm installation](https://istio.io/latest/docs/ambient/install/helm/) · [K3s platform prerequisites](https://istio.io/latest/docs/ambient/install/platform-prerequisites/#k3s)

### cert-manager

The release enables the cert-manager CRDs and Gateway API integration. The published support matrix for cert-manager 1.21 covers Kubernetes 1.33 through 1.36. [Supported releases](https://cert-manager.io/docs/releases/) · [Gateway API integration](https://cert-manager.io/docs/usage/gateway/)

### ExternalDNS

ExternalDNS reads HTTPRoutes labeled `k3s-lab-dns: public` and uses the target annotation on each Gateway to publish its NLB address in Cloudflare. It tracks record ownership in TXT records and uses the `upsert-only` policy. The [values template](external-dns.values.yaml.gotmpl) reads the Cloudflare zone ID from the environment and references the token Secret synced by External Secrets Operator. [Gateway API sources](https://kubernetes-sigs.github.io/external-dns/latest/docs/sources/gateway-api/) · [Cloudflare provider](https://kubernetes-sigs.github.io/external-dns/latest/docs/tutorials/cloudflare/)

## Cluster defaults

Flannel provides pod networking. Istio ambient chains its CNI agent onto Flannel and enrolls workloads in namespaces labeled `istio.io/dataplane-mode=ambient`. [Add workloads to the mesh](https://istio.io/latest/docs/ambient/usage/add-workloads/)

The default StorageClass is `local-path`. It stores PVC data on the VM boot filesystem in `/var/lib/rancher/k3s/storage`. Each volume is tied to its node, and the `Delete` reclaim policy removes the managed data when its claim is deleted. [K3s volumes and storage](https://docs.k3s.io/add-ons/storage)
