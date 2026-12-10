# Bifrost

Bifrost runs as one ARM64 StatefulSet on K3s with persistent SQLite on `local-path`. Connect to Tailscale to open the [private dashboard](https://ai-gateway.javazap.dev/) or use the [Bifrost hostname](https://bifrost.javazap.dev/). The OpenAI-compatible API base URL is `https://ai-gateway.javazap.dev/v1`.

## Deploy

Apply the namespace and create the `bifrost-runtime` Secret using the cluster's secret provisioning workflow. Keep `encryption-key` stable so Bifrost can decrypt stored provider credentials.

| Secret key | Value |
| --- | --- |
| `username` | Admin account name for the password authentication configuration |
| `password` | Generated admin password |
| `setup-token` | Random token for the passwordless dashboard session |
| `encryption-key` | Base64-encoded 32-byte random encryption key |

```sh
kubectl --context k3s-lab-01 apply -f kubernetes/manifests/bifrost/bifrost-Namespace.yaml
helmfile -f kubernetes/helmfile.yaml --selector name=bifrost sync
kubectl --context k3s-lab-01 apply -f kubernetes/manifests/bifrost/bifrost-https-HTTPRoute.yaml
kubectl --context k3s-lab-01 -n bifrost rollout status statefulset/bifrost
curl --fail https://ai-gateway.javazap.dev/health
```

## Access and provider configuration

Password authentication is disabled. Bifrost OSS requires the setup token to open an administrative session in the browser. On the operator Mac, source `~/.config/bifrost/javazap.env` and copy `BIFROST_SETUP_TOKEN` into the dashboard prompt. [Bifrost setup lock](https://github.com/maximhq/bifrost/releases/tag/transports%2Fv2.2.6)

The dashboard manages the `google-ai-studio` credential under **Models → Model Providers → Google Gemini**. Bifrost stores it in SQLite and discovers models with the configured key. The chart accepts inference without a virtual key. For attribution, create a key named for each client under **Governance → Virtual Keys** and send it as `Authorization: Bearer <key>` or in `x-bf-vk`. Grant the key access to both the desired models and their provider keys. Request logs show the virtual key name for attributed calls. [Bifrost virtual keys](https://github.com/maximhq/bifrost/blob/transports/v2.9.0/docs/features/governance/virtual-keys.mdx)

The optional `javazap-bifrost` Codex profile on the operator Mac uses `https://ai-gateway.javazap.dev/chatgpt_passthrough/backend-api/codex`. The client passes its existing ChatGPT sign-in and the Bifrost virtual key through `x-bf-vk`. [Codex sign-in through Bifrost](https://github.com/maximhq/bifrost/blob/transports/v2.9.0/docs/cli-agents/codex-cli.mdx)

## Resume LiteLLM

LiteLLM is paused for evaluation. To resume it, set `gateway.replicaCount` to `1` in `kubernetes/litellm.values.yaml` and sync the `litellm` release. If `litellm-model-catalog` exists, set its `spec.suspend` to `false` after the deployment is ready. Its database, Redis configuration, runtime Secret and session volume are available for the existing release.
