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
kubectl --context k3s-lab-01 apply -k kubernetes/manifests/litellm
helmfile -f kubernetes/helmfile.yaml --selector name=litellm sync
kubectl --context k3s-lab-01 -n litellm rollout status deployment/litellm
curl --fail https://litellm.javazap.dev/health/liveliness
```

## Manage providers

The [Admin UI](https://litellm.javazap.dev/ui) manages models and provider credentials in PostgreSQL. In **Models + Endpoints → LLM Credentials**, add or rotate the Google AI Studio key under `google-ai-studio`. Keep `LITELLM_SALT_KEY` unchanged so LiteLLM can decrypt stored credentials after rollouts.

For a fresh database, add the `gemini-3.8-flash` deployment backed by `gemini/gemini-3.8-flash` with the `google-ai-studio` credential and `use_in_pass_through: true`. The catalog job uses that credential through the Google AI Studio pass-through route, follows every page of Google's model catalog, and persists deployments using the same named credential. Grant `google-ai-studio-catalog` to LiteLLM keys that should see these models. [Google AI Studio models API](https://ai.google.dev/api/models)

## Send requests

Sign in to the [Playground](https://litellm.javazap.dev/ui/playground/) and select a model. For an OpenAI-compatible application, set its base URL to `https://litellm.javazap.dev/v1`, use a LiteLLM virtual key and query `/v1/models` for its catalog. The discovered Google models have IDs such as `gemini/gemini-3.8-flash`. Use the endpoint appropriate for the model's capabilities. Gemini usage follows the Google project's quota and billing.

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

The proxy stores and refreshes the session in a writable directory on the PVC. Keep the token file private and retain the single replica and worker. Every 30 minutes, the `litellm-model-catalog` CronJob reads the session, fetches the selectable models for the latest stable Codex version and reconciles the deployments through LiteLLM's management API. It also reconciles the Google catalog independently. Grant `chatgpt-subscription` to the LiteLLM keys that should share this catalog and use the connected account's subscription quota. [LiteLLM ChatGPT provider](https://docs.litellm.ai/docs/providers/chatgpt)

To populate the catalog immediately after authorization, start a job from the CronJob:

```sh
kubectl --context k3s-lab-01 -n litellm create job --from=cronjob/litellm-model-catalog litellm-model-catalog-initial
kubectl --context k3s-lab-01 -n litellm logs job/litellm-model-catalog-initial
```

The job preserves the last catalog when discovery fails. After the session expires during inactivity, a request to a working ChatGPT model lets the gateway refresh it and the next scheduled run updates the catalog. When the account revokes the session, repeat the browser authorization.
