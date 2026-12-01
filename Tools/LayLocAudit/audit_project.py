"""Comprehensive static project auditor for LayLoc iOS + Bridge deliverables."""

from __future__ import annotations

import json
import plistlib
import re
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parents[2]


def check_balanced_delimiters(text: str) -> list[str]:
    errors: list[str] = []
    stack: list[tuple[str, int]] = []
    pairs = {"(": ")", "[": "]", "{": "}"}
    closing = {v: k for k, v in pairs.items()}
    in_line_comment = False
    in_block_comment = False
    in_str = False
    raw_hashes = 0
    escaped = False
    line = 1
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if ch == "\n":
            line += 1
            in_line_comment = False
            escaped = False
            i += 1
            continue
        if in_line_comment:
            i += 1
            continue
        if in_block_comment:
            if ch == "*" and nxt == "/":
                in_block_comment = False
                i += 2
                continue
            i += 1
            continue
        if in_str:
            if raw_hashes > 0:
                if ch == '"' and text[i + 1 : i + 1 + raw_hashes] == "#" * raw_hashes:
                    in_str = False
                    i += 1 + raw_hashes
                    raw_hashes = 0
                    continue
                i += 1
                continue
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_str = False
            i += 1
            continue

        if ch == "/" and nxt == "/":
            in_line_comment = True
            i += 2
            continue
        if ch == "/" and nxt == "*":
            in_block_comment = True
            i += 2
            continue
        if ch == "#":
            j = i
            while j < n and text[j] == "#":
                j += 1
            if j < n and text[j] == '"':
                raw_hashes = j - i
                in_str = True
                i = j + 1
                continue
        if ch == '"':
            raw_hashes = 0
            in_str = True
            i += 1
            continue
        if ch in pairs:
            stack.append((ch, line))
        elif ch in closing:
            if not stack or stack[-1][0] != closing[ch]:
                errors.append(f"Unmatched '{ch}' at line {line}")
            else:
                stack.pop()
        i += 1
    for opener, oline in stack:
        errors.append(f"Unclosed '{opener}' from line {oline}")
    return errors


def parse_strings_file(path: Path) -> dict[str, str]:
    txt = path.read_text(encoding="utf-8")
    out: dict[str, str] = {}
    for m in re.finditer(r'^\s*"([^"]+)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;\s*$', txt, re.MULTILINE):
        out[m.group(1)] = m.group(2)
    return out


