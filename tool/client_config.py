"""Write the optional public client configuration for native build jobs."""
import argparse
import base64
import json
import os
import pathlib
from urllib.parse import urlparse

parser = argparse.ArgumentParser()
parser.add_argument("--require", action="store_true")
parser.add_argument("output")
args = parser.parse_args()

url = os.environ.get("SUPABASE_URL", "").strip()
key = os.environ.get("SUPABASE_PUBLISHABLE_KEY", "").strip()
if args.require and (not url or not key):
    raise SystemExit("SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY are required for release builds.")
if bool(url) != bool(key):
    raise SystemExit("Configure both public Supabase variables, or neither for local mode.")
if url:
    parsed = urlparse(url)
    if parsed.scheme != "https" or not parsed.netloc or any(c.isspace() for c in url):
        raise SystemExit("SUPABASE_URL must be a valid https:// URL.")
if key:
    if any(c.isspace() for c in key):
        raise SystemExit("SUPABASE_PUBLISHABLE_KEY must not contain whitespace.")
    if key.startswith("sb_publishable_"):
        if len(key) <= len("sb_publishable_"):
            raise SystemExit("SUPABASE_PUBLISHABLE_KEY is incomplete.")
    else:
        try:
            payload = key.split(".")[1]
            role = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))["role"]
        except Exception:
            raise SystemExit("Use a public publishable or legacy anon key, never an admin key.")
        if role != "anon":
            raise SystemExit("Privileged Supabase keys must never be built into a client.")
pathlib.Path(args.output).write_text(json.dumps({
    "SUPABASE_URL": url, "SUPABASE_PUBLISHABLE_KEY": key,
}), encoding="utf-8")
