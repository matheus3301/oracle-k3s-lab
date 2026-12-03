# Kubernetes

Place each namespaced manifest in `manifests/<namespace>/` using its `metadata.namespace`. Store a `Namespace` manifest in the directory for the namespace it creates. Store a `ClusterIssuer` in the directory for the cert-manager namespace that holds its account and solver Secrets. Keep one resource per file.

Name each file `<metadata.name>-<kind>.yaml`. Copy the `kind` field exactly, including its capitalization. Examples include `Deployment`, `ConfigMap`, and `PersistentVolumeClaim`.

Store Helm overrides in `helm/<release>/values.yaml`. Use `{}` for releases that use chart defaults. The [Helm install instructions](helm/) pin the chart versions.

```text
kubernetes/
  manifests/
    hello-world/
      hello-world-Deployment.yaml
    istio-system/
      istio-system-Namespace.yaml
  helm/
    cert-manager/
      values.yaml
```

## Cluster defaults

Flannel provides pod networking. Istio ambient chains its CNI agent onto Flannel and enrolls workloads in namespaces labeled `istio.io/dataplane-mode=ambient`. [Istio install instructions](helm/#istio-ambient)

The default StorageClass is `local-path`. It stores PVC data on the VM boot filesystem in `/var/lib/rancher/k3s/storage`. Each volume is tied to its node, and the `Delete` reclaim policy removes the managed data when its claim is deleted. [K3s volumes and storage](https://docs.k3s.io/add-ons/storage)
