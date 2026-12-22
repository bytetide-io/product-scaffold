"""Wait for the local API and assert that only its public fixture is visible."""
import json
import os
import time
from urllib.error import HTTPError, URLError
from urllib.request import urlopen

url = os.environ["API_URL"]
for attempt in range(30):
    try:
        with urlopen(url + "/approvals?select=title,state", timeout=2) as response:
            rows = json.load(response)
        break
    except (URLError, TimeoutError):
        if attempt == 29:
            raise
        time.sleep(1)

if rows != [{"title": "Review the project brief", "state": "pending"}]:
    raise SystemExit(f"Unexpected API rows: {rows}")
try:
    with urlopen(url + "/approval_receipt", timeout=2):
        raise SystemExit("A private table was exposed by the API")
except HTTPError as error:
    if error.code != 404:
        raise
print("PostgREST exposes the public approval and keeps private tables out of the API.")
