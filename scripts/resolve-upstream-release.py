#!/usr/bin/env python3
"""Resolve an upstream 9Remote release and skip versions already packaged here."""

import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
import uuid

API = "https://api.github.com"
UPSTREAM = "decolua/9remote"
TOKEN = os.environ["GH_TOKEN"]
REPOSITORY = os.environ["GITHUB_REPOSITORY"]
REQUESTED_TAG = os.environ.get("UPSTREAM_TAG", "").strip()
FORCE_REBUILD = os.environ.get("FORCE_REBUILD", "false").lower() == "true"


def api_get(url: str):
    request = urllib.request.Request(
        url,
        headers={
            "Accept": "application/vnd.github+json",
            "Authorization": f"Bearer {TOKEN}",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "9remote-fedora-friendly-release-check",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.status, json.load(response)
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return 404, None
        raise


if REQUESTED_TAG:
    escaped_tag = urllib.parse.quote(REQUESTED_TAG, safe="")
    url = f"{API}/repos/{UPSTREAM}/releases/tags/{escaped_tag}"
else:
    url = f"{API}/repos/{UPSTREAM}/releases/latest"

status, release = api_get(url)
if status != 200 or not release:
    print(f"Could not find an upstream release for {REQUESTED_TAG or 'latest'}", file=sys.stderr)
    sys.exit(1)

source_tag = release["tag_name"]
version_match = re.fullmatch(r"v?(\d+\.\d+\.\d+)", source_tag)
if not version_match:
    print(f"Unsupported upstream release tag format: {source_tag}", file=sys.stderr)
    sys.exit(1)
version = version_match.group(1)
release_tag = f"9remote-{version}-rpm"

status, existing_release = api_get(
    f"{API}/repos/{REPOSITORY}/releases/tags/{urllib.parse.quote(release_tag, safe='')}"
)
expected_rpm = f"9remote-{version}-1.x86_64.rpm"
rpm_asset = next(
    (asset for asset in (existing_release or {}).get("assets", []) if asset.get("name") == expected_rpm),
    None,
)
checksum_asset = next(
    (asset for asset in (existing_release or {}).get("assets", []) if asset.get("name") == "SHA256SUMS"),
    None,
)
checksum_covers_rpm = False
if rpm_asset and rpm_asset.get("size", 0) > 0 and checksum_asset and checksum_asset.get("size", 0) > 0:
    checksum_request = urllib.request.Request(
        checksum_asset["browser_download_url"],
        headers={"User-Agent": "9remote-fedora-friendly-release-check"},
    )
    try:
        with urllib.request.urlopen(checksum_request, timeout=30) as response:
            checksum_text = response.read().decode("utf-8")
        checksum_covers_rpm = bool(
            re.search(
                rf"^[0-9a-fA-F]{{64}}\s+\*?(?:\./)?{re.escape(expected_rpm)}$",
                checksum_text,
                re.MULTILINE,
            )
        )
    except (urllib.error.HTTPError, urllib.error.URLError, UnicodeDecodeError):
        checksum_covers_rpm = False
has_published_package = bool(rpm_asset and checksum_covers_rpm)
should_build = "true" if FORCE_REBUILD or status != 200 or not has_published_package else "false"
notes = release.get("body") or ""

# GitHub Actions supports multiline outputs using a unique delimiter.
delimiter = f"NOTES_{uuid.uuid4().hex}"
while delimiter in notes.splitlines():
    delimiter = f"NOTES_{uuid.uuid4().hex}"
with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
    output.write(f"source_tag={source_tag}\n")
    output.write(f"version={version}\n")
    output.write(f"release_tag={release_tag}\n")
    output.write(f"should_build={should_build}\n")
    output.write(f"release_notes<<{delimiter}\n{notes}\n{delimiter}\n")

if should_build == "true":
    print(f"Upstream release {source_tag} has no complete RPM release here; build and publish it.")
else:
    print(f"Release {release_tag} already contains an RPM and checksum; nothing to do.")
