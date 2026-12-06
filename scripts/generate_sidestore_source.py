#!/usr/bin/env python3
"""Generate the PixAP SideStore/AltStore/Feather-compatible source from stable GitHub releases."""

import argparse
import json
import plistlib
import re
from pathlib import Path
from urllib.parse import quote
from zipfile import ZipFile

MAX_HISTORY_VERSIONS = 5
BRAND_TINT_COLOR = "#42A5F5"
POSTER_SCREENSHOT_FILES = [
    "docs/posters/v2-01-hero-home.jpg",
    "docs/posters/v2-02-artwork-detail.jpg",
    "docs/posters/v2-03-search-discovery.jpg",
    "docs/posters/v2-04-spotlight-editorial.jpg",
    "docs/posters/v2-05-novel-reader.jpg",
    "docs/posters/v2-06-translation.jpg",
    "docs/posters/v2-07-quickview-artist.jpg",
    "docs/posters/v2-08-content-privacy.jpg",
    "docs/posters/v2-09-more-preferences.jpg",
]


def _read_ipa_info(ipa_path: Path) -> dict:
    with ZipFile(ipa_path) as ipa:
        info_path, = (
            name
            for name in ipa.namelist()
            if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)
        )
        return plistlib.loads(ipa.read(info_path))


def _build_version_entry(release: dict, ipa_path: Path) -> tuple[str, dict]:
    asset, = (asset for asset in release["assets"] if asset["name"] == "PixAP-iOS.ipa")
    if ipa_path.stat().st_size != asset["size"]:
        raise ValueError(
            f"Downloaded IPA size ({ipa_path.stat().st_size}) does not match release asset ({asset['size']})"
        )

    info = _read_ipa_info(ipa_path)
    bundle_id = str(info["CFBundleIdentifier"])
    short_version = str(info["CFBundleShortVersionString"])
    build_version = str(info.get("CFBundleVersion") or short_version)
    min_os_version = str(info["MinimumOSVersion"])
    published_at = release.get("published_at") or release.get("created_at") or ""

    entry = {
        "version": short_version,
        "buildVersion": build_version,
        "date": published_at,
        "versionDate": published_at,
        "minOSVersion": min_os_version,
        "localizedDescription": release.get("body") or "",
        "downloadURL": asset["browser_download_url"],
        "size": asset["size"],
    }
    return bundle_id, entry


def generate_source_multi(entries, repository: str, default_branch: str) -> dict:
    if not entries:
        raise ValueError("At least one (release, ipa_path) entry is required")

    owner, repo = repository.lower().split("/")
    raw_url = f"https://raw.githubusercontent.com/{repository}/refs/heads"
    branch_url = f"{raw_url}/{quote(default_branch)}"
    icon_url = f"{branch_url}/docs/posters/pixap-logo.png"
    screenshots = [f"{branch_url}/{rel_path}" for rel_path in POSTER_SCREENSHOT_FILES]

    bundle_identifier = None
    versions = []
    seen_keys = set()

    for release, ipa_path in entries:
        bundle_id, version_entry = _build_version_entry(release, ipa_path)
        if bundle_identifier is None:
            bundle_identifier = bundle_id
        dedup_key = (version_entry["version"], version_entry["buildVersion"])
        if dedup_key in seen_keys:
            continue
        seen_keys.add(dedup_key)
        versions.append(version_entry)
        if len(versions) >= MAX_HISTORY_VERSIONS:
            break

    latest = versions[0]
    return {
        "name": "PixAP",
        "subtitle": "Native Pixiv client for iPhone and iPad.",
        "identifier": f"com.{owner}.{repo}.source",
        "sourceURL": f"{raw_url}/sidestore/sidestore.json",
        "iconURL": icon_url,
        "tintColor": BRAND_TINT_COLOR,
        "featuredApps": [bundle_identifier],
        "apps": [
            {
                "name": "PixAP",
                "bundleIdentifier": bundle_identifier,
                "developerName": "Duke486",
                "subtitle": "A native Pixiv client with Liquid Glass design.",
                "localizedDescription": "A native Pixiv client for iPhone and iPad.",
                "iconURL": icon_url,
                "tintColor": BRAND_TINT_COLOR,
                "screenshots": screenshots,
                # Flat latest-version fields alongside `versions` for full ecosystem compatibility
                # (SideStore, AltStore, Feather, ESign, Scarlet, LiveContainer).
                "version": latest["version"],
                "buildVersion": latest["buildVersion"],
                "date": latest["date"],
                "versionDate": latest["versionDate"],
                "versionDescription": latest["localizedDescription"],
                "downloadURL": latest["downloadURL"],
                "size": latest["size"],
                "versions": versions,
            }
        ],
    }


def generate_source(release, ipa_path: Path, repository: str, default_branch: str) -> dict:
    return generate_source_multi([(release, ipa_path)], repository, default_branch)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--entry",
        nargs=2,
        action="append",
        metavar=("RELEASE_JSON", "IPA"),
        help="Pair of release JSON and matching PixAP-iOS.ipa (ordered newest to oldest, up to 5).",
    )
    parser.add_argument("--repository", help="GitHub repository in owner/repo format.")
    parser.add_argument("--default-branch", help="Repository default branch name.")
    parser.add_argument("legacy_args", nargs="*", help=argparse.SUPPRESS)
    args = parser.parse_args()

    if args.entry:
        if not args.repository or not args.default_branch:
            parser.error("--repository and --default-branch are required when using --entry")
        entries = [
            (json.loads(Path(rel_path).read_text(encoding="utf-8")), Path(ipa_path))
            for rel_path, ipa_path in args.entry
        ]
        source = generate_source_multi(entries, args.repository, args.default_branch)
    elif len(args.legacy_args) == 4:
        release_json, ipa, repository, default_branch = args.legacy_args
        release = json.loads(Path(release_json).read_text(encoding="utf-8"))
        source = generate_source(release, Path(ipa), repository, default_branch)
    else:
        parser.error(
            "Provide either --entry RELEASE_JSON IPA ... --repository REPO --default-branch BRANCH "
            "or legacy positional args: RELEASE_JSON IPA REPOSITORY DEFAULT_BRANCH"
        )

    print(json.dumps(source, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