def run_audit() -> dict[str, Any]:
    issues: list[str] = []
    warnings: list[str] = []

    ios_files = sorted(
        list((ROOT / "LayLoc").rglob("*.swift"))
        + list((ROOT / "LayLoc").rglob("*.h"))
        + list((ROOT / "LayLoc").rglob("*.m"))
        + list((ROOT / "Tests").rglob("*.swift"))
    )
    for f in ios_files:
        txt = f.read_text(encoding="utf-8")
        for e in check_balanced_delimiters(txt):
            issues.append(f"{f.relative_to(ROOT)}: {e}")

        if f.suffix == ".swift":
            imports = set(re.findall(r"^\s*import\s+(\w+)", txt, re.MULTILINE))
            if ("ObservableObject" in txt or "@Published" in txt) and not ({"Combine", "SwiftUI"} & imports):
                issues.append(f"{f.relative_to(ROOT)}: Uses ObservableObject/@Published without importing Combine or SwiftUI")
            if "CLLocationCoordinate2D" in txt and "CoreLocation" not in imports:
                issues.append(f"{f.relative_to(ROOT)}: Uses CLLocationCoordinate2D without importing CoreLocation")

    bh = ROOT / "LayLoc" / "Protocol" / "ObjC" / "LayLoc-Bridging-Header.h"
    if not bh.exists():
        issues.append("Missing LayLoc-Bridging-Header.h")
    else:
        for m in re.finditer(r'#import\s+"([^"]+)"', bh.read_text(encoding="utf-8")):
            header = bh.parent / m.group(1)
            if not header.exists():
                issues.append(f"Bridging header imports missing file: {m.group(1)}")

    info_plist = ROOT / "LayLoc" / "Resources" / "Info.plist"
    try:
        plist_data = plistlib.loads(info_plist.read_bytes())
        bg_modes = plist_data.get("UIBackgroundModes", [])
        if "audio" in bg_modes:
            issues.append("Info.plist must NOT declare unused 'audio' background mode")
        if "location" not in bg_modes:
            issues.append("Info.plist missing required 'location' background mode")
    except Exception as exc:
        issues.append(f"Invalid Info.plist: {exc}")

    pbx = ROOT / "LayLoc.xcodeproj" / "project.pbxproj"
    if not pbx.exists():
        issues.append("Missing LayLoc.xcodeproj/project.pbxproj")
    else:
        try:
            pbx_data = plistlib.loads(pbx.read_bytes())
            paths_in_pbx = {
                obj.get("path")
                for obj in pbx_data.get("objects", {}).values()
                if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference"
            }
            for f in ios_files:
                rel = f.relative_to(ROOT).as_posix()
                if rel not in paths_in_pbx:
                    issues.append(f"Source file not registered in project.pbxproj: {rel}")
        except Exception as exc:
            issues.append(f"Invalid project.pbxproj: {exc}")

    zh_path = ROOT / "LayLoc" / "Resources" / "zh-Hans.lproj" / "Localizable.strings"
    en_path = ROOT / "LayLoc" / "Resources" / "en.lproj" / "Localizable.strings"
    zh_keys = set(parse_strings_file(zh_path).keys())
    en_keys = set(parse_strings_file(en_path).keys())
    if zh_keys != en_keys:
        if zh_keys - en_keys:
            issues.append(f"Keys in zh-Hans missing from en: {sorted(zh_keys - en_keys)}")
        if en_keys - zh_keys:
            issues.append(f"Keys in en missing from zh-Hans: {sorted(en_keys - zh_keys)}")

    used_keys: set[str] = set()
    for f in (ROOT / "LayLoc").rglob("*.swift"):
        txt = f.read_text(encoding="utf-8")
        used_keys.update(re.findall(r'L10n\.tr\("([^"]+)"\)', txt))
        for m in re.findall(r'(?:summaryKey|limitationsKey):\s*"([^"]+)"', txt):
            used_keys.add(m)
        for m in re.findall(r'case \.\w+:\s*return\s+"([^"]+)"', txt):
            if any(m.startswith(p) for p in ("tab.", "map.", "route.", "speed.", "appearance.", "lang.")):
                used_keys.add(m)

    missing_zh = sorted(used_keys - zh_keys)
    missing_en = sorted(used_keys - en_keys)
    if missing_zh:
        issues.append(f"Swift localization keys missing in zh-Hans: {missing_zh}")
    if missing_en:
        issues.append(f"Swift localization keys missing in en: {missing_en}")

    forbidden_patterns = [
        (r"-----BEGIN [A-Z ]*PRIVATE KEY-----", "Hardcoded PEM private key found in source"),
        (r"reukix\.dev|reloc\.cc|firebase|amplitude|mixpanel|appsflyer|googleads", "Unauthorized telemetry/ad/third-party domain reference"),
    ]
    for sdir in [ROOT / "LayLoc", ROOT / "Tools"]:
        for f in sdir.rglob("*"):
            if f.is_dir() or f.suffix.lower() in (".png", ".pyc"):
                continue
            if f.suffix.lower() in (".p7b", ".pk8", ".p12", ".mobileprovision"):
                issues.append(f"Forbidden credential artifact committed in repo: {f.relative_to(ROOT)}")
                continue
            txt = f.read_text(encoding="utf-8", errors="ignore")
            for pat, msg in forbidden_patterns:
                if f.name in ("PrivacyGuard.swift", "gpx_and_route.py", "audit_project.py"):
                    continue
                if re.search(pat, txt, re.IGNORECASE):
                    issues.append(f"{f.relative_to(ROOT)}: {msg}")

    for doc in [
        "LICENSE",
        "THIRD_PARTY_LICENSES.md",
        "PLAN.md",
        "PROGRESS.md",
        "ARCHITECTURE.md",
        "RESEARCH.md",
        "BLOCKERS.md",
        "CHANGELOG.md",
    ]:
        if not (ROOT / doc).exists():
            issues.append(f"Missing mandatory document: {doc}")

    return {
        "passed": len(issues) == 0,
        "ios_files_checked": len(ios_files),
        "zh_keys_count": len(zh_keys),
        "en_keys_count": len(en_keys),
        "used_localization_keys": len(used_keys),
        "issues": issues,
        "warnings": warnings,
    }


if __name__ == "__main__":
    report = run_audit()
    print(json.dumps(report, indent=2, ensure_ascii=False))
    raise SystemExit(0 if report["passed"] else 1)
