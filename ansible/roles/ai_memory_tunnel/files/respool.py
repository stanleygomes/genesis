"""Put the current token in the events queued by the ai-memory hooks."""

import json
import os
import pathlib
import sys

spool, token_file = map(pathlib.Path, sys.argv[1:3])
token = token_file.read_text().strip()
updated = 0
for path in spool.glob("*.json"):
    try:
        event = json.loads(path.read_text())
    except (OSError, ValueError):
        continue  # sent or still being written
    old = event.get("token")
    if not old or token in old:
        continue
    event["token"] = f"Bearer {token}" if "Bearer" in old else token
    tmp = path.with_name(path.name + ".tmp")
    tmp.touch(mode=0o600)
    tmp.write_text(json.dumps(event))
    os.replace(tmp, path)
    updated += 1
print(f"updated {updated}")
