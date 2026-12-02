# Istio ambient

The lab uses Istio `1.32.1`. The four Helm releases install the Istio CRDs, `istiod`, the chained CNI agent, and the ztunnel node proxy. K3s provides the Gateway API CRDs. Ingress gateways and waypoints can be created as individual labs require them. [Istio ambient Helm installation](https://istio.io/latest/docs/ambient/install/helm/)

Extract the official Istio release archive for your workstation, set `charts` to its chart directory, and run these commands from the repository root. [Istio 1.32.1 release](https://github.com/istio/istio/releases/tag/1.32.1)

```sh
charts=/path/to/istio-1.32.1/manifests/charts

kubectl --context k3s-lab-01 apply -f kubernetes/istio-system/istio-system-Namespace.yaml

install_chart() {
  helm --kube-context k3s-lab-01 upgrade --install --namespace istio-system --wait --timeout 4m "$@"
}

install_chart istio-base "$charts/base"
install_chart istiod "$charts/istio-control/istio-discovery" --set profile=ambient
install_chart istio-cni "$charts/istio-cni" --set profile=ambient --set global.platform=k3s
install_chart ztunnel "$charts/ztunnel"

helm --kube-context k3s-lab-01 list --namespace istio-system
kubectl --context k3s-lab-01 --namespace istio-system get deployments,daemonsets,pods
```

The K3s platform setting points the Istio CNI agent at the CNI directories used by K3s. To enroll an application, add `istio.io/dataplane-mode=ambient` to its namespace manifest. [K3s platform prerequisites](https://istio.io/latest/docs/ambient/install/platform-prerequisites/#k3s) · [Add workloads to the mesh](https://istio.io/latest/docs/ambient/usage/add-workloads/)
