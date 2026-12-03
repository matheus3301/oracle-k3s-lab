# Helm releases

Install each chart with its release-specific `values.yaml`. Run the commands from the repository root.

## Istio ambient

The lab uses Istio `1.32.1`. The four Helm releases install the Istio CRDs, `istiod`, the chained CNI agent, and the ztunnel node proxy. K3s provides the Gateway API CRDs. Ingress gateways and waypoints can be created as individual labs require them. [Istio ambient Helm installation](https://istio.io/latest/docs/ambient/install/helm/)

Extract the official Istio release archive for your workstation and set `charts` to its chart directory. [Istio 1.32.1 release](https://github.com/istio/istio/releases/tag/1.32.1)

```sh
charts=/path/to/istio-1.32.1/manifests/charts

kubectl --context k3s-lab-01 apply -f kubernetes/manifests/istio-system/istio-system-Namespace.yaml

install_chart() {
  helm --kube-context k3s-lab-01 upgrade --install --namespace istio-system --wait --timeout 4m \
    --values "kubernetes/helm/$1/values.yaml" "$@"
}

install_chart istio-base "$charts/base"
install_chart istiod "$charts/istio-control/istio-discovery"
install_chart istio-cni "$charts/istio-cni"
install_chart ztunnel "$charts/ztunnel"

helm --kube-context k3s-lab-01 list --namespace istio-system
kubectl --context k3s-lab-01 --namespace istio-system get deployments,daemonsets,pods
```

The K3s platform setting points the Istio CNI agent at the CNI directories used by K3s. To enroll an application, add `istio.io/dataplane-mode=ambient` to its namespace manifest. [K3s platform prerequisites](https://istio.io/latest/docs/ambient/install/platform-prerequisites/#k3s) · [Add workloads to the mesh](https://istio.io/latest/docs/ambient/usage/add-workloads/)

## cert-manager

The `cert-manager` release installs cert-manager `v1.21.3` with its CRDs and Gateway API support. K3s already provides the Gateway API CRDs. The published support matrix for cert-manager 1.21 covers Kubernetes 1.33 through 1.36. [Supported releases](https://cert-manager.io/docs/releases/) · [Gateway API integration](https://cert-manager.io/docs/usage/gateway/)

```sh
helm --kube-context k3s-lab-01 upgrade --install cert-manager oci://quay.io/jetstack/charts/cert-manager \
  --version v1.21.3 --namespace cert-manager --create-namespace \
  --values kubernetes/helm/cert-manager/values.yaml --wait --timeout 5m
```

## External Secrets Operator

The `external-secrets` release pins chart `2.15.0` and installs its Bitwarden SDK Server dependency. Install cert-manager first, then follow the [Bitwarden bootstrap runbook](../../setup/external-secrets/).

## ExternalDNS

The lab uses chart `1.24.0` with ExternalDNS `0.24.0`. It reads `HTTPRoute` objects labeled `k3s-lab-dns: public` and publishes DNS records under `javazap.dev`. A TXT registry records ownership, and the `upsert-only` policy retains records when routes are removed. Each Gateway's `external-dns.kubernetes.io/target` annotation supplies its OCI NLB address, including the private VIP for the DNS-only Hello Private record. [Gateway API sources](https://kubernetes-sigs.github.io/external-dns/latest/docs/sources/gateway-api/) · [Cloudflare provider](https://kubernetes-sigs.github.io/external-dns/latest/docs/tutorials/cloudflare/)

Sync the `cloudflare-dns-token` Secret using the [Bitwarden runbook](../../setup/external-secrets/) and set `CLOUDFLARE_ZONE_ID` to the `javazap.dev` zone ID from the Cloudflare dashboard. Then install the pinned chart.

```sh
: "${CLOUDFLARE_ZONE_ID:?Set the javazap.dev Cloudflare zone ID}"
chart_dir=$(mktemp -d)
chart="$chart_dir/external-dns-1.24.0.tgz"
curl -fsSL -o "$chart" https://github.com/kubernetes-sigs/external-dns/releases/download/external-dns-helm-chart-1.24.0/external-dns-1.24.0.tgz

helm --kube-context k3s-lab-01 upgrade --install external-dns "$chart" \
  --namespace external-dns --values kubernetes/helm/external-dns/values.yaml \
  --set-string "extraArgs.zone-id-filter=$CLOUDFLARE_ZONE_ID" --wait --timeout 4m
```
