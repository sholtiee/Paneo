#!/usr/bin/env python3
"""Regenerate Paneo.xcstrings and verify EN/RU coverage without launching Paneo."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1] / "Rectangle"
PAIRS = ROOT / "Paneo.xcstrings"
MAIN = ROOT / "mul.lproj/Main.xcstrings"
BASE = ROOT / "Localizable.xcstrings"

# A Swift string literal, including a one-level nested call in an interpolation.
# Dynamic expressions keep the fallback supplied by their author at runtime.
INTERPOLATION = re.compile(r'\\\((?:[^()]|\([^()]*\))*\)')
LITERAL = r'"((?:\\\((?:[^()]|\([^()]*\))*\)|\\.|[^"\\])*)"'
PAIR = re.compile(r'\bpaneText\s*\(\s*' + LITERAL + r'\s*,\s*' + LITERAL + r'\s*\)')
ACTION = re.compile(r'\badd\(\s*"[^"\\]+"\s*,\s*' + LITERAL + r'\s*,\s*' + LITERAL + r'\s*\)')
UI = re.compile(r'(?:\bString\(\s*localized:\s*|\b(?:Toggle|Button|accessibilityLabel|help|'
                r'Text|Label|Picker|Section|LabeledContent|NSLocalizedString)\(\s*)' + LITERAL)
FORMAT = re.compile(r'%%|%([1-9]\d*\$)?[-+#0]*\d*(?:\.\d+)?((?:hh|ll|[hljztL])?[@diuoxXfFeEgGcCsSp])')


def placeholders(value):
    sequence = 0
    tokens = Counter()
    for match in FORMAT.finditer(value):
        if match[0] == "%%":
            continue
        if not match[1]:
            sequence += 1
        position = int(match[1][:-1]) if match[1] else sequence
        tokens[(position, match[2])] += 1
    tokens["app"] = value.count("frontmost.app")
    return tokens


def decode(raw):
    return json.loads('"' + raw + '"')


def source_pairs(errors, base):
    pairs = {}
    dynamic = 0
    for path in sorted(ROOT.rglob("*.swift")):
        source = path.read_text(encoding="utf-8")
        for match in UI.finditer(source):
            raw = match[1]
            if INTERPOLATION.search(raw) or not re.search(r'[a-zA-Zа-яА-Я]', raw):
                continue
            if decode(raw) not in base:
                errors.append(f"{path.name}: missing Localizable key {raw!r}")
        patterns = [PAIR, ACTION] if path.name == "PaneExtras.swift" else [PAIR]
        for pattern in patterns:
            for match in pattern.finditer(source):
                en, ru = match.groups()
                lhs, rhs = [Counter(INTERPOLATION.findall(s)) for s in (en, ru)]
                if lhs or rhs:
                    if lhs != rhs:
                        errors.append(f"{path.name}: interpolation mismatch: {match[0]}")
                    dynamic += 1
                    continue
                en, ru = decode(en), decode(ru)
                if not en.strip() or not ru.strip():
                    errors.append(f"{path.name}: empty bilingual label: {match[0]}")
                key = en + " | " + ru
                entry = {"extractionState": "manual", "generatesSymbol": False, "localizations": {}}
                for language, value in (("en", en), ("ru", ru)):
                    entry["localizations"][language] = {
                        "stringUnit": {"state": "translated", "value": value}
                    }
                if key in pairs and pairs[key] != entry:
                    errors.append(f"Ambiguous pair key: {key}")
                pairs[key] = entry
    print(f"Paneo: {len(pairs)} static pairs, {dynamic} interpolated pairs checked")
    return pairs


def read(path):
    with path.open(encoding="utf-8") as file:
        return json.load(file)


def generated(errors, base):
    pairs = source_pairs(errors, base)
    if PAIRS.exists():
        # Keep any independently translated languages when regenerating EN/RU.
        for key, entry in read(PAIRS)["strings"].items():
            other = {lang: value for lang, value in entry["localizations"].items()
                     if lang not in ("en", "ru")}
            if other:
                pairs.setdefault(key, entry)["localizations"].update(other)
    return {"sourceLanguage": "en", "strings": dict(sorted(pairs.items())), "version": "1.0"}


def verify(path, catalog, errors):
    if catalog.get("sourceLanguage") != "en":
        errors.append(f"{path.name}: source language must be English")
    for key, entry in catalog["strings"].items():
        units = [entry.get("localizations", {}).get(lang, {}).get("stringUnit", {})
                 for lang in ("en", "ru")]
        for lang, unit in zip(("en", "ru"), units):
            value = unit.get("value")
            # SwiftUI's empty picker label is deliberately an empty key.
            if (unit.get("state") != "translated" or not isinstance(value, str)
                    or (key and not value.strip())):
                errors.append(f"{path.name}: missing {lang} translation: {key!r}")
        en, ru = (u.get("value") or "" for u in units)
        if placeholders(en) != placeholders(ru):
            errors.append(f"{path.name}: EN/RU substitutions differ: {key!r}")
        if path == BASE and placeholders(en) != placeholders(key):
            errors.append(f"{path.name}: source/EN substitutions differ: {key!r}")
    print(f"{path.name}: {len(catalog['strings'])} entries")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true", help="read-only check for CI")
    mode.add_argument("--update", action="store_true", help="rebuild Paneo.xcstrings")
    args = parser.parse_args()
    errors = []
    base, storyboard = read(BASE), read(MAIN)
    pairs = generated(errors, base["strings"])
    for path, catalog in [(BASE, base), (MAIN, storyboard), (PAIRS, pairs)]:
        verify(path, catalog, errors)
    for node in ET.parse(ROOT / "Base.lproj/Main.storyboard").iter():
        if "title" in node.attrib and "id" in node.attrib:
            key = node.attrib["id"] + ".title"
            if key not in storyboard["strings"]:
                errors.append(f"Main.xcstrings: missing storyboard title {key}")
    if args.check and (not PAIRS.exists() or read(PAIRS) != pairs):
        errors.append("Stale Paneo.xcstrings. Run python3 script/localization.py --update")
    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    if args.update:
        PAIRS.write_text(json.dumps(pairs, ensure_ascii=False, indent=2, separators=(",", " : ")) + "\n",
                         encoding="utf-8")
    print("EN/RU catalogs and substitutions OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
