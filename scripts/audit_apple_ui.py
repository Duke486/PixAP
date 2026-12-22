"""Audit pure-Swift Apple UI and architecture guardrails in PixAP sources."""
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
    "flutter_imports": (
        r"\bimport\s+Flutter\b",
        ("ios/PixAP", "macos/PixAPMac", "Packages/PixAPCore/Sources"),
        "*.swift",
        (),
    ),
    "uikit_in_macos": (
        r"\bimport\s+UIKit\b",
        ("macos/PixAPMac",),
        "*.swift",
        (),
    ),
    "method_channel_rpc": (
        r"\.invokeMethod\s*\(",
        ("ios/PixAP", "macos/PixAPMac", "Packages/PixAPCore/Sources"),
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
    "raw_flutter_defaults_in_ui": (
        r'UserDefaults\.standard\.\w+\(forKey:\s*"flutter\.',
        ("ios/PixAP", "macos/PixAPMac"),
        "*.swift",
        (),
    ),
    "json_bridge_roundtrip": (
        r"JSONSerialization\.isValidJSONObject",
        ("ios/PixAP",),
        "*.swift",
        ("Features/Translation",),
    ),
    "legacy_runner_refs": (
        r"\bios/Runner\b",
        ("ios/PixAP", "Packages/PixAPCore/Sources", "docs/build-workflows"),
        "*",
        ("Assets.xcassets",),
    ),
}

# Anti-Spaghetti Ratchet patterns (DesignSystem/ excluded so shared primitives stay allowed).
DUPLICATE_PATTERNS: dict[str, str] = {
    "configureCircleGlassButton": r"func\s+configureCircleGlassButton\s*\(",
    "local_flow_layout": r"struct\s+\w*FlowLayout\s*:\s*Layout\b",
    "flutter_nsfw_display_mode": r"flutter\.nsfw_display_mode",
}

MULTI_VC_RE = re.compile(r"\bclass\s+\w+\s*:\s*UIViewController\b")
DECISION_COMMENT_RE = re.compile(r"//+\s*用户决策：")
LIQUID_GLASS_HEADER_GUARD_RE = re.compile(r"//+\s*(?:用户决策：|视觉设计铁律（用户明确要求)")
DECISION_ANCHOR_WINDOW = 15

# (anchor display name, code symbols checked for `// 用户决策：` within ±15 lines)
# `AppleThemeTokens` checks both the type name and `pixapGroupedBackground` (the OLED
# pure-black surface token defined inside `AppleThemeTokens.swift`).
DECISION_ANCHORS: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("LiquidGlassSegmentedControl", ("LiquidGlassSegmentedControl",)),
    ("anchorCurrentSpread", ("anchorCurrentSpread",)),
    ("clientTimeAndHash", ("clientTimeAndHash",)),
    ("checkWithOutcome", ("checkWithOutcome",)),
    ("AppleThemeTokens", ("AppleThemeTokens", "pixapGroupedBackground")),
    ("restoreSnapshotIfAvailable", ("restoreSnapshotIfAvailable",)),
    ("widgetNsfwPolicy", ("widgetNsfwPolicy",)),
)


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
    for required in ("ios/PixAP.xcworkspace", "ios/PixAP", "Packages/PixAPCore/Sources"):
        if not (ROOT / required).exists():
            issues.append(f"missing required pure-Swift path: {required}")
    if (ROOT / "ios/Runner").exists():
        issues.append("legacy ios/Runner directory still exists")
    return issues


