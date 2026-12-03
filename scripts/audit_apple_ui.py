"""Audit pure-Swift Apple UI and architecture guardrails in PixAP sources."""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# (regex pattern, relative source roots, excluded path parts / filenames)
RULES = {
    "flutter_imports": (
        r"\bimport\s+Flutter\b",
        ("ios/PixAP", "Packages/PixAPCore/Sources"),
        (),
    ),
    "method_channel_rpc": (
        r"\.invokeMethod\s*\(",
        ("ios/PixAP", "Packages/PixAPCore/Sources"),
        (),
    ),
    "raw_segmented_control": (
        r"\bUISegmentedControl\s*\(",
        ("ios/PixAP", "Packages/PixAPCore/Sources"),
        ("LiquidGlassSegmentedControl.swift",),
    ),
    "raw_flutter_defaults_in_ui": (
        r'UserDefaults\.standard\.\w+\(forKey:\s*"flutter\.',
        ("ios/PixAP",),
        (),
    ),
    "json_bridge_roundtrip": (
        r"JSONSerialization\.isValidJSONObject",
        ("ios/PixAP",),
        ("Features/Translation",),
    ),
}


def _is_excluded(path: Path, exclusions: tuple[str, ...]) -> bool:
    posix = path.as_posix()
    return any(excl in posix or path.name == excl for excl in exclusions)


def scan() -> dict[str, int]:
    counts: dict[str, int] = {}
    for key, (pattern, dirs, exclusions) in RULES.items():
        regex = re.compile(pattern)
        total = 0
        for rel_dir in dirs:
            base = ROOT / rel_dir
            if not base.exists():
                continue
            for path in sorted(base.rglob("*.swift")):
                if _is_excluded(path, exclusions):
                    continue
                total += len(regex.findall(path.read_text(encoding="utf-8", errors="ignore")))
        counts[key] = total
    return counts


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--final", action="store_true", help="require every count to be zero")
    parser.add_argument("--phase", type=int, choices=range(6), default=0, help="optional phase gate (5 == --final)")
    args = parser.parse_args()

    counts = scan()
    print(json.dumps(counts, indent=2))

    baseline = Path(__file__).with_name("apple_ui_baseline.json")
    limits = json.loads(baseline.read_text(encoding="utf-8"))
    limits["flutter_imports"] = 0
    limits["raw_segmented_control"] = 0

    if args.final or args.phase == 5:
        limits = dict.fromkeys(counts, 0)

    broken = [key for key, count in counts.items() if count > limits.get(key, 0)]
    for key in broken:
        print(f"{key}: {counts[key]} exceeds {limits.get(key, 0)}")
    raise SystemExit(bool(broken))
