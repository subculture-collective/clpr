#!/usr/bin/env python3
"""Evaluate CLPR release alerts from a private Prometheus text endpoint.

The checker writes events to a local outbox. ntfy delivery is optional and
disabled unless an explicit ntfy URL is supplied.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import time
import urllib.request
import urllib.error
from pathlib import Path

SAMPLE = re.compile(r"^([a-zA-Z_:][a-zA-Z0-9_:]*)(?:\{([^}]*)\})?\s+([-+0-9.eE]+)$")
LABEL = re.compile(r'([a-zA-Z_][a-zA-Z0-9_]*)="((?:\\.|[^"\\])*)"')


def samples(text: str) -> dict[tuple[str, tuple[tuple[str, str], ...]], float]:
    found = {}
    for line in text.splitlines():
        match = SAMPLE.match(line)
        if not match:
            continue
        labels = tuple(
            sorted(
                (key, bytes(value, "utf-8").decode("unicode_escape"))
                for key, value in LABEL.findall(match.group(2) or "")
            )
        )
        found[(match.group(1), labels)] = float(match.group(3))
    return found


def metric(all_samples, name, **wanted):
    wanted = tuple(sorted(wanted.items()))
    return sum(
        value
        for (metric_name, labels), value in all_samples.items()
        if metric_name == name and all(dict(labels).get(k) == v for k, v in wanted)
    )


def metric_max(all_samples, name, **wanted):
    wanted = tuple(sorted(wanted.items()))
    values = [
        value
        for (metric_name, labels), value in all_samples.items()
        if metric_name == name and all(dict(labels).get(k) == v for k, v in wanted)
    ]
    return max(values, default=0)


def fresh(now, timestamp, seconds):
    return timestamp > 0 and now - timestamp <= seconds


# Cloudflare refuses urllib's default agent with error 1010.
USER_AGENT = "clpr-release-alerts/1"

API_ALERTS = {
    "sustained_5xx",
    "repeated_restart",
    "stale_trending_score_refresh",
    "stale_hot_score_refresh",
    "stale_tag_promotion_detection",
    "stale_engagement_publish",
    "stale_search_index_sync",
    "stale_search_index_sweep",
    "repeated_failure_trending_score_refresh",
    "repeated_failure_hot_score_refresh",
    "repeated_failure_tag_promotion_detection",
    "repeated_failure_engagement_publish",
    "repeated_failure_search_index_sync",
    "repeated_failure_search_index_sweep",
}
COUNTDOWN_ALERTS = {"countdown_stalled", "countdown_missed"}


def evaluate(current, previous, now, api_ok, countdown_ok):
    alerts = set()
    old = set(previous.get("active", []))
    total = metric(current, "http_requests_total")
    errors = sum(
        value
        for (name, labels), value in current.items()
        if name == "http_requests_total"
        and dict(labels).get("status", "").startswith("5")
    )
    history = [
        point for point in previous.get("http_history", []) if point[0] >= now - 3600
    ]
    if api_ok and history and (history[-1][1] > total or history[-1][2] > errors):
        history = []  # Process counters reset on restart.
    if api_ok:
        history.append([now, total, errors])
    before_total, before_errors = (
        (history[0][1], history[0][2]) if history else (total, errors)
    )
    delta_total, delta_errors = total - before_total, errors - before_errors
    five_x_since = previous.get("five_x_since")
    if api_ok and delta_total > 0 and delta_errors / delta_total > 0.05:
        if five_x_since is None:
            five_x_since = now
        if now - five_x_since >= 600:
            alerts.add("sustained_5xx")
    elif api_ok:
        five_x_since = None

    started = metric(current, "process_start_time_seconds")
    starts = [point for point in previous.get("starts", []) if point[0] >= now - 900]
    if api_ok and (not starts or starts[-1][1] != started):
        starts.append([now, started])
    if api_ok and len(starts) >= 3:
        alerts.add("repeated_restart")

    jobs = {
        "trending_score_refresh": 7200,
        "hot_score_refresh": 7200,
        "tag_promotion_detection": 3600,
        "engagement_publish": 900,
        "search_index_sync": 3600,
        "search_index_sweep": 28800,
    }
    failure_windows = previous.get("failure_windows", {})
    for job, limit in jobs.items():
        if not api_ok:
            break
        successful_at = metric(
            current, "job_last_success_timestamp_seconds", job_name=job
        )
        # A restart clears the gauge, so give each job its usual window again.
        if not fresh(now, max(successful_at, started), limit):
            alerts.add(f"stale_{job}")
        failures = metric(current, "job_execution_total", job_name=job, status="failed")
        old_failures = previous.get("failures", {}).get(job, failures)
        old_success = previous.get("successes", {}).get(job, successful_at)
        accumulated = (
            0
            if successful_at > old_success
            else failure_windows.get(job, 0) + max(0, failures - old_failures)
        )
        failure_windows[job] = accumulated
        if accumulated >= 2:
            alerts.add(f"repeated_failure_{job}")
    if not api_ok:
        alerts.update(old & API_ALERTS)
        alerts.add("api_scrape_failed")

    if countdown_ok and not fresh(
        now, metric(current, "clpr_countdown_media_last_run_timestamp_seconds"), 1800
    ):
        alerts.add("countdown_stalled")
    if (
        countdown_ok
        and metric_max(
            current, "clpr_countdown_edition_overdue_seconds", stage="rendered"
        )
        > 10800
    ):
        alerts.add("countdown_missed")
    if not countdown_ok:
        alerts.update(old & COUNTDOWN_ALERTS)
        alerts.add("countdown_scrape_failed")
    return alerts, {
        "http_history": history,
        "five_x_since": five_x_since,
        "starts": starts if api_ok else previous.get("starts", []),
        "failures": (
            {
                job: metric(
                    current, "job_execution_total", job_name=job, status="failed"
                )
                for job in jobs
            }
            if api_ok
            else previous.get("failures", {})
        ),
        "successes": (
            {
                job: metric(current, "job_last_success_timestamp_seconds", job_name=job)
                for job in jobs
            }
            if api_ok
            else previous.get("successes", {})
        ),
        "failure_windows": failure_windows,
    }


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, request, fp, code, msg, headers, target):
        raise urllib.error.HTTPError(
            request.full_url, code, "redirect refused", headers, fp
        )


def read_metrics(url: str, token_file: Path | None):
    headers = {}
    if token_file:
        token = token_file.read_text(encoding="utf-8").strip()
        if not token:
            raise SystemExit("operational token file is empty")
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(url, headers=headers)
    with urllib.request.build_opener(NoRedirect).open(request, timeout=10) as response:
        if response.status != 200:
            raise SystemExit(f"metrics endpoint returned HTTP {response.status}")
        return response.read().decode("utf-8")


def notify(url: str, token_file: Path | None, event):
    headers = {
        "Content-Type": "text/plain",
        "Title": f"CLPR {event['status']}",
        "User-Agent": USER_AGENT,
    }
    if token_file:
        token = token_file.read_text(encoding="utf-8").strip()
        if not token:
            raise SystemExit("ntfy token file is empty")
        headers["Authorization"] = f"Bearer {token}"
    body = event["alert"].encode()
    with urllib.request.build_opener(NoRedirect).open(
        urllib.request.Request(url, body, headers, method="POST"), timeout=10
    ) as response:
        if response.status // 100 != 2:
            raise SystemExit(f"ntfy endpoint returned HTTP {response.status}")


def heartbeat(url_file: Path):
    url = url_file.read_text(encoding="utf-8").strip()
    if not url:
        raise SystemExit("Kuma heartbeat URL file is empty")
    with urllib.request.build_opener(NoRedirect).open(
        urllib.request.Request(url, method="GET", headers={"User-Agent": USER_AGENT}),
        timeout=10,
    ) as response:
        if response.status // 100 != 2:
            raise SystemExit(f"Kuma heartbeat returned HTTP {response.status}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--api-metrics-url", required=True)
    parser.add_argument("--countdown-metrics-url", required=True)
    parser.add_argument("--token-file", type=Path, required=True)
    parser.add_argument("--state-file", type=Path, required=True)
    parser.add_argument("--outbox", type=Path, required=True)
    parser.add_argument("--countdown-token-file", type=Path)
    parser.add_argument("--ntfy-url")
    parser.add_argument("--ntfy-token-file", type=Path)
    parser.add_argument("--kuma-heartbeat-url-file", type=Path)
    parser.add_argument("--now", type=float)
    args = parser.parse_args()
    now = args.now if args.now is not None else time.time()
    previous = (
        json.loads(args.state_file.read_text()) if args.state_file.exists() else {}
    )
    current = {}
    try:
        current.update(samples(read_metrics(args.api_metrics_url, args.token_file)))
        api_ok = metric(current, "process_start_time_seconds") > 0
    except (OSError, ValueError):
        api_ok = False
    try:
        countdown = samples(
            read_metrics(args.countdown_metrics_url, args.countdown_token_file)
        )
        current.update(
            {
                key: value
                for key, value in countdown.items()
                if key[0].startswith("clpr_countdown_")
            }
        )
        countdown_ok = any(
            name == "clpr_countdown_media_last_run_timestamp_seconds"
            for name, _ in countdown
        )
    except (OSError, ValueError):
        countdown_ok = False
    active, state = evaluate(current, previous, now, api_ok, countdown_ok)
    old = set(previous.get("active", []))
    args.outbox.parent.mkdir(parents=True, exist_ok=True)
    events = [
        {"alert": alert, "status": "firing", "at": now}
        for alert in sorted(active - old)
    ] + [
        {"alert": alert, "status": "resolved", "at": now}
        for alert in sorted(old - active)
    ]
    with args.outbox.open("a", encoding="utf-8") as outbox:
        for event in events:
            outbox.write(json.dumps(event) + "\n")
    if args.ntfy_url:
        for event in events:
            notify(args.ntfy_url, args.ntfy_token_file, event)
    state.update({"active": sorted(active), "checked_at": now})
    args.state_file.parent.mkdir(parents=True, exist_ok=True)
    tmp = args.state_file.with_name(args.state_file.name + ".tmp")
    tmp.write_text(json.dumps(state, sort_keys=True) + "\n", encoding="utf-8")
    tmp.replace(args.state_file)
    if args.kuma_heartbeat_url_file and api_ok and countdown_ok:
        heartbeat(args.kuma_heartbeat_url_file)


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main()
    except (OSError, ValueError) as exc:
        raise SystemExit(f"Alert check failed ({type(exc).__name__})") from None
