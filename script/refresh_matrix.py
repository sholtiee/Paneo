"""Rebuild static coverage indexes. Run from any directory with Python 3."""
import argparse
import csv
import io
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def slug(name):
    return re.sub("[A-Z]", lambda m: "-" + m[0].lower(), name)


def test_index():
    # Keep one representative test per suite/file; exclude the URL fixture.
    for path in sorted((ROOT / "RectangleTests").rglob("*.swift")):
        source = read(path)
        for match in re.finditer(r"(?ms)^    func (test\w+)\(.*?^    }", source):
            if match[1] != "testEveryPublishedNameResolvesToOneCommand":
                yield path.stem, match[1], re.sub(r"(?m)^\s*//.*$", "", match[0])


TESTS = list(test_index())


def evidence(token, pattern, fallback):
    refs = {}
    matcher = re.compile(pattern)
    for suite, method, body in TESTS:
        if token in body and matcher.search(body):
            refs.setdefault(suite, method)
    return ["direct" if refs else fallback, ";".join(refs),
            ";".join(f"{suite}.{method}" for suite, method in refs.items()), "unverified"]


def commands():
    source = read("Rectangle/WindowAction/WindowAction.swift")
    ids = dict(re.findall(r"(\w+) = (\d+)", source.split("static let active")[0]))
    active = re.search(r"static let active = \[(.*?)\]", source, re.S)[1]
    assert set(ids) == set(re.findall(r"\w+", active)) and len(set(ids.values())) == 144
    names = dict(re.findall(r'case \.(\w+): return "(\w+)"',
                            source.split("var name: String {")[1].split("var aliasName")[0]))
    assert names.keys() == ids.keys()
    catalog = read("Rectangle/PaneoKit/PaneCommands.swift")
    records = {slug(names[key]): (raw, key, names[key], "WindowAction") for key, raw in ids.items()}
    for key in re.findall(r'PaneCommand\(id:\s*"([\w-]+)"', catalog.split("let layouts =")[0]) + [
            re.search(r'static let mapID = "(.+?)"', catalog)[1]]:
        assert key not in records
        records[key] = ("", "", "", "PaneCommands.run")
    extras = read("Rectangle/ExtraActions/PaneExtras.swift").split("return result")[0]
    for values, block in re.findall(r"for \(.+?\) in \[(.*?)\] \{(.*?)\n        }", extras, re.S):
        for direction in re.findall(r'\("([^"]+)"', values):
            for prefix, suffix in re.findall(r'add\("([^"]*)" \+ \w+(?: \+ "([^"]*)")?,', block):
                extras += f'\nadd("{prefix}{direction}{suffix}",'
    for key in re.findall(r'add\("([\w-]+)",', extras):
        assert key not in records, key
        handler = ("PaneStash.run" if "stash" in key else
                   "PaneSpaceTransfer.move" if key.endswith("-space") else "PaneExtras.run")
        records[key] = ("", "", "", handler)
    aliases = dict(re.findall(r'id == "([^"]+)" \? "([^"]+)" : id', catalog))
    fixture = read("RectangleTests/PaneIntegrationTests.swift")
    pro = re.search(r'let expected = """(.*?)"""', fixture, re.S)[1].split()
    assert len(set(pro)) == len(pro) == 176
    published = {}
    for name in pro:
        canonical = aliases.get(name, name)
        assert canonical in records, name
        published.setdefault(canonical, []).append(name)
    rows = []
    for key, (raw, action, shortcut, handler) in records.items():
        urls = published.get(key, [])
        # Avoid ambiguous ".center", ".restore" etc. on unrelated Swift enums.
        pattern = (rf"\bWindowAction\.{action}\b|\baction:\s*\.{action}\b" if action
                   else rf'ExtraGeometry\.\w+\("{key}"')
        rows.append([raw, action, key, ";".join(urls), handler,
                     "direct" if action or urls else "unverified",
                     *evidence(action or key, pattern, "indirect" if action or urls else "unverified")])
    return rows, {name: slug(name) for name in names.values()}


def preferences(shortcuts):
    ref = read("Vendor/Reference/TerminalCommands.md")
    terminal = {}
    for line, text in enumerate(ref.splitlines(), 1):
        m = re.match(r"defaults (?:write|delete) com\.knollsoft\.Rectangle (\w+)", text)
        if m:
            terminal.setdefault(m[1], []).append(str(line))
    source = read("Rectangle/Config/Defaults.swift")
    fields, array = source.split("static var array:", 1)
    exported = set(re.findall(r"\w+", array.split("= [", 1)[1].split("]", 1)[0]))
    entries = {}
    for prop, kind, args in re.findall(r"static let (\w+) = ([^(\n]+)\((.*?)\)(?= *(?://[^\n]*)?\n)", fields, re.S):
        explicit = re.search(r'key:\s*"(\w+)"', args)
        key = explicit[1] if explicit else prop
        entries[key] = (prop, kind, "defaults" if prop in exported else "")
    for prop, key in re.findall(r'static var (\w+): Bool \{ UserDefaults.standard.bool\(forKey: "(\w+)"', fields):
        entries[key] = (prop, "UserDefaults.bool", "")
    assert len(entries) == fields.count("static let ") + 1
    rows = []
    for key in sorted(set(entries) | set(terminal)):
        shortcut = shortcuts.get(key, "")
        if shortcut:
            prop, kind, section = "", "MASShortcut", "shortcuts"
            pattern = rf'\bWindowAction\.{key}\.name\b'
        else:
            prop, kind, section = entries.get(key, ("", "unknown", ""))
            pattern = rf'\bDefaults\.{prop}\b|keys\.contains\("{key}"\)' if prop else r"(?!)"
        rows.append([key, prop, kind, shortcut, section, ";".join(terminal.get(key, [])),
                     *evidence(prop or key, pattern, "indirect" if section else "unverified")])
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Fail if indexes are stale")
    args = parser.parse_args()
    actions, shortcuts = commands()
    for filename, columns, rows in [
        ("Actions.csv", "raw_id swift_case command pro_name dispatch catalog_test", actions),
        ("Preferences.csv", "key property storage command config_section terminal_lines", preferences(shortcuts))
    ]:
        out = io.StringIO()
        writer = csv.writer(out, lineterminator="\n")
        writer.writerow(columns.split() + ["test_reference", "test_files", "example_tests", "external"])
        writer.writerows(rows)
        path = ROOT / "docs" / filename
        if args.check:
            if path.read_bytes() != out.getvalue().encode():
                raise SystemExit(f"Out of date: {filename}")
        else:
            path.write_bytes(out.getvalue().encode())
        print(filename, len(rows))


if __name__ == "__main__":
    main()
