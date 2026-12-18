#!/usr/bin/env python3
"""Read-only native CLPR release admission probe.

Run this as the host release account. It reads the existing admission profile
and checks the candidate source and currently running native services without
printing environments, manifests, credentials or application data.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path


def fail(message: str) -> None:
    print(f"native host driver: {message}", file=sys.stderr)
    raise SystemExit(2)


def run(*args: str) -> str:
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout.strip()


def main() -> None:
    if len(sys.argv) != 3 or sys.argv[1] != "dry-run":
        fail("only the read-only dry-run phase is implemented")
    candidate = sys.argv[2]
    if not re.fullmatch(r"[0-9a-f]{40}", candidate):
        fail("candidate must be a lowercase 40-character commit SHA")

    deploy = Path(os.environ.get("CLPR_NATIVE_DEPLOY_DIR", ""))
    if not deploy.is_absolute() or deploy.is_symlink():
        fail("CLPR_NATIVE_DEPLOY_DIR must be an absolute non-symlink directory")
    profile_path = deploy / "profile.json"
    if not profile_path.is_file() or profile_path.is_symlink():
        fail("native profile is unavailable")

    try:
        profile = json.loads(profile_path.read_text())
        contract_path = Path(profile["native_contract"])
        source_cache = Path(profile["source_cache"])
        contract_bytes = contract_path.read_bytes()
        if hashlib.sha256(contract_bytes).hexdigest() != profile["native_contract_sha256"]:
            fail("native contract checksum mismatch")
        contract = json.loads(contract_bytes)
        current_pointer = Path(contract["current_pointer"])
        current_release = current_pointer.resolve(strict=True)
        if current_release != Path(contract["native_release"]):
            fail("current release does not match the admitted release")
        for filename, digest in contract["files"].items():
            if hashlib.sha256(Path(filename).read_bytes()).hexdigest() != digest:
                fail("admitted file checksum mismatch")
        containers = contract["native_containers"]
        if not isinstance(containers, dict) or not containers or not current_pointer.is_absolute():
            fail("native services or release pointer missing")
    except (KeyError, OSError, ValueError, TypeError) as error:
        fail(f"native admission state is incomplete: {type(error).__name__}")

    if not contract_path.is_absolute() or not source_cache.is_absolute() or not current_release.is_dir():
        fail("native admission paths are invalid")
    if not (current_release / "release.json").is_file() or not (current_release / "images.json").is_file():
        fail("current native release is incomplete")

    try:
        source_available = run("git", "--git-dir", str(source_cache), "rev-parse", f"{candidate}^{{commit}}") == candidate
        backend_tree = run("git", "--git-dir", str(source_cache), "rev-parse", f"{candidate}:backend")
    except subprocess.CalledProcessError:
        source_available = False
        backend_tree = None
    admitted = source_available and backend_tree == contract.get("candidate_backend_tree")

    states: dict[str, str] = {}
    for name in containers:
        try:
            expected = containers[name]
            actual = json.loads(run("docker", "inspect", name))[0]
            if actual["Id"] != expected["id"] or actual["Image"] != expected["image"]:
                states[name] = "replaced"
                continue
            status = actual["State"]
            healthy = status.get("Health", {}).get("Status")
            if not status.get("Running") or status.get("Paused") or status.get("Restarting"):
                states[name] = "not-running"
            elif "Health" in status or expected["healthy"]:
                states[name] = "healthy" if healthy == "healthy" else "unhealthy"
            else:
                states[name] = "running"
        except (IndexError, KeyError, ValueError, subprocess.CalledProcessError):
            states[name] = "unavailable"

    result = {
        "candidate_sha": candidate,
        "candidate_source_available": source_available,
        "current_release": current_release.name,
        "native_containers": states,
        "paired_release_required": source_available and not admitted,
        "ready": admitted and all(state in {"healthy", "running"} for state in states.values()),
    }
    print(json.dumps(result, sort_keys=True))
    if not result["ready"]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
