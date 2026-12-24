"""Check pinned public packages against PyPI metadata without access to chat storage."""

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import urllib.request


def check(line):
    spec, digest = line.split(" --hash=sha256:")
    package, version = spec.split("==")
    try:
        with urllib.request.urlopen(
            f"https://pypi.org/pypi/{package}/{version}/json", timeout=15
        ) as result:
            meta = json.load(result)
        if not any(x["digests"]["sha256"] == digest for x in meta["urls"]):
            return f"{spec} unexpected digest"
        issues = [
            v["id"] for v in meta.get("vulnerabilities", []) if not v.get("withdrawn")
        ]
        return spec + " " + ",".join(issues) if issues else None
    except Exception as exc:
        return f"{spec} unavailable ({type(exc).__name__})"


if __name__ == "__main__":
    pins = (
        (Path(__file__).resolve().parents[1] / "max-requirements.lock")
        .read_text()
        .splitlines()
    )
    with ThreadPoolExecutor(5) as pool:
        issues = [r for r in pool.map(check, pins) if r]
    print("PyPI metadata checks:", len(pins), "findings:", len(issues))
    for report in issues:
        print(report)
    raise SystemExit(bool(issues))
