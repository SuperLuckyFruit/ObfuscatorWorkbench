#!/usr/bin/env python3
"""Check the staged tree or a macOS app for common accidental disclosures."""
import argparse
import re
import subprocess
import sys
import tempfile
from pathlib import Path

BLOCKED_NAME = re.compile(
    r"(^|/)(\.env(?:\..*)?|\.netrc|\.DS_Store|xcuserdata|DerivedData|\.build|build|"
    r"[^/]+\.(?:p8|p12|pfx|pem|key|cer|crt|mobileprovision|provisionprofile|keychain(?:-db)?|"
    r"sqlite\d*(?:-\w+)?|db(?:-shm|-wal)?|log|crash|ips|xcresult|xcarchive|dsym|ipa|app|"
    r"zip|dmg|pkg))(/|$)", re.IGNORECASE
)
SIGNALS = {
    "local home or temporary directory": re.compile(rb"/(?:Users|home|(?:private/)?var/folders)/[^/\0\s]+/"),
    "private key header": re.compile(rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----"),
    "GitHub token": re.compile(rb"\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{70,})\b"),
}


def check(root):
    findings = []
    count = 0
    if not root.is_dir() or root.is_symlink():
        raise ValueError("Expected a directory")
    for path in sorted(root.rglob("*")):
        name = path.relative_to(root).as_posix()
        if path.is_symlink():
            findings.append((name, "unexpected symlink"))
            continue
        if not path.is_file():
            continue
        count += 1
        if BLOCKED_NAME.search(name) and path.name != ".env.example":
            findings.append((name, "private file or generated artifact"))
        data = path.read_bytes()
        for reason, pattern in SIGNALS.items():
            if pattern.search(data):
                findings.append((name, reason))
    for name, reason in findings:
        # Never print the matching bytes. They could be credentials.
        print(f"{name} — {reason}", file=sys.stderr)
    print(f"Checked {count} files. Found {len(findings)} potential disclosures.")
    return count > 0 and not findings


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--staged", action="store_true", help="Check exactly what Git will commit")
    group.add_argument("--app", type=Path, help="Check a packaged .app directory")
    args = parser.parse_args()
    if args.app:
        if not (args.app / "Contents/MacOS/ObfuscatorWorkbenchApp").is_file():
            parser.error("Missing app executable")
        return check(args.app)
    with tempfile.TemporaryDirectory(prefix="workbench-index-") as folder:
        repo = Path(__file__).resolve().parents[1]
        subprocess.run(["git", "checkout-index", "--all", f"--prefix={folder}/"], cwd=repo, check=True)
        return check(Path(folder))


if __name__ == "__main__":
    sys.exit(0 if main() else 1)
