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

Scope the Redis ACL to keys matching `litellm:*`. Allow publishing and subscribing on `litellm:litellm_proxy.auth_cache_invalidation` and `litellm:litellm_proxy.config_change`.

## Deploy

```sh
kubectl --context k3s-lab-01 apply -f kubernetes/manifests/litellm/litellm-Namespace.yaml
helmfile -f kubernetes/helmfile.yaml --selector name=litellm sync
kubectl --context k3s-lab-01 apply -f kubernetes/manifests/litellm/litellm-https-HTTPRoute.yaml
kubectl --context k3s-lab-01 -n litellm rollout status deployment/litellm
curl --fail https://litellm.javazap.dev/health/liveliness
```

## Manage providers

The [Admin UI](https://litellm.javazap.dev/ui) manages models and provider credentials in PostgreSQL. In **Models + Endpoints → LLM Credentials**, add or rotate the Google AI Studio key under `google-ai-studio`. Attach that named credential to `gemini-3.8-flash`. Keep `LITELLM_SALT_KEY` unchanged so LiteLLM can decrypt stored credentials after rollouts.

For a fresh database, register these deployments through the Admin UI or the [management API](https://docs.litellm.ai/docs/proxy/configuration/api).

| Model name | LiteLLM model | Authentication |
| --- | --- | --- |
| `gemini-3.8-flash` | `gemini/gemini-3.8-flash` | Named Google AI Studio credential |
| `gpt-*` | `chatgpt/gpt-*` | ChatGPT sign-in forwarded by Codex |
| `codex-*` | `chatgpt/codex-*` | ChatGPT sign-in forwarded by Codex |

Set `model_info.mode` to `responses` for both ChatGPT deployments. Issue a LiteLLM virtual key with access to both patterns and follow the [LiteLLM subscription setup](https://docs.litellm.ai/docs/tutorials/openai_codex_byok).

Select `gemini-3.8-flash` in the Playground or Chat UI. Gemini usage follows the Google project's quota and billing. A browser chat would need a separate gateway-owned ChatGPT session to use the subscription models. The lab uses the account signed into the Codex client for those requests.
