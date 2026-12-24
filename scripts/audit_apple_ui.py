"""Audit pure-Swift Apple UI, platform boundaries, and anti-spaghetti guardrails in PixAP."""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

SWIFT_SOURCE_ROOTS: tuple[str, ...] = ("ios/PixAP", "macos/PixAPMac", "Packages/PixAPCore/Sources")
L10N_STRINGS_REL_PATH = "Packages/PixAPCore/Sources/PixAPCore/Resources/Localizable.xcstrings"
L10N_SEARCH_ROOTS: tuple[str, ...] = ("ios", "macos/PixAPMac", "Packages/PixAPCore/Sources")

# (regex pattern, relative source roots, file glob, excluded path parts / filenames)
RULES: dict[str, tuple[str, tuple[str, ...], str, tuple[str, ...]]] = {
    "uikit_in_macos": (
        r"\bimport\s+UIKit\b",
        ("macos/PixAPMac",),
        "*.swift",
        (),
    ),
    "raw_segmented_control": (
        r"\bUISegmentedControl\s*\(",
        ("ios/PixAP", "Packages/PixAPCore/Sources"),
        "*.swift",
        ("LiquidGlassSegmentedControl.swift",),
    ),
    "swiftui_segmented_picker": (
        r"\.pickerStyle\(\s*\.segmented\s*\)",
        ("ios/PixAP", "Packages/PixAPCore/Sources"),
        "*.swift",
        (),
    ),
    "legacy_flutter_bridge": (
        r"\bimport\s+Flutter\b|\.invokeMethod\s*\(|\bios/Runner\b",
        ("ios/PixAP", "macos/PixAPMac", "Packages/PixAPCore/Sources"),
        "*.swift",
        (),
    ),
}

# Shared UI primitive deduplication patterns (DesignSystem/ excluded so canonical definitions stay allowed).
DUPLICATE_PATTERNS: dict[str, str] = {
    "configureCircleGlassButton": r"func\s+configureCircleGlassButton\s*\(",
    "local_flow_layout": r"struct\s+\w*FlowLayout\s*:\s*Layout\b",
}

MULTI_VC_RE = re.compile(r"\bclass\s+\w+\s*:\s*UIViewController\b")


def _is_excluded(path: Path, exclusions: tuple[str, ...]) -> bool:
    posix = path.as_posix()
    return any(excl in posix or path.name == excl for excl in exclusions)


def _is_comment_line(line: str) -> bool:
    stripped = line.lstrip()
    return stripped.startswith("//") or stripped.startswith("/*") or stripped.startswith("*")


def _iter_swift_files(roots: tuple[str, ...]) -> list[tuple[str, list[str]]]:
    loaded: list[tuple[str, list[str]]] = []
    for rel_dir in roots:
        base = ROOT / rel_dir
        if not base.exists():
            continue
        for path in sorted(base.rglob("*.swift")):
            if not path.is_file():
                continue
            rel = path.relative_to(ROOT).as_posix()
            lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
            loaded.append((rel, lines))
    return loaded


def scan() -> tuple[dict[str, int], dict[str, list[str]]]:
    counts: dict[str, int] = {}
    findings: dict[str, list[str]] = {}
    for key, (pattern, dirs, file_glob, exclusions) in RULES.items():
        regex = re.compile(pattern)
        total = 0
        hits: list[str] = []
        for rel_dir in dirs:
            base = ROOT / rel_dir
            if not base.exists():
                continue
            for path in sorted(base.rglob(file_glob)):
                if not path.is_file() or _is_excluded(path, exclusions):
                    continue
                text = path.read_text(encoding="utf-8", errors="ignore")
                for lineno, line in enumerate(text.splitlines(), start=1):
                    if _is_comment_line(line):
                        continue
                    matches = regex.findall(line)
                    if matches:
                        total += len(matches)
                        rel = path.relative_to(ROOT).as_posix()
                        hits.append(f"{rel}:{lineno}: {line.strip()}")
        counts[key] = total
        findings[key] = hits
    return counts, findings


