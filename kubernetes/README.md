# Kubernetes manifests

Place each namespaced manifest in a directory whose name matches `metadata.namespace`. Store a `Namespace` manifest in the directory for the namespace it creates. Keep one resource per file.

Name each file `<metadata.name>-<kind>.yaml`. Copy the `kind` field exactly, including its capitalization. Examples include `Deployment`, `ConfigMap`, and `PersistentVolumeClaim`.

```text
kubernetes/
  default/
    web-Deployment.yaml
    web-Service.yaml
  istio-system/
    istio-system-Namespace.yaml
```

## Cluster defaults

Flannel provides pod networking. [Istio ambient](istio-system/) chains its CNI agent onto Flannel and enrolls workloads in namespaces labeled `istio.io/dataplane-mode=ambient`.

The default StorageClass is `local-path`. It stores PVC data on the VM boot filesystem in `/var/lib/rancher/k3s/storage`. Each volume is tied to its node, and the `Delete` reclaim policy removes the managed data when its claim is deleted. [K3s volumes and storage](https://docs.k3s.io/add-ons/storage)
