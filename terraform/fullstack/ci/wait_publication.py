"""Wait until the data generator flow has created the Postgres publication (full-stack proof).

Env: PGHOST, PGUSER, PGPASSWORD, PUBLICATION. Exits non-zero after TIMEOUT seconds.
"""
import os
import sys
import time

import psycopg

timeout = int(os.environ.get("TIMEOUT", "600"))
publication = os.environ["PUBLICATION"]
deadline = time.monotonic() + timeout
while True:
    with psycopg.connect(dbname="postgres", sslmode="require", connect_timeout=15) as conn:
        found = conn.execute(
            "SELECT count(*) FROM pg_publication_tables WHERE pubname = %s", (publication,)
        ).fetchone()[0]
    if found:
        print(f"Publication {publication} covers {found} tables")
        sys.exit(0)
    if time.monotonic() > deadline:
        sys.exit(f"Publication {publication} not found after {timeout}s")
    time.sleep(15)
