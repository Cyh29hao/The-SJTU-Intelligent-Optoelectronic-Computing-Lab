"""Check the configured Supabase analytics endpoint before enabling it."""

from datetime import datetime
from time import perf_counter
from urllib.parse import urlsplit

import requests
from dotenv import dotenv_values

from analytics_api import ANALYTICS_RPC, ANALYTICS_TIMEOUT, is_analytics_summary


def get_json(base, headers, table, params, timeout, label):
    started = perf_counter()
    try:
        response = requests.get(
            f"{base}/{table}", headers=headers, params=params,
            timeout=timeout, allow_redirects=False,
        )
        elapsed = perf_counter() - started
        print(f"{label}: HTTP {response.status_code} ({elapsed:.2f}s)", flush=True)
        return response.json() if response.ok else None, elapsed
    except (requests.RequestException, ValueError) as error:
        elapsed = perf_counter() - started
        print(f"{label}: {type(error).__name__} ({elapsed:.2f}s)", flush=True)
        return None, elapsed


def main():
    config = dotenv_values(".env", interpolate=False)
    enabled = (config.get("SUPABASE_LOGS_ENABLED") or "").strip().lower()
    host = (config.get("SUPABASE_URL") or "").strip().rstrip("/")
    key = (config.get("SUPABASE_SECRET_KEY") or "").strip()
    url = urlsplit(host)
    if enabled not in {"1", "true", "yes", "on"} or url.scheme != "https" or not url.hostname or not key:
        print("Supabase logging is missing or disabled in the site's .env.")
        return 1
    print(f"Supabase: {url.hostname}", flush=True)
    base = f"{host}/rest/v1"
    headers = {"apikey": key, "Authorization": f"Bearer {key}", "Content-Type": "application/json"}
    params = {"reference_time": datetime.now().isoformat()}
    summary, elapsed = get_json(base, headers, ANALYTICS_RPC, params, ANALYTICS_TIMEOUT, "Summary GET")
    if is_analytics_summary(summary) and elapsed <= ANALYTICS_TIMEOUT:
        print("Supabase analytics summary probe passed.")
        return 0

    get_json(base, headers, "page_views", {"select": "created_at", "limit": 1}, 5, "Table GET")
    longer, elapsed = get_json(base, headers, ANALYTICS_RPC, params, 12, "Summary GET diagnostic")
    if is_analytics_summary(longer):
        print(f"Summary responded in {elapsed:.2f}s after the initial probe failed.")
    print("Analytics configuration was not changed.")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
