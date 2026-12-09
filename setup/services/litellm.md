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

Scope the Redis ACL to keys matching `litellm:*`. Allow publishing and subscribing on `litellm:litellm_proxy.auth_cache_invalidation` and `litellm:litellm_proxy.config_change`. Allow `TIME` so the rate limiter can preserve counter expiry.

## Deploy

```sh
kubectl --context k3s-lab-01 apply -f kubernetes/manifests/litellm/litellm-Namespace.yaml
kubectl --context k3s-lab-01 apply -f kubernetes/manifests/litellm/litellm-chatgpt-session-PersistentVolumeClaim.yaml
helmfile -f kubernetes/helmfile.yaml --selector name=litellm sync
kubectl --context k3s-lab-01 apply -f kubernetes/manifests/litellm/litellm-https-HTTPRoute.yaml
kubectl --context k3s-lab-01 -n litellm rollout status deployment/litellm
curl --fail https://litellm.javazap.dev/health/liveliness
```

## Manage providers

The [Admin UI](https://litellm.javazap.dev/ui) manages models and provider credentials in PostgreSQL. In **Models + Endpoints → LLM Credentials**, add or rotate the Google AI Studio key under `google-ai-studio`. Attach that named credential to `gemini-3.8-flash`. Keep `LITELLM_SALT_KEY` unchanged so LiteLLM can decrypt stored credentials after rollouts.

For a fresh database, add `gemini-3.8-flash` with provider model `gemini/gemini-3.8-flash` and the named Google AI Studio credential. Register additional API-backed deployments through the Admin UI or the [management API](https://docs.litellm.ai/docs/proxy/configuration/api).

## Send requests

Sign in to the [Playground](https://litellm.javazap.dev/ui/playground/) and select `gpt-6.2-sol` for the connected ChatGPT subscription or `gemini-3.8-flash` for Google AI Studio. For an OpenAI-compatible application, set its base URL to `https://litellm.javazap.dev/v1` and authenticate with a LiteLLM virtual key allowed to use the selected model. Gemini usage follows the Google project's quota and billing.

## Use a ChatGPT subscription from Codex

Set the Codex provider base URL to `https://litellm.javazap.dev/backend-api/codex`. The native endpoint forwards the sign-in that Codex already uses. Send a LiteLLM virtual key in `x-litellm-api-key` with access to the OpenAI model names the client uses. The existing `javazap-litellm` CLI profile uses this endpoint. [LiteLLM native Codex setup](https://docs.litellm.ai/docs/tutorials/openai_codex_byok)

## Connect a ChatGPT subscription for direct requests

Authorize a dedicated ChatGPT session for the gateway using the LiteLLM device authorization flow. Run the interactive bootstrap from a synchronous process in the pod and complete the one-time authorization in the OpenAI browser page:

```sh
kubectl --context k3s-lab-01 -n litellm exec deployment/litellm -- sh -ec '
  umask 077
  mkdir -p "$CHATGPT_TOKEN_DIR"
  exec /app/.venv/bin/python -c "from litellm.llms.chatgpt.authenticator import Authenticator; Authenticator().get_access_token()"
'
```

The proxy stores and refreshes the session in a writable directory on the PVC. Keep the token file private and retain the single replica and worker. After authorizing the account, add `gpt-6.2-sol` backed by `chatgpt/gpt-6.2-sol` with model mode `responses` in the Admin UI or management API. Requests to that deployment use the connected subscription's quota. Grant access only to gateway users and keys intended to use that account. [LiteLLM ChatGPT provider](https://docs.litellm.ai/docs/providers/chatgpt)
