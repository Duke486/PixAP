#!/usr/bin/env python3
"""Generate the PixAP AltStore 2.0 / SideStore / Feather / ESign / appdb-compatible source from stable GitHub releases."""

import argparse
import json
import plistlib
import re
from pathlib import Path
from urllib.parse import quote
from zipfile import ZipFile

REPO_ROOT = Path(__file__).resolve().parents[1]
MAX_HISTORY_VERSIONS = 5
BRAND_TINT_COLOR = "#42A5F5"
FEDI_USERNAME = "pixap"
APP_CATEGORY = "entertainment"
ICON_IMAGE_FILE = "docs/posters/pixap-logo.png"
HEADER_IMAGE_FILE = "docs/posters/v2-01-hero-home.jpg"

IPHONE_SCREENSHOTS = [
    ("docs/screenshots/store/iphone-01-home.jpg", 945, 2052),
    ("docs/screenshots/store/iphone-02-detail.jpg", 945, 2052),
    ("docs/screenshots/store/iphone-03-search.jpg", 945, 2052),
    ("docs/screenshots/store/iphone-04-ranking.jpg", 945, 2052),
    ("docs/screenshots/store/iphone-05-profile.jpg", 945, 2052),
    ("docs/screenshots/store/iphone-06-novel-bilingual.jpg", 945, 2052),
    ("docs/screenshots/store/iphone-07-stats.jpg", 945, 2052),
]

IPAD_SCREENSHOTS = [
    ("docs/screenshots/store/ipad-01-home.jpg", 2048, 1536),
    ("docs/screenshots/store/ipad-02-detail.jpg", 2048, 1536),
    ("docs/screenshots/store/ipad-03-profile.jpg", 2048, 1536),
    ("docs/screenshots/store/ipad-04-novel-bilingual.jpg", 2048, 1536),
]

APP_LOCALIZED_DESCRIPTION = (
    "Native Swift Pixiv client for iPhone and iPad, built for Liquid Glass.\n\n"
    "Features:\n"
    "- Pure Swift UI, true-black Dark Mode, and iPad layouts\n"
    "- Illustrations, manga, auto-playing Ugoira, rankings, and 10+ Pixivision article formats\n"
    "- Popularity-estimated search for non-premium accounts, plus AI and bookmark filters\n"
    "- CoreText light novel reader with page-turn animations and bilingual reading\n"
    "- Offline system translation and optional OpenAI-compatible AI translation\n"
    "- Reverse image search via SauceNAO, Ascii2D, and Trace.moe\n"
    "- Blur/hide content filters, Face ID lock, and local browsing stats\n\n"
    "Requires iOS / iPadOS 26.0+. Free and open source under GNU GPL v3."
)

APP_PERMISSIONS = {
    "entitlements": [
        "com.apple.security.application-groups",
    ],
    "privacy": {
        "NSPhotoLibraryUsageDescription": (
            "Access your Photo Library to save artworks, organize albums, and pick images for reverse image search."
        ),
        "NSPhotoLibraryAddUsageDescription": (
            "Save illustrations and manga pages directly to your Photo Library."
        ),
        "NSCameraUsageDescription": (
            "Take a photo to run reverse image search via SauceNAO, Ascii2D, or Trace.moe."
        ),
        "NSFaceIDUsageDescription": (
            "Protect your app, browsing history, and local statistics with Face ID."
        ),
    },
}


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


def _verify_repo_assets(repo_root: Path = REPO_ROOT) -> None:
    required_assets = [
        ICON_IMAGE_FILE,
        HEADER_IMAGE_FILE,
        *(rel_path for rel_path, _, _ in IPHONE_SCREENSHOTS),
        *(rel_path for rel_path, _, _ in IPAD_SCREENSHOTS),
    ]
    missing = [rel_path for rel_path in required_assets if not (repo_root / rel_path).is_file()]
    if missing:
        raise FileNotFoundError(
            "Missing referenced SideStore asset file(s) in repository: " + ", ".join(missing)
        )


