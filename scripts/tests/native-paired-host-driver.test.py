#!/usr/bin/env python3

from __future__ import annotations

import hashlib
import json
import os
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
DRIVER = ROOT / "scripts/native-paired-host-driver.py"
CANDIDATE = "a" * 40


def run(tmp: Path, *args: str) -> subprocess.CompletedProcess[str]:
    env = os.environ | {"CLPR_NATIVE_DEPLOY_DIR": str(tmp / "deploy"), "PATH": str(tmp / "bin") + os.pathsep + os.environ["PATH"]}
    return subprocess.run(["python3", str(DRIVER), *args], env=env, text=True, capture_output=True, check=False)


with tempfile.TemporaryDirectory() as directory:
    tmp = Path(directory)
    deploy = tmp / "deploy"
    release = tmp / "release"
    source = tmp / "source.git"
    bin_dir = tmp / "bin"
    deploy.mkdir()
    release.mkdir()
    source.mkdir()
    bin_dir.mkdir()
    (release / "release.json").write_text("{}")
    (release / "images.json").write_text("{}")
    expected = {"id": "abc", "image": "def", "healthy": True}
    (tmp / "contract.json").write_text(json.dumps({
        "current_pointer": str(release),
        "native_release": str(release),
        "candidate_backend_tree": CANDIDATE,
        "files": {str(release / "images.json"): hashlib.sha256(b"{}").hexdigest()},
        "native_containers": {"api": expected, "frontend": expected},
    }))
    (deploy / "profile.json").write_text(json.dumps({
        "native_contract": str(tmp / "contract.json"),
        "native_contract_sha256": hashlib.sha256((tmp / "contract.json").read_bytes()).hexdigest(),
        "source_cache": str(source),
    }))
    (bin_dir / "git").write_text("#!/bin/sh\nprintf '%s\\n' '" + CANDIDATE + "'\n")
    (bin_dir / "docker").write_text("#!/bin/sh\nprintf '%s\\n' '[{\"Id\":\"abc\",\"Image\":\"def\",\"State\":{\"Running\":true,\"Health\":{\"Status\":\"healthy\"}}}]'\n")
    (bin_dir / "git").chmod(0o755)
    (bin_dir / "docker").chmod(0o755)

    result = run(tmp, "dry-run", CANDIDATE)
    assert result.returncode == 0, result.stderr
    payload = json.loads(result.stdout)
    assert payload["ready"] is True and payload["native_containers"] == {"api": "healthy", "frontend": "healthy"}

    original = (bin_dir / "git").read_text()
    (bin_dir / "git").write_text("#!/bin/sh\ncase \"$4\" in *:backend) echo " + "b"*40 + ";; *) echo " + CANDIDATE + ";; esac\n")
    result = run(tmp, "dry-run", CANDIDATE)
    assert result.returncode == 1, "cached commit with different backend accepted"
    assert json.loads(result.stdout)["paired_release_required"]
    (bin_dir / "git").write_text(original)

    result = run(tmp, "dry-run", "bad")
    assert result.returncode == 2 and "40-character" in result.stderr

    for state in ({"Running": True}, {"Running": True, "Health": {"Status": "unhealthy"}},
                  {"Running": True, "Health": {"Status": "starting"}},
                  {"Running": False, "Health": {"Status": "healthy"}}):
        output = json.dumps([{"Id": "abc", "Image": "def", "State": state}])
        (bin_dir / "docker").write_text(f"#!/bin/sh\necho '{output}'\n")
        result = run(tmp, "dry-run", CANDIDATE)
        assert result.returncode == 1, state
        assert json.loads(result.stdout)["ready"] is False

    (bin_dir / "docker").write_text("#!/bin/sh\nexit 1\n")
    result = run(tmp, "dry-run", CANDIDATE)
    assert result.returncode == 1
    assert json.loads(result.stdout)["ready"] is False

    (release / "images.json").write_text("changed")
    result = run(tmp, "dry-run", CANDIDATE)
    assert result.returncode == 2 and "checksum" in result.stderr

print("native paired host driver contract passed")
