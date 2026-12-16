#!/usr/bin/env python3
"""Check the string catalogs in App/Resources/Strings against the app code.

Fails (exit 1) when:
- a key used by a `uiString`/`uiPlural` call is missing from the table the call names,
  or the call passes a different number of arguments than the string has placeholders;
- a key lacks en or ru, a plural lacks a form its language needs, or placeholders differ
  between en and ru;
- a key is in more than one table, or never used in the code.

A key counts as used when it appears as a string literal in App/**/*.swift, so keys kept in
enums and tables (`CommandMode.title`, settings sections) count. The only keys built at run
time are the diagnostics "core_" + name, allowed explicitly through DYNAMIC below. Keys
the core picks for the app to show (the greetings) are literals of a core file named in CORE.

Standard library only; runs with `python3 -I scripts/check-strings.py`.
"""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "App"
TABLES = APP / "Resources" / "Strings"

# Keys built at run time: prefix + every name in the Swift Set literal `name` of the Swift
# file called `file` anywhere under App/ (found by name, so moving it needs no edit here).
DYNAMIC = [("core_", "Diagnostics.swift", "core")]

# Keys that reach uiString/uiPlural through a variable, so the call shows no literal: the
# table each must be in. A key moved to another table, or a plural turned plain, fails here.
VARIABLE = {
    "Background": ["agent_timeout", "agent_unavailable", "agent_done", "agent_failed", "agent_approval", "agent_question"],
    "Settings": ["appearance", "system_prompt", "limits"],
    "Terminal": ["ask", "auto_run", "bypass"],
    "Activity": ["file_added", "file_deleted", "file_modified"],
}
VARIABLE_PLURAL = {"Terminal": ["checkpoint", "repeat_pause"]}

# Keys the core hands the app: (table, Swift file under Packages/*/Sources, key prefix). Every
# string literal of that file that starts with the prefix is a key of the table, and used.
CORE = [("Chat", "Greeting.swift", "greeting_"), ("Activity", "ToolPhrase.swift", "phrase_")]

# `enum StringTable` maps the `table:` argument to a catalog file.
TABLE_ENUM = re.compile(r"enum\s+StringTable\b[^{]*\{(.*?)\n\}", re.S)
TABLE_CASE = re.compile(r'case\s+(\w+)\s*=\s*"(\w+)"')

