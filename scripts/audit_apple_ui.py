"""Count prohibited UI patterns in production Dart and iOS Runner sources."""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RULES = {
    "embedded_views": r"\bUiKitView\s*\(",
    "hidden_route_controls": r"ModalRoute\.isCurrentOf\([^)]*\)\s*==\s*false\)\s*\{?\s*return\s+(?:const\s+)?SizedBox\.shrink",
    "zero_transitions": r"\b(?:transitionDuration|reverseTransitionDuration):\s*Duration\.zero",
    "protected_members": r"invalid_use_of_protected_member",
    "legacy_effects": r"\b(?:HomeAurora|CardReflection|FadingBackdrop)\b",
    "fab_drawer": r"\b(?:FloatingActionButton\b|Drawer\s*\()",
    "drawers": r"\bDrawer\s*\(",
    "tab_sidebar": r"\.tabSidebar\b",
    "dialogs": r"\b(?:AlertDialog|SimpleDialog|GlassChoiceDialog)\s*\(",
    "toast": r"\bBotToast\.",
    "progress": r"\bCircularProgressIndicator\b",
    "ink": r"\bInkWell\s*\(",
    "material_icons": r"\bIcons\.",
    "gradient_masks": r"\bCAGradientLayer(?:\.self|\s*\()",
    "form_control": r"GlassFormControl|pixez/formControl",
    "rail_backdrop_channels": r"pixez/(?:glassRail|fadingBackdrop)",
    "more_surface": r"\bMorePageSurface\b",
}

def scan():
    files = sorted((ROOT / 'lib').rglob('*.dart')) + sorted((ROOT / 'ios/Runner').rglob('*.swift'))
    sources = [path.read_text() for path in files]
    return {key: sum(len(re.findall(pattern, src)) for src in sources)
            for key, pattern in RULES.items()}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--final', action='store_true', help='require every count to be zero')
    parser.add_argument('--phase', type=int, choices=range(6), default=0)
    args = parser.parse_args()
    counts = scan()
    print(json.dumps(counts, indent=2))
    baseline = Path(__file__).with_name('apple_ui_baseline.json')
    limits = json.loads(baseline.read_text())
    limits['zero_transitions'] = 0
    if args.phase >= 1:
        limits['rail_backdrop_channels'] = 0
        limits['gradient_masks'] = 0
    if args.phase >= 2:
        limits.update(embedded_views=2, hidden_route_controls=0, form_control=0, drawers=0, tab_sidebar=0,
                      more_surface=0, dialogs=15, toast=40, progress=15, ink=30,
                      material_icons=150, fab_drawer=7)
    if args.phase >= 4:
        limits['protected_members'] = 0
    if args.final or args.phase == 5:
        limits = dict.fromkeys(limits, 0)
    broken = [key for key, count in counts.items() if count > limits[key]]
    for key in broken:
        print(f'{key}: {counts[key]} exceeds {limits[key]}')
    raise SystemExit(bool(broken))
