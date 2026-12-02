"""Which bearer tokens does an Openflow runtime's NiFi API accept from CI?

Calls read-only NiFi API endpoints with each candidate token and prints the
HTTP status and the start of the response body. Never prints a token.
"""

import os
import sys

import requests
import snowflake.connector

ENDPOINTS = ["/flow/about", "/flow/current-user"]


def api_base(server_url: str) -> str:
    base = server_url.rstrip("/")
    return base if base.endswith("/nifi-api") else base + "/nifi-api"


def probe(base: str, label: str, token: str) -> bool:
    ok = False
    for path in ENDPOINTS:
        try:
            resp = requests.get(
                base + path,
                headers={"Authorization": f"Bearer {token}"},
                timeout=30,
                allow_redirects=False,
            )
            body = resp.text[:300].replace("\n", " ")
            print(f"[{label}] GET {path} -> {resp.status_code} {body}")
            ok = ok or resp.status_code == 200
        except requests.RequestException as exc:
            print(f"[{label}] GET {path} -> error {type(exc).__name__}: {exc}")
    return ok


def snowflake_session_token(oidc_token: str) -> str | None:
    try:
        conn = snowflake.connector.connect(
            account=os.environ["SNOWFLAKE_ACCOUNT"],
            authenticator="WORKLOAD_IDENTITY",
            workload_identity_provider="OIDC",
            token=oidc_token,
        )
    except Exception as exc:  # report and carry on to the next candidate
        print(f"[snowflake-session] login failed: {type(exc).__name__}: {exc}")
        return None
    cur = conn.cursor()
    cur.execute("SELECT CURRENT_USER(), CURRENT_ROLE()")
    print(f"[snowflake-session] logged in as {cur.fetchone()}")
    return conn.rest.token


def main() -> int:
    base = api_base(sys.argv[1])
    print(f"NiFi API base: {base}")
    oidc = os.environ["SNOWFLAKE_TOKEN"]

    results = {"github-oidc-jwt": probe(base, "github-oidc-jwt", oidc)}

    session = snowflake_session_token(oidc)
    if session:
        results["snowflake-session"] = probe(base, "snowflake-session", session)

    pat = os.environ.get("OPENFLOW_PAT")
    if pat:
        results["pat"] = probe(base, "pat", pat)

    print("RESULTS:", {k: ("accepted" if v else "rejected") for k, v in results.items()})
    return 0


if __name__ == "__main__":
    sys.exit(main())
