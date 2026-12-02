# Kubernetes manifests

Place each namespaced manifest in a directory whose name matches `metadata.namespace`. Store a `Namespace` manifest in the directory for the namespace it creates. Keep one resource per file.

Name each file `<metadata.name>-<UPPERCASE_KIND>.yaml`. Use the manifest's `kind` in uppercase and keep the `.yaml` extension lowercase.

```text
kubernetes/
  default/
    web-DEPLOYMENT.yaml
    web-SERVICE.yaml
  istio-system/
    istio-system-NAMESPACE.yaml
```
