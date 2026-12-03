"""Which bearer tokens does an Openflow runtime's NiFi API accept from CI?

Follows the Openflow skill: the NiFi API URL is DESCRIBE OPENFLOW RUNTIME
server_url with the trailing `nifi/` replaced by `nifi-api`
(bootstrap-discovery.md Step 2), and a token is verified with
`nipyapi --profile <p> system get_nifi_version_info` (bootstrap-auth.md Step 6).
Never prints a token.
"""

import os
import subprocess
import sys
import tempfile

import snowflake.connector


def nifi_api_url(server_url: str) -> str:
    base = server_url.rstrip("/")
    if base.endswith("/nifi"):
        base = base[: -len("/nifi")]
    return base + "/nifi-api"


def raw_status(label: str, url: str, token: str) -> None:
    result = subprocess.run(
        ["curl", "-s", "-o", "/dev/null", "-w", "%{http_code} %{redirect_url}",
         "-H", f"Authorization: Bearer {token}", url + "/flow/about"],
        capture_output=True, text=True, timeout=60,
    )
    print(f"[{label}] curl GET /flow/about -> {result.stdout}")


def verify(label: str, url: str, token: str) -> bool:
    raw_status(label, url, token)
    home = tempfile.mkdtemp()
    os.makedirs(os.path.join(home, ".nipyapi"))
    with open(os.path.join(home, ".nipyapi", "profiles.yml"), "w") as f:
        f.write(f'proof:\n  nifi_url: "{url}"\n  nifi_bearer_token: "{token}"\n')
    result = subprocess.run(
        ["nipyapi", "--profile", "proof", "system", "get_nifi_version_info"],
        capture_output=True,
        text=True,
        env={**os.environ, "HOME": home},
        timeout=120,
    )
    out = (result.stdout + result.stderr).replace(token, "<redacted>")
    print(f"[{label}] exit={result.returncode} {out[:600]}")
    return result.returncode == 0 and '"success": false' not in out


def snowflake_session_token(oidc_token: str) -> str | None:
    try:
        conn = snowflake.connector.connect(
            account=os.environ["SNOWFLAKE_ACCOUNT"],
            authenticator="WORKLOAD_IDENTITY",
            workload_identity_provider="OIDC",
            token=oidc_token,
        )
    except Exception as exc:
        print(f"[snowflake-session] login failed: {type(exc).__name__}: {exc}")
        return None
    return conn.rest.token


def main() -> int:
    url = nifi_api_url(sys.argv[1])
    print(f"NiFi API URL: {url}")
    oidc = os.environ["SNOWFLAKE_TOKEN"]
    results = {}

    pat = os.environ.get("OPENFLOW_PAT")
    if pat:
        results["pat"] = verify("pat", url, pat)

    results["github-oidc-jwt"] = verify("github-oidc-jwt", url, oidc)

    session = snowflake_session_token(oidc)
    if session:
        results["snowflake-session"] = verify("snowflake-session", url, session)

    print("RESULTS:", {k: ("accepted" if v else "rejected") for k, v in results.items()})
    return 0


if __name__ == "__main__":
    sys.exit(main())
