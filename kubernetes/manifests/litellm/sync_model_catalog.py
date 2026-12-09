import json
import os
import re
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from uuid import NAMESPACE_URL, uuid5

import httpx
from litellm.llms.chatgpt.authenticator import Authenticator
from litellm.llms.chatgpt.common_utils import CHATGPT_API_BASE, get_chatgpt_default_headers


GATEWAY_URL = "http://litellm:4000"
GOOGLE_CREDENTIAL = "google-ai-studio"
GOOGLE_MODELS_PATH = "/gemini/v1beta/models"
CODEX_RELEASE_URL = "https://api.github.com/repos/openai/codex/releases/latest"
MODEL_ID = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}")
GOOGLE_MODES = {
    "embedContent": "embedding",
    "bidiGenerateContent": "realtime",
    "createDecision": "decisions",
}


class CatalogError(Exception):
    pass


def selectable_models(catalog):
    models = catalog["models"]
    if not isinstance(models, list):
        raise CatalogError("OpenAI catalog did not contain a model list")

    names = set()
    for model in models:
        name = model["slug"]
        if not MODEL_ID.fullmatch(name):
            raise CatalogError("OpenAI catalog contained an invalid model ID")
        if model["visibility"] == "list":
            names.add(name)
    if not names:
        raise CatalogError("OpenAI catalog returned no selectable models")
    return names


def discover_chatgpt(client):
    auth = Authenticator()
    session = json.loads(Path(auth.auth_file).read_text())
    access_token = session["access_token"]
    if session.get("expires_at", 0) <= time.time():
        raise CatalogError("The LiteLLM proxy must refresh its ChatGPT session before discovery can resume")

    release = client.get(CODEX_RELEASE_URL, timeout=5)
    release.raise_for_status()
    client_version = re.fullmatch(r"rust-v(\d+\.\d+\.\d+)", release.json()["tag_name"])
    if client_version is None:
        raise CatalogError("The latest Codex release tag did not contain a stable version")

    headers = get_chatgpt_default_headers(access_token, auth.read_account_id(access_token))
    headers["accept"] = "application/json"
    response = client.get(
        f"{CHATGPT_API_BASE}/models",
        params={"client_version": client_version[1]},
        headers=headers,
    )
    response.raise_for_status()
    return {name: "responses" for name in selectable_models(response.json())}


def discover_google(client):
    models = {}
    page_tokens = set()
    params = {"pageSize": 50}
    while True:
        response = client.get(
            GATEWAY_URL + GOOGLE_MODELS_PATH,
            params=params,
            headers={"x-goog-api-key": os.environ["LITELLM_MASTER_KEY"]},
        )
        response.raise_for_status()
        page = response.json()
        for model in page["models"]:
            prefix, _, name = model["name"].partition("/")
            if prefix != "models" or not MODEL_ID.fullmatch(name):
                raise CatalogError("Google catalog contained an invalid model ID")
            methods = model.get("supportedGenerationMethods") or []
            mode = next((GOOGLE_MODES[method] for method in methods if method in GOOGLE_MODES), None)
            models[f"gemini/{name}"] = mode

        next_page = page.get("nextPageToken")
        if not next_page:
            break
        if next_page in page_tokens:
            raise CatalogError("Google catalog repeated a page token")
        page_tokens.add(next_page)
        params["pageToken"] = next_page
    if not models:
        raise CatalogError("Google catalog returned no models")
    return models


def deployments(gateway):
    page = 1
    while True:
        response = gateway.get("/v2/model/info", params={"page": page, "size": 100})
        response.raise_for_status()
        result = response.json()
        yield from result["data"]
        if page >= result["total_pages"]:
            return
        page += 1


def provider_model(provider, name):
    return f"chatgpt/{name}" if provider == "chatgpt" else name


def sync(gateway, provider, catalog):
    current = list(deployments(gateway))
    existing_names = {deployment["model_name"] for deployment in current}
    added = catalog.keys() - existing_names
    removed = 0
    access_group = "chatgpt-subscription" if provider == "chatgpt" else "google-ai-studio-catalog"
    managed_by = f"{provider}-catalog"

    def add(name):
        upstream = provider_model(provider, name)
        params = {"model": upstream}
        if provider == "gemini":
            params["litellm_credential_name"] = GOOGLE_CREDENTIAL
        model_info = {
            "id": str(uuid5(NAMESPACE_URL, f"{GATEWAY_URL}/{upstream}")),
            "managed_by": managed_by,
            "access_groups": [access_group],
        }
        if catalog[name] is not None:
            model_info["mode"] = catalog[name]
        response = gateway.post(
            "/model/new",
            json={"model_name": name, "litellm_params": params, "model_info": model_info},
        )
        response.raise_for_status()

    with ThreadPoolExecutor(max_workers=6) as executor:
        for _ in executor.map(add, sorted(added)):
            pass

    for deployment in current:
        name = deployment["model_name"]
        info = deployment["model_info"]
        if name not in catalog and info.get("managed_by") == managed_by and (
            deployment["litellm_params"]["model"] == provider_model(provider, name)
        ):
            response = gateway.post("/model/delete", json={"id": info["id"]})
            response.raise_for_status()
            removed += 1

    print(f"{provider}: discovered {len(catalog)} models, added {len(added)}, removed {removed}.", flush=True)


def refresh(gateway, provider, discover, client):
    try:
        sync(gateway, provider, discover(client))
    except httpx.HTTPStatusError as error:
        print(f"{provider}: {error.request.url.path} returned HTTP {error.response.status_code}.", file=sys.stderr)
        return False
    except CatalogError as error:
        print(f"{provider}: {error}", file=sys.stderr)
        return False
    except (httpx.RequestError, OSError, KeyError, TypeError, ValueError) as error:
        print(f"{provider}: catalog sync failed ({type(error).__name__}).", file=sys.stderr)
        return False
    return True


def main():
    with (
        httpx.Client(
            base_url=GATEWAY_URL,
            headers={"Authorization": f"Bearer {os.environ['LITELLM_MASTER_KEY']}"},
            timeout=60,
            trust_env=False,
        ) as gateway,
        httpx.Client(timeout=15, trust_env=False) as catalog_client,
    ):
        chatgpt_ok = refresh(gateway, "chatgpt", discover_chatgpt, catalog_client)
        google_ok = refresh(gateway, "gemini", discover_google, catalog_client)
    return 0 if chatgpt_ok and google_ok else 1


if __name__ == "__main__":
    sys.exit(main())