def generate_source_multi(entries, repository: str, default_branch: str) -> dict:
    if not entries:
        raise ValueError("At least one (release, ipa_path) entry is required")

    _verify_repo_assets()

    owner, repo = repository.lower().split("/")
    raw_url = f"https://raw.githubusercontent.com/{repository}/refs/heads"
    branch_url = f"{raw_url}/{quote(default_branch)}"
    repo_url = f"https://github.com/{repository}"
    icon_url = f"{branch_url}/{ICON_IMAGE_FILE}"
    header_url = f"{branch_url}/{HEADER_IMAGE_FILE}"

    iphone_screenshots = [
        {
            "imageURL": f"{branch_url}/{rel_path}",
            "width": width,
            "height": height,
        }
        for rel_path, width, height in IPHONE_SCREENSHOTS
    ]
    ipad_screenshots = [
        {
            "imageURL": f"{branch_url}/{rel_path}",
            "width": width,
            "height": height,
        }
        for rel_path, width, height in IPAD_SCREENSHOTS
    ]
    legacy_screenshot_urls = [item["imageURL"] for item in iphone_screenshots]

    bundle_identifier = None
    versions = []
    seen_keys = set()

    for release, ipa_path in entries:
        bundle_id, version_entry = _build_version_entry(release, ipa_path)
        if bundle_identifier is None:
            bundle_identifier = bundle_id
        elif bundle_id != bundle_identifier:
            raise ValueError(
                f"Inconsistent CFBundleIdentifier in {ipa_path} "
                f"(version {version_entry['version']}): expected '{bundle_identifier}', got '{bundle_id}'"
            )
        dedup_key = (version_entry["version"], version_entry["buildVersion"])
        if dedup_key in seen_keys:
            continue
        seen_keys.add(dedup_key)
        versions.append(version_entry)
        if len(versions) >= MAX_HISTORY_VERSIONS:
            break

    latest = versions[0]
    latest_news = [
        {
            "title": f"PixAP {latest['version']}",
            "identifier": f"pixap-release-{latest['version']}-{latest['buildVersion']}",
            "caption": f"PixAP {latest['version']} is out.",
            "date": latest["date"],
            "tintColor": BRAND_TINT_COLOR,
            "imageURL": header_url,
            "notify": False,
            "url": f"{repo_url}/releases/latest",
            "appID": bundle_identifier,
        }
    ]

    return {
        "name": "PixAP",
        "subtitle": "Native Swift Pixiv client for iPhone and iPad.",
        "description": "Official release source for PixAP, a free open-source Swift Pixiv client for iOS and iPadOS 26+.",
        "identifier": f"com.{owner}.{repo}.source",
        "sourceURL": f"{raw_url}/sidestore/sidestore.json",
        "website": repo_url,
        "iconURL": icon_url,
        "headerURL": header_url,
        "tintColor": BRAND_TINT_COLOR,
        "fediUsername": FEDI_USERNAME,
        "featuredApps": [bundle_identifier],
        "apps": [
            {
                "name": "PixAP",
                "bundleIdentifier": bundle_identifier,
                "developerName": "Duke486",
                "subtitle": "Native Swift Pixiv client for iPhone and iPad.",
                "localizedDescription": APP_LOCALIZED_DESCRIPTION,
                "iconURL": icon_url,
                "tintColor": BRAND_TINT_COLOR,
                "category": APP_CATEGORY,
                "screenshots": {
                    "iphone": iphone_screenshots,
                    "ipad": ipad_screenshots,
                },
                "screenshotURLs": legacy_screenshot_urls,
                "appPermissions": APP_PERMISSIONS,
                # Flat latest-version fields alongside `versions` for full ecosystem compatibility
                # (SideStore, AltStore, Feather, ESign, Scarlet, LiveContainer, appdb).
                "version": latest["version"],
                "buildVersion": latest["buildVersion"],
                "date": latest["date"],
                "versionDate": latest["versionDate"],
                "minOSVersion": latest["minOSVersion"],
                "versionDescription": latest["localizedDescription"],
                "downloadURL": latest["downloadURL"],
                "size": latest["size"],
                "versions": versions,
            }
        ],
        "news": latest_news,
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
