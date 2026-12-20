#!/usr/bin/env python3
import http.server
import json
import subprocess
import tempfile
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parent
FIXTURE = """http_requests_total{status=\"200\"} 100
http_requests_total{status=\"500\"} 10
process_start_time_seconds 10
job_last_success_timestamp_seconds{job_name=\"trending_score_refresh\"} 100
job_last_success_timestamp_seconds{job_name=\"hot_score_refresh\"} 100
job_last_success_timestamp_seconds{job_name=\"tag_promotion_detection\"} 100
job_last_success_timestamp_seconds{job_name=\"engagement_publish\"} 100
job_last_success_timestamp_seconds{job_name=\"search_index_sync\"} 100
job_last_success_timestamp_seconds{job_name=\"search_index_sweep\"} 100
job_execution_total{job_name=\"trending_score_refresh\",status=\"failed\"} 0
job_execution_total{job_name=\"hot_score_refresh\",status=\"failed\"} 0
job_execution_total{job_name=\"tag_promotion_detection\",status=\"failed\"} 0
job_execution_total{job_name=\"engagement_publish\",status=\"failed\"} 0
job_execution_total{job_name=\"search_index_sync\",status=\"failed\"} 0
job_execution_total{job_name=\"search_index_sweep\",status=\"failed\"} 0
clpr_countdown_media_last_run_timestamp_seconds 100
clpr_countdown_edition_overdue_seconds{stage=\"rendered\"} 0
"""


class Handler(http.server.BaseHTTPRequestHandler):
    body = FIXTURE
    notices = []
    requests = []
    failed = set()

    def do_GET(self):
        self.requests.append((self.path, self.headers.get("Authorization")))
        if self.path == "/heartbeat":
            self.send_response(200)
            self.end_headers()
            return
        if self.path in self.failed:
            self.send_response(503)
            self.end_headers()
            return
        body = "\n".join(
            line
            for line in self.body.splitlines()
            if line.startswith("clpr_countdown_") == (self.path == "/countdown")
        )
        self.send_response(200)
        self.end_headers()
        self.wfile.write(body.encode())

    def do_POST(self):
        assert self.headers["User-Agent"] == "clpr-release-alerts/1"
        self.notices.append(
            (
                self.headers["Title"],
                self.rfile.read(int(self.headers["Content-Length"])).decode(),
            )
        )
        self.send_response(200)
        self.end_headers()

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    token = root / "token"
    token.write_text("synthetic")
    heartbeat = root / "heartbeat"
    heartbeat.write_text(f"http://127.0.0.1:{server.server_port}/heartbeat")
    args = [
        "python3",
        str(ROOT / "check.py"),
        "--api-metrics-url",
        f"http://127.0.0.1:{server.server_port}/api",
        "--countdown-metrics-url",
        f"http://127.0.0.1:{server.server_port}/countdown",
        "--token-file",
        str(token),
        "--state-file",
        str(root / "state"),
        "--outbox",
        str(root / "outbox"),
        "--ntfy-url",
        f"http://127.0.0.1:{server.server_port}/ntfy",
        "--kuma-heartbeat-url-file",
        str(heartbeat),
    ]

    def check(now, body):
        Handler.body = body
        subprocess.run(args + ["--now", str(now)], check=True)
        return set(json.loads((root / "state").read_text())["active"])

    assert check(100, FIXTURE) == set()
    for now in range(110, 711, 100):
        body = FIXTURE.replace(
            'status="200"} 100', 'status="200"} ' + str(now)
        ).replace('status="500"} 10', 'status="500"} ' + str(now // 10 + 9))
        assert ("sustained_5xx" in check(now, body)) == (now >= 710)
    for now, started in [(720, 20), (730, 30)]:
        active = check(
            now,
            FIXTURE.replace(
                "process_start_time_seconds 10", f"process_start_time_seconds {started}"
            ),
        )
        assert ("repeated_restart" in active) == (started == 30)
    jobs = {
        "trending_score_refresh",
        "hot_score_refresh",
        "tag_promotion_detection",
        "engagement_publish",
        "search_index_sync",
        "search_index_sweep",
    }
    check(740, FIXTURE)
    for count in [1, 2]:
        active = check(
            740 + count,
            FIXTURE.replace('status="failed"} 0', 'status="failed"} ' + str(count)),
        )
        assert {a for a in active if a.startswith("repeated_failure_")} == (
            {f"repeated_failure_{job}" for job in jobs} if count == 2 else set()
        )
    Handler.failed.add("/api")
    assert active | {"api_scrape_failed"} == check(750, FIXTURE)
    Handler.failed.clear()

    def fresh(now):
        return FIXTURE.replace("} 100\njob_", "} " + str(now) + "\njob_").replace(
            "last_run_timestamp_seconds 100", "last_run_timestamp_seconds " + str(now)
        )

    assert not check(2000, fresh(2000))
    stale = check(
        30000, FIXTURE.replace('stage="rendered"} 0', 'stage="rendered"} 11000')
    )
    assert stale == {f"stale_{job}" for job in jobs} | {
        "countdown_missed",
        "countdown_stalled",
    }
    Handler.failed.add("/countdown")
    assert check(30001, fresh(30001)) == {
        "countdown_scrape_failed",
        "countdown_missed",
        "countdown_stalled",
    }
    Handler.failed.clear()
    body = (
        fresh(30002)
        + 'clpr_countdown_edition_overdue_seconds{stage="rendered",series="a"} 6000\nclpr_countdown_edition_overdue_seconds{stage="rendered",series="b"} 6000\n'
    )
    assert not check(30002, body)
    # Job gauges are absent after an API restart until each job runs again. Time
    # them from the restart, and still report a job that never runs.
    restarted = "\n".join(
        line
        for line in fresh(30100)
        .replace("process_start_time_seconds 10", "process_start_time_seconds 30100")
        .splitlines()
        if not line.startswith("job_last_success")
    )
    assert not check(30110, restarted)
    assert check(31001, restarted) == {"stale_engagement_publish"}
    assert not check(31002, fresh(31002))
    events = [json.loads(line) for line in (root / "outbox").read_text().splitlines()]
    alerts = {
        "api_scrape_failed",
        "countdown_scrape_failed",
        "countdown_missed",
        "countdown_stalled",
        "repeated_restart",
        "sustained_5xx",
    } | {prefix + job for job in jobs for prefix in ("stale_", "repeated_failure_")}
    assert {(e["alert"], e["status"]) for e in events} == {
        (a, status) for a in alerts for status in ("firing", "resolved")
    }
    assert Handler.notices == [("CLPR " + e["status"], e["alert"]) for e in events]
    assert ("/api", "Bearer synthetic") in Handler.requests
    assert ("/countdown", None) in Handler.requests
    assert any(path == "/heartbeat" for path, _ in Handler.requests)
server.shutdown()
print("synthetic firing and recovery outbox test passed")
