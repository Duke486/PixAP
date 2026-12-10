"""Audit pure-Swift Apple UI and architecture guardrails in PixAP sources."""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# (regex pattern, relative source roots, file glob, excluded path parts / filenames)
RULES: dict[str, tuple[str, tuple[str, ...], str, tuple[str, ...]]] = {
    "flutter_imports": (
        r"\bimport\s+Flutter\b",
        ("ios/PixAP", "Packages/PixAPCore/Sources"),
        "*.swift",
        (),
    ),
    "method_channel_rpc": (
        r"\.invokeMethod\s*\(",
        ("ios/PixAP", "Packages/PixAPCore/Sources"),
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
        ("ios/PixAP",),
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


def _is_excluded(path: Path, exclusions: tuple[str, ...]) -> bool:
    posix = path.as_posix()
    return any(excl in posix or path.name == excl for excl in exclusions)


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


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--final", action="store_true", help="require every count to be zero")
    parser.add_argument("--verbose", action="store_true", help="print matching file and line details")
    args = parser.parse_args()

    layout_issues = check_layout()
    counts, findings = scan()
    print(json.dumps(counts, indent=2))

    baseline = Path(__file__).with_name("apple_ui_baseline.json")
    limits = json.loads(baseline.read_text(encoding="utf-8"))
    if args.final:
        limits = dict.fromkeys(counts, 0)

    broken = [key for key, count in counts.items() if count > limits.get(key, 0)]
    for issue in layout_issues:
        print(f"layout: {issue}")
    for key in broken:
        print(f"{key}: {counts[key]} exceeds {limits.get(key, 0)}")
        for hit in findings.get(key, [])[:20]:
            print(f"  - {hit}")
    if args.verbose and not broken:
        for key, hits in findings.items():
            for hit in hits:
                print(f"[{key}] {hit}")

    raise SystemExit(bool(broken or layout_issues))
