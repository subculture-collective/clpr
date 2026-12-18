"""Check the isolated web and API containers without logging sessions or bodies."""

import json
import sys
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener
from uuid import UUID


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


client = build_opener(ProxyHandler({}), NoRedirect)
site = "http://site:8080"


def fetch(url, *, token=None, payload=None, status=200):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    body = None
    if payload is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(payload).encode()
    with client.open(Request(url, body, headers), timeout=20) as response:
        if response.status != status:
            raise SystemExit(f"Unexpected HTTP status for {url}")
        return json.load(response)


def check(revision):
    if fetch(site + "/build-info.json")["source_commit"] != revision:
        raise SystemExit("Frontend revision mismatch")
    ready = fetch(site + "/health/ready")
    if ready["status"] != "ready" or ready["degraded_dependencies"]:
        raise SystemExit("API or a required staging dependency is unavailable")
    clip = fetch(site + "/api/v1/clips?limit=1")["data"][0]
    clip_id = str(UUID(clip["id"]))
    detail = fetch(site + "/api/v1/clips/" + clip_id)["data"]
    if detail["id"] != clip_id or not detail["twitch_clip_id"].startswith("staging-"):
        raise SystemExit("Clip detail does not match the synthetic catalog")
    with client.open(site + "/clip/" + clip_id, timeout=20) as response:
        if response.status != 200 or b'<div id="root">' not in response.read():
            raise SystemExit("Missing frontend clip page")
    for username, role in (("staging_user_1", "admin"), ("staging_user_2", "user")):
        token = fetch(site + "/api/v1/auth/test-login", payload={"username": username})[
            "access_token"
        ]
        account = fetch(site + "/api/v1/auth/me", token=token)
        if account["username"] != username or account["role"] != role:
            raise SystemExit("Unexpected staging identity or role")
        if role == "user":
            result = fetch(
                site + "/api/v1/clips/request",
                token=token,
                payload={"clip_url": "https://clips.twitch.tv/clpr-e2e-stage"},
                status=201,
            )
            if result["clip"]["twitch_clip_id"] != "clpr-e2e-stage":
                raise SystemExit("Unexpected result from the synthetic Twitch provider")


if __name__ == "__main__":
    check(sys.argv[1])
