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
    "- Multi-dimensional tag, AI, and bookmark filtering across artworks and novels\n"
    "- CoreText light novel reader with page-turn animations and bilingual reading\n"
    "- Offline system translation and optional custom AI translation\n"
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


_LANG_HEADING_ALIASES = {
    "en": "en-US",
    "en-us": "en-US",
    "en-gb": "en-US",
    "english": "en-US",
    "zh": "zh-CN",
    "zh-cn": "zh-CN",
    "zh-hans": "zh-CN",
    "zh-sg": "zh-CN",
    "简体中文": "zh-CN",
    "中文": "zh-CN",
    "中文（简体）": "zh-CN",
    "中文(简体)": "zh-CN",
    "zh-tw": "zh-TW",
    "zh-hant": "zh-TW",
    "zh-hk": "zh-TW",
    "zh-mo": "zh-TW",
    "繁體中文": "zh-TW",
    "繁体中文": "zh-TW",
    "中文（繁體）": "zh-TW",
    "中文(繁體)": "zh-TW",
    "ja": "ja",
    "ja-jp": "ja",
    "jp": "ja",
    "japanese": "ja",
    "日本語": "ja",
    "日文": "ja",
    "ko": "ko",
    "ko-kr": "ko",
    "kr": "ko",
    "korean": "ko",
    "한국어": "ko",
    "韩文": "ko",
    "韓文": "ko",
}


def _normalize_lang_heading(raw: str):
    trimmed = raw.strip()
    if not trimmed:
        return None
    base = re.split(r"[（(]", trimmed, maxsplit=1)[0].strip()
    for candidate in (trimmed, base):
        key = candidate.strip().lower().replace("_", "-")
        if key in _LANG_HEADING_ALIASES:
            return _LANG_HEADING_ALIASES[key]
    return None


_MACOS_SUBSECTION_RE = re.compile(
    r"^(?:macos|mac\s+os|mac\b)(?:\s|[（(：:\-—]|$)",
    re.IGNORECASE,
)


def _strip_macos_notice_subsections(text: str) -> str:
    """Remove macOS-only notice subsections (e.g. `### macOS (Limited Support)`) from iOS/iPadOS store release notes."""
    if not text:
        return ""
    lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    kept: list[str] = []
    fence_char = None
    skip_heading_level = None

    for line in lines:
        stripped = line.strip()
        if stripped.startswith("```") or stripped.startswith("~~~"):
            ch = stripped[0]
            fence_char = None if fence_char == ch else (ch if fence_char is None else fence_char)
            if skip_heading_level is None:
                kept.append(line)
            continue

        if fence_char is None:
            heading_match = re.match(r"^(#{1,6})\s+(.+)$", stripped)
            if heading_match:
                level = len(heading_match.group(1))
                title = heading_match.group(2).strip()
                if skip_heading_level is not None and level <= skip_heading_level:
                    skip_heading_level = None
                if skip_heading_level is None and _MACOS_SUBSECTION_RE.match(title):
                    skip_heading_level = level
                    continue

        if skip_heading_level is None:
            kept.append(line)

    while kept and not kept[0].strip():
        kept.pop(0)
    while kept and (not kept[-1].strip() or re.fullmatch(r"[-*_ ]{3,}", kept[-1].strip())):
        kept.pop()
    return "\n".join(kept).strip()


def _extract_store_release_notes(body: str) -> str:
    """Return the English section when a release body uses multi-language headings; otherwise keep body as-is."""
    if not body:
        return ""
    lines = body.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    sections: dict[str, list[str]] = {}
    current_lang = None
    fence_char = None

    for line in lines:
        stripped = line.strip()
        if stripped.startswith("```") or stripped.startswith("~~~"):
            ch = stripped[0]
            fence_char = None if fence_char == ch else (ch if fence_char is None else fence_char)
            if current_lang is not None:
                sections[current_lang].append(line)
            continue
        if fence_char is None:
            match = re.match(r"^#{1,2}\s+(.+)$", stripped)
            if match:
                lang = _normalize_lang_heading(match.group(1))
                if lang is not None:
                    current_lang = lang
                    sections.setdefault(lang, [])
                    continue
        if current_lang is not None:
            sections[current_lang].append(line)

    cleaned: dict[str, str] = {}
    for lang, sec_lines in sections.items():
        while sec_lines and not sec_lines[0].strip():
            sec_lines.pop(0)
        while sec_lines and (not sec_lines[-1].strip() or re.fullmatch(r"[-*_ ]{3,}", sec_lines[-1].strip())):
            sec_lines.pop()
        text = "\n".join(sec_lines).strip()
        if text:
            cleaned[lang] = text

    if len(cleaned) >= 2 and "en-US" in cleaned:
        return _strip_macos_notice_subsections(cleaned["en-US"])
    return _strip_macos_notice_subsections(body.strip())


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
        "localizedDescription": _extract_store_release_notes(release.get("body") or ""),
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
