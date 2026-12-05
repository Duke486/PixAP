#!/usr/bin/env python3
"""Generate the PixAP SideStore source from a GitHub release and its iOS IPA."""

import argparse
import json
import plistlib
import re
from pathlib import Path
from urllib.parse import quote
from zipfile import ZipFile


def generate_source(release, ipa_path, repository, default_branch):
    asset, = (asset for asset in release["assets"] if asset["name"] == "PixAP-iOS.ipa")
    if ipa_path.stat().st_size != asset["size"]:
        raise ValueError("Downloaded IPA size does not match the release asset")

    with ZipFile(ipa_path) as ipa:
        info_path, = (
            name for name in ipa.namelist()
            if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)
        )
        info = plistlib.loads(ipa.read(info_path))

    owner, repo = repository.lower().split("/")
    raw_url = f"https://raw.githubusercontent.com/{repository}/refs/heads"
    version = {
        "version": info["CFBundleShortVersionString"],
        "minOSVersion": info["MinimumOSVersion"],
        "date": release["published_at"],
        "localizedDescription": release.get("body") or "",
        "downloadURL": asset["browser_download_url"],
        "size": asset["size"],
    }
    return {
        "name": "PixAP",
        "identifier": f"com.{owner}.{repo}.source",
        "sourceURL": f"{raw_url}/sidestore/sidestore.json",
        "apps": [
            {
                "name": "PixAP",
                "bundleIdentifier": info["CFBundleIdentifier"],
                "developerName": "Duke486",
                "localizedDescription": "A native Pixiv client for iPhone and iPad.",
                "iconURL": f"{raw_url}/{quote(default_branch)}/docs/posters/pixap-logo.png",
                "versions": [version],
            }
        ],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("release_json", type=Path)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("repository")
    parser.add_argument("default_branch")
    args = parser.parse_args()

    release = json.loads(args.release_json.read_text(encoding="utf-8"))
    source = generate_source(release, args.ipa, args.repository, args.default_branch)
    print(json.dumps(source, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