def check_layout() -> list[str]:
    issues: list[str] = []
    required_paths = (
        "ios/PixAP.xcodeproj",
        "ios/PixAP",
        "ios/PixAP/DesignSystem/LiquidGlassSegmentedControl.swift",
        "macos/PixAPMac",
        "Packages/PixAPCore/Sources",
    )
    for required in required_paths:
        if not (ROOT / required).exists():
            issues.append(f"missing required pure-Swift path: {required}")
    if (ROOT / "ios/Runner").exists():
        issues.append("legacy ios/Runner directory still exists")
    return issues


def check_ratchets(ratchet_cfg: dict) -> tuple[dict, list[str], dict[str, list[str]]]:
    swift_files = _iter_swift_files(SWIFT_SOURCE_ROOTS)
    swift_file_set = {rel for rel, _ in swift_files}
    issues: list[str] = []
    details: dict[str, list[str]] = {}

    # 0. Prevent deleted / ghost file paths from rotting in baseline JSON.
    raw_multi_vc = ratchet_cfg.get("multi_vc_files", {})
    multi_vc_cfg: dict[str, int] = (
        {str(k): int(v) for k, v in raw_multi_vc.items()} if isinstance(raw_multi_vc, dict) else {}
    )
    stale_entries = sorted(set(multi_vc_cfg.keys()) - swift_file_set)
    if stale_entries:
        details["stale_baseline_entries"] = stale_entries
        for stale in stale_entries:
            issues.append(f"stale_baseline_entries: '{stale}' no longer exists on disk; remove it from apple_ui_baseline.json")

    # 1. Non-blocking file size advisory only (no hard line cap, no per-file ceiling whitelist).
    #    Files should be organized by cohesive responsibility, never artificially split for a line count.
    soft_warn = int(ratchet_cfg.get("soft_warn_file_lines", 1000))
    over_soft_warn: list[str] = []
    for rel, lines in swift_files:
        line_count = len(lines)
        if line_count > soft_warn:
            over_soft_warn.append(f"{rel} ({line_count} lines)")
    if over_soft_warn:
        details["soft_warn_files"] = over_soft_warn

    # 2. Multi-UIViewController files ratchet (ios/PixAP)
    multi_vc_found: dict[str, int] = {}
    for rel, lines in swift_files:
        if not rel.startswith("ios/PixAP/"):
            continue
        vc_count = sum(
            len(MULTI_VC_RE.findall(line))
            for line in lines
            if not _is_comment_line(line)
        )
        if vc_count > 1:
            multi_vc_found[rel] = vc_count
            if rel not in multi_vc_cfg:
                issues.append(
                    f"multi_vc_files: new multi-UIViewController file {rel} declares {vc_count} subclasses (limit 1)"
                )
            elif vc_count > multi_vc_cfg[rel]:
                issues.append(
                    f"multi_vc_files: {rel} declares {vc_count} UIViewController subclasses (limit {multi_vc_cfg[rel]})"
                )

    # 3. Duplicate UI primitive regex ratchet (excluding DesignSystem/ & canonical Mac contracts)
    dup_limits: dict[str, int] = {
        str(k): int(v) for k, v in ratchet_cfg.get("duplicate_patterns", {}).items()
    }
    dup_counts: dict[str, int] = {}
    for key, pattern in DUPLICATE_PATTERNS.items():
        regex = re.compile(pattern)
        hits: list[str] = []
        total = 0
        for rel, lines in swift_files:
            if "DesignSystem/" in rel or rel.endswith("Components/MacFeedContracts.swift"):
                continue
            for lineno, line in enumerate(lines, start=1):
                if _is_comment_line(line):
                    continue
                matches = regex.findall(line)
                if matches:
                    total += len(matches)
                    hits.append(f"{rel}:{lineno}: {line.strip()}")
        dup_counts[key] = total
        details[f"duplicate_patterns.{key}"] = hits
        limit = dup_limits.get(key, 0)
        if total > limit:
            issues.append(f"duplicate_patterns.{key}: {total} exceeds {limit}")

    # 4. Orphan Localizable.xcstrings key ratchet (supports explicit dynamic prefix / key exemptions)
    xcstrings_path = ROOT / L10N_STRINGS_REL_PATH
    orphan_keys: list[str] = []
    allowed_dyn_prefixes = tuple(str(p) for p in ratchet_cfg.get("allowed_dynamic_l10n_prefixes", []))
    allowed_dyn_keys = {str(k) for k in ratchet_cfg.get("allowed_dynamic_l10n_keys", [])}
    if not xcstrings_path.is_file():
        issues.append(f"orphan_l10n_keys: missing {L10N_STRINGS_REL_PATH}")
    else:
        xc_data = json.loads(xcstrings_path.read_text(encoding="utf-8"))
        all_keys = sorted(xc_data.get("strings", {}).keys())
        corpus_chunks: list[str] = []
        for rel_dir in L10N_SEARCH_ROOTS:
            base = ROOT / rel_dir
            if not base.exists():
                continue
            for path in sorted(base.rglob("*.swift")):
                if path.is_file():
                    corpus_chunks.append(path.read_text(encoding="utf-8", errors="ignore"))
        corpus = "\n".join(corpus_chunks)
        for key in all_keys:
            if key in allowed_dyn_keys or (allowed_dyn_prefixes and key.startswith(allowed_dyn_prefixes)):
                continue
            if f'"{key}"' not in corpus:
                orphan_keys.append(key)
        orphan_limit = int(ratchet_cfg.get("orphan_l10n_keys", 0))
        details["orphan_l10n_keys"] = orphan_keys
        if len(orphan_keys) > orphan_limit:
            issues.append(
                f"orphan_l10n_keys: {len(orphan_keys)} exceeds {orphan_limit}"
            )

    summary = {
        "files_over_soft_warn": len(over_soft_warn),
        "multi_vc_files": len(multi_vc_found),
        "duplicate_patterns": dup_counts,
        "orphan_l10n_keys": len(orphan_keys),
        "stale_baseline_entries": len(stale_entries),
    }
    return summary, issues, details


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--final", action="store_true", help="require every zero-tolerance rule count to be zero")
    parser.add_argument("--verbose", action="store_true", help="print matching file, soft warning, and line details")
    args = parser.parse_args()

    layout_issues = check_layout()
    counts, findings = scan()
    print(json.dumps(counts, indent=2))

    baseline = Path(__file__).with_name("apple_ui_baseline.json")
    baseline_data = json.loads(baseline.read_text(encoding="utf-8"))
    limits = {k: int(v) for k, v in baseline_data.items() if k != "ratchets"}
    if args.final:
        limits = dict.fromkeys(counts, 0)

    broken = [key for key, count in counts.items() if count > limits.get(key, 0)]

    ratchet_summary, ratchet_issues, ratchet_details = check_ratchets(
        baseline_data.get("ratchets", {})
    )
    print("ratchets:", json.dumps(ratchet_summary, indent=2))

    for issue in layout_issues:
        print(f"layout: {issue}")
    for key in broken:
        print(f"{key}: {counts[key]} exceeds {limits.get(key, 0)}")
        for hit in findings.get(key, [])[:20]:
            print(f"  - {hit}")
    for issue in ratchet_issues:
        print(f"ratchet: {issue}")
        prefix = issue.split(":", 1)[0]
        if prefix in ratchet_details:
            for hit in ratchet_details[prefix][:20]:
                print(f"  - {hit}")

    if args.verbose and not broken and not ratchet_issues:
        for key, hits in findings.items():
            for hit in hits:
                print(f"[{key}] {hit}")
        for key, hits in ratchet_details.items():
            for hit in hits:
                print(f"[ratchet:{key}] {hit}")

    raise SystemExit(bool(broken or layout_issues or ratchet_issues))