LANGUAGES = ("en", "ru")
PLURAL_FORMS = {"en": {"one", "other"}, "ru": {"one", "few", "many", "other"}}
CALL = re.compile(r"(?<![\w.])(uiString|uiPlural)\(")
# No space flag: "65% and" in a sentence is text, not "% a".
PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?[-+#0]*\d*(?:\.\d+)?(hh|h|ll|l|q|z|t|j)?([@dDuUxXoOfeEgGcCsSpaAF%])")


# MARK: Swift source

def mask(source):
    """Blank out comments and string literals so brackets can be matched on the result.

    Returns the masked text (same length, quotes kept) and {offset of the opening quote:
    literal text} for every plain string literal outside comments.
    """
    out = list(source)
    literals = {}
    i, n = 0, len(source)

    def blank(start, end):
        for j in range(start, end):
            if out[j] != "\n":
                out[j] = " "

    def skip_string(i):
        """`i` is at the opening delimiter; return the index after the closing one."""
        hashes = 0
        while source[i] == "#":
            hashes += 1
            i += 1
        multi = source.startswith('"""', i)
        close = ('"""' if multi else '"') + "#" * hashes
        i += 3 if multi else 1
        start = i
        while i < n:
            if source[i] == "\\" and source.startswith("#" * hashes, i + 1):
                after = i + 1 + hashes
                if after < n and source[after] == "(":
                    i = skip_code(after + 1, ")")
                    continue
                i = after + 1
                continue
            if source.startswith(close, i):
                return start, i, i + len(close)
            i += 1
        raise SyntaxError("unterminated string literal")

    def skip_code(i, closer):
        """Skip balanced code up to and including `closer`, used inside interpolations."""
        depth = 0
        while i < n:
            c = source[i]
            if c == '"' or (c == "#" and re.match(r'#+"', source[i:])):
                i = skip_string(i)[2]
                continue
            if c == "(":
                depth += 1
            elif c == ")":
                if depth == 0 and closer == ")":
                    return i + 1
                depth -= 1
            i += 1
        raise SyntaxError("unterminated interpolation")

    while i < n:
        if source.startswith("//", i):
            end = source.find("\n", i)
            end = n if end < 0 else end
            blank(i, end)
            i = end
        elif source.startswith("/*", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if source.startswith("/*", j):
                    depth, j = depth + 1, j + 2
                elif source.startswith("*/", j):
                    depth, j = depth - 1, j + 2
                else:
                    j += 1
            blank(i, j)
            i = j
        elif source[i] == '"' or (source[i] == "#" and re.match(r'#+"', source[i:])):
            start, close, end = skip_string(i)
            if source[i] == '"' and not source.startswith('"""', i):
                literals[i] = source[start:close]
            quote = source.index('"', i)
            blank(quote + 1, end - 1)
            i = end
        else:
            i += 1
    return "".join(out), literals


def split_arguments(masked, open_paren):
    """Top-level arguments of the call whose "(" is at `open_paren`, as (start, end) spans."""
    depth, start, spans = 0, open_paren + 1, []
    for i in range(open_paren, len(masked)):
        c = masked[i]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                spans.append((start, i))
                return spans
        elif c == "," and depth == 1:
            spans.append((start, i))
            start = i + 1
    raise SyntaxError("unbalanced call")


def calls(path):
    """Every uiString/uiPlural call in `path`: (line, function, key literals, the key is a
    single literal, table name or None, number of format arguments)."""
    source = path.read_text(encoding="utf-8")
    masked, literals = mask(source)
    for match in CALL.finditer(masked):
        if masked[: match.start()].rstrip().endswith("func"):
            continue
        spans = split_arguments(masked, match.end() - 1)
        line = source.count("\n", 0, match.start()) + 1
        first = spans[0]
        keys = [text for at, text in literals.items() if first[0] <= at < first[1]]
        pure = len(keys) == 1 and masked[first[0]:first[1]].strip().startswith('"') \
            and masked[first[0]:first[1]].strip().endswith('"')
        table, arguments = None, 0
        for start, end in spans[1:]:
            text = source[start:end].strip()
            label = re.match(r"(\w+)\s*:", text)
            if label and label.group(1) == "table":
                table = re.fullmatch(r"table\s*:\s*\.(\w+)", text)
                table = table.group(1) if table else "?"
            else:
                arguments += 1
        yield line, match.group(1), keys, pure, table, arguments


def string_literals(path):
    return set(mask(path.read_text(encoding="utf-8"))[1].values())


def set_literal(path, name):
    """The string elements of `let name: Set<String> = [...]` in `path`."""
    source = path.read_text(encoding="utf-8")
    masked, literals = mask(source)
    match = re.search(r"\blet\s+" + re.escape(name) + r"\s*:\s*Set<String>\s*=\s*\[", masked)
    if not match:
        raise SystemExit(f"check-strings: no Set<String> named {name} in {path}")
    end = masked.index("]", match.end())
    return {text for at, text in literals.items() if match.end() <= at < end}


# MARK: Catalogs

def string_tables(tables, errors):
    """`table:` case names mapped to catalog names, from `enum StringTable` in App/."""
    for path in sorted(APP.rglob("*.swift")):
        found = TABLE_ENUM.search(path.read_text(encoding="utf-8"))
        if found:
            cases = dict(TABLE_CASE.findall(found.group(1)))
            break
    else:
        errors.append("no `enum StringTable` under App/")
        return {}
    for case, file in sorted(cases.items()):
        if file not in tables:
            errors.append(f"StringTable.{case} = {file!r} has no {file}.xcstrings")
    for file in sorted(set(tables) - set(cases.values())):
        errors.append(f"{file}.xcstrings has no StringTable case")
    return {case: file for case, file in cases.items() if file in tables}


def placeholders(value):
    """Sorted (position, conversion) of a format string; %% is not a placeholder."""
    found, next_position = [], 1
    for match in PLACEHOLDER.finditer(value):
        if match.group(3) == "%":
            continue
        position = int(match.group(1)) if match.group(1) else next_position
        next_position = position + 1
        found.append((position, (match.group(2) or "") + match.group(3)))
    return sorted(found)


def forms(entry, language):
    """{form: value} of one localization: {"": value} for a plain string, else the plural."""
    localization = entry.get("localizations", {}).get(language)
    if localization is None:
        return None
    if "stringUnit" in localization:
        return {"": localization["stringUnit"].get("value")}
    plural = localization.get("variations", {}).get("plural")
    if plural is None:
        return {}
    return {form: unit.get("stringUnit", {}).get("value") for form, unit in plural.items()}


def check_entry(table, key, entry, errors):
    """Return "plain" or "plural" for a well-formed entry, else None after adding errors."""
    where = f"{table}.xcstrings: {key}"
    kinds, shapes = set(), set()
    for language in LANGUAGES:
        values = forms(entry, language)
        if not values or any(not v for v in values.values()):
            errors.append(f"{where}: no {language} value")
            return None
        if "" in values:
            kinds.add("plain")
        else:
            kinds.add("plural")
            missing = PLURAL_FORMS[language] - set(values)
            if missing:
                errors.append(f"{where}: {language} lacks plural forms {sorted(missing)}")
        for form, value in values.items():
            shapes.add(tuple(placeholders(value)))
    if len(kinds) > 1:
        errors.append(f"{where}: plain in one language, plural in the other")
        return None
    if len(shapes) > 1:
        errors.append(f"{where}: placeholders differ between languages or forms")
        return None
    kind = kinds.pop()
    conversions = {conversion for _, conversion in shapes.pop()}
    allowed = {"@"} if kind == "plain" else {"lld"}
    if conversions - allowed:
        errors.append(f"{where}: {kind} strings use only %{'@' if kind == 'plain' else 'lld'} placeholders")
    return kind


def main():
    errors = []
    tables, owner, kinds, counts = {}, {}, {}, {}
    for path in sorted(TABLES.glob("*.xcstrings")):
        table = path.stem
        catalog = json.loads(path.read_text(encoding="utf-8"))
        tables[table] = catalog.get("strings", {})
        for key, entry in tables[table].items():
            if key in owner:
                errors.append(f"{key}: in both {owner[key]} and {table}")
            owner[key] = table
            kinds[key] = check_entry(table, key, entry, errors)
            values = forms(entry, "en") or {"": ""}
            counts[key] = len(placeholders(next(iter(values.values())) or ""))
    if not tables:
        errors.append(f"no catalogs in {TABLES}")
    names = string_tables(tables, errors)

    used = set()
    sources = sorted(APP.rglob("*.swift"))
    for path in sources:
        used |= string_literals(path)
        rel = path.relative_to(ROOT)
        for line, function, keys, pure, table, arguments in calls(path):
            where = f"{rel}:{line}"
            if table is None or table not in names:
                errors.append(f"{where}: {function} needs `table:` naming one of {sorted(names)}")
                continue
            table = names[table]
            for key in keys:
                if key not in tables[table]:
                    errors.append(f"{where}: no key {key!r} in {table}")
                    continue
                kind = kinds.get(key)
                if function == "uiPlural" and kind != "plural":
                    errors.append(f"{where}: {key!r} has no plural forms; use uiString")
                elif function == "uiString" and kind == "plural":
                    errors.append(f"{where}: {key!r} is a plural; use uiPlural")
                elif function == "uiString" and pure and arguments != counts[key]:
                    errors.append(f"{where}: {key!r} takes {counts[key]} arguments, got {arguments}")

    for wanted, plural in ((VARIABLE, False), (VARIABLE_PLURAL, True)):
        for table, keys in wanted.items():
            for key in keys:
                if key not in tables.get(table, {}):
                    errors.append(f"{table}.xcstrings: no key {key!r}, passed to a call through a variable")
                elif (kinds.get(key) == "plural") != plural:
                    errors.append(f"{table}.xcstrings: {key!r} must {'' if plural else 'not '}be a plural")

    for prefix, file, name in DYNAMIC:
        found = sorted(APP.rglob(file))
        if len(found) != 1:
            errors.append(f"expected one {file} under App/, found {len(found)}")
            continue
        path = found[0]
        for item in sorted(set_literal(path, name)):
            key = prefix + item
            used.add(key)
            if key not in owner:
                errors.append(f"{path.relative_to(ROOT)}: {name} names {item!r} but there is no key {key!r}")

    for table, file, prefix in CORE:
        found = sorted(ROOT.glob(f"Packages/*/Sources/**/{file}"))
        if len(found) != 1:
            errors.append(f"expected one {file} under Packages/*/Sources, found {len(found)}")
            continue
        path = found[0]
        keys = sorted(text for text in string_literals(path) if text.startswith(prefix))
        if not keys:
            errors.append(f"{path.relative_to(ROOT)}: no key starting with {prefix!r}")
        for key in keys:
            used.add(key)
            if key not in tables.get(table, {}):
                errors.append(f"{path.relative_to(ROOT)}: no key {key!r} in {table}")

    for key in sorted(set(owner) - used):
        errors.append(f"{owner[key]}.xcstrings: {key} is never used")

    for error in errors:
        print(f"check-strings: {error}", file=sys.stderr)
    if errors:
        return 1
    print(f"check-strings: {len(owner)} keys in {len(tables)} tables, {len(sources)} Swift files: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
