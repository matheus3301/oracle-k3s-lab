# LiteLLM

LiteLLM runs as one proxy on K3s. Use [the private HTTPS endpoint](https://litellm.javazap.dev) from the tailnet. The private Istio Gateway terminates TLS. The OpenAI-compatible base URL is `https://litellm.javazap.dev/v1`.

## Provision credentials

Create database `litellm` and login `litellm_app` in the shared PostgreSQL instance. Use the private VPN endpoint. In shared Redis, use database 1 and a dedicated ACL user. Create the `litellm-runtime` Secret in namespace `litellm` through the cluster's secret provisioning workflow:

| Secret key | Value |
| --- | --- |
| `DATABASE_URL` | PostgreSQL URL for `litellm_app` |
| `REDIS_URL` | Redis URL for the LiteLLM ACL user, ending in `/1` |
| `master-key` | Generated LiteLLM administrator key with the `sk-` prefix |
| `LITELLM_SALT_KEY` | Stable random encryption key for LiteLLM |
| `GEMINI_API_KEY` | Google AI Studio credential |

Scope the Redis ACL to keys matching `litellm:*`. Allow publishing and subscribing on `litellm:litellm_proxy.auth_cache_invalidation` and `litellm:litellm_proxy.config_change`.

## Deploy

```sh
kubectl --context k3s-lab-01 apply -f kubernetes/manifests/litellm/litellm-Namespace.yaml
helmfile -f kubernetes/helmfile.yaml --selector name=litellm sync
kubectl --context k3s-lab-01 apply -f kubernetes/manifests/litellm/litellm-https-HTTPRoute.yaml
kubectl --context k3s-lab-01 -n litellm rollout status deployment/litellm
curl --fail https://litellm.javazap.dev/health/liveliness
```

## Use Codex or Gemini

For Codex, issue a LiteLLM virtual key for the `gpt-*` and `codex-*` model patterns. Follow the [LiteLLM subscription setup](https://docs.litellm.ai/docs/tutorials/openai_codex_byok) using the private base URL. Codex sends its own ChatGPT login and the separate gateway key.

Use a virtual key with access to `gemini-3.8-flash` for Google AI Studio requests through the proxy. Select that model explicitly. Gemini usage follows the Google project's quota and billing.