def check_ratchets(ratchet_cfg: dict) -> tuple[dict, list[str], dict[str, list[str]]]:
    swift_files = _iter_swift_files(SWIFT_SOURCE_ROOTS)
    issues: list[str] = []
    details: dict[str, list[str]] = {}

    # 1. File line ceilings (default <= 1000 lines; legacy files <= ceiling in baseline)
    default_max = int(ratchet_cfg.get("default_max_file_lines", 1000))
    ceilings: dict[str, int] = {
        str(k): int(v) for k, v in ratchet_cfg.get("file_line_ceilings", {}).items()
    }
    over_default_count = 0
    line_violations: list[str] = []
    for rel, lines in swift_files:
        line_count = len(lines)
        if line_count > default_max:
            over_default_count += 1
        limit = ceilings.get(rel, default_max)
        if line_count > limit:
            msg = f"file_line_ceilings: {rel} has {line_count} lines (limit {limit})"
            issues.append(msg)
            line_violations.append(msg)
    if line_violations:
        details["file_line_ceilings"] = line_violations

    # 2. Multi-UIViewController files ratchet (ios/PixAP)
    raw_multi_vc = ratchet_cfg.get("multi_vc_files", {})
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
            if isinstance(raw_multi_vc, dict):
                if rel not in raw_multi_vc:
                    issues.append(
                        f"multi_vc_files: new multi-UIViewController file {rel} declares {vc_count} subclasses (limit 1)"
                    )
                elif vc_count > int(raw_multi_vc[rel]):
                    issues.append(
                        f"multi_vc_files: {rel} declares {vc_count} UIViewController subclasses (limit {raw_multi_vc[rel]})"
                    )
            elif rel not in raw_multi_vc:
                issues.append(
                    f"multi_vc_files: new multi-UIViewController file {rel} declares {vc_count} subclasses (limit 1)"
                )

    # 3. Duplicate UI component regex ratchet (excluding DesignSystem/)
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

    # 4. Critical `// 用户决策：` anchor guard (±15 lines)
    anchor_status: dict[str, bool] = {}
    for anchor_name, symbols in DECISION_ANCHORS:
        sym_re = re.compile(r"\b(?:" + "|".join(re.escape(s) for s in symbols) + r")\b")
        found_symbol = False
        guarded = False
        for _rel, lines in swift_files:
            for idx, line in enumerate(lines):
                if _is_comment_line(line):
                    continue
                if sym_re.search(line):
                    found_symbol = True
                    lo = max(0, idx - DECISION_ANCHOR_WINDOW)
                    hi = min(len(lines), idx + DECISION_ANCHOR_WINDOW + 1)
                    if any(DECISION_COMMENT_RE.search(lines[j]) for j in range(lo, hi)):
                        guarded = True
                        break
            if guarded:
                break
        anchor_status[anchor_name] = guarded
        if not found_symbol:
            issues.append(f"decision_anchors: symbol '{anchor_name}' not found in Swift sources")
        elif not guarded:
            issues.append(
                f"decision_anchors: '{anchor_name}' missing '// 用户决策：' within ±{DECISION_ANCHOR_WINDOW} lines"
            )

    # Also protect the class-level Liquid Glass header invariant inside LiquidGlassSegmentedControl.swift.
    lg_path = ROOT / "ios/PixAP/DesignSystem/LiquidGlassSegmentedControl.swift"
    if lg_path.is_file():
        lg_lines = lg_path.read_text(encoding="utf-8", errors="ignore").splitlines()
        lg_decl_idx = next(
            (i for i, l in enumerate(lg_lines) if not _is_comment_line(l) and "class LiquidGlassSegmentedControl" in l),
            None,
        )
        if lg_decl_idx is None:
            issues.append("decision_anchors: LiquidGlassSegmentedControl class declaration missing")
        else:
            lo = max(0, lg_decl_idx - DECISION_ANCHOR_WINDOW)
            hi = min(len(lg_lines), lg_decl_idx + DECISION_ANCHOR_WINDOW + 1)
            if not any(LIQUID_GLASS_HEADER_GUARD_RE.search(lg_lines[j]) for j in range(lo, hi)):
                issues.append(
                    "decision_anchors: LiquidGlassSegmentedControl.swift missing header guardrail comment"
                )

    # 5. Orphan Localizable.xcstrings key ratchet
    xcstrings_path = ROOT / L10N_STRINGS_REL_PATH
    orphan_keys: list[str] = []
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
        orphan_keys = [key for key in all_keys if f'"{key}"' not in corpus]
        orphan_limit = int(ratchet_cfg.get("orphan_l10n_keys", 0))
        details["orphan_l10n_keys"] = orphan_keys
        if len(orphan_keys) > orphan_limit:
            issues.append(
                f"orphan_l10n_keys: {len(orphan_keys)} exceeds {orphan_limit}"
            )

    summary = {
        "files_over_default_limit": over_default_count,
        "multi_vc_files": len(multi_vc_found),
        "duplicate_patterns": dup_counts,
        "decision_anchors_ok": all(anchor_status.values()),
        "orphan_l10n_keys": len(orphan_keys),
    }
    return summary, issues, details


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--final", action="store_true", help="require every zero-tolerance rule count to be zero")
    parser.add_argument("--verbose", action="store_true", help="print matching file and line details")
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

    # Anti-Spaghetti Ratchets run ALWAYS (both with and without --final).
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
        if prefix in ratchet_details and prefix != "file_line_ceilings":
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
