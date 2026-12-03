#!/usr/bin/env python3
"""Translates the string catalogs (.xcstrings): what is missing goes out as one file, the translations come back in.

    scripts/translations.py export <language> [<file>]   # everything the language lacks, as JSON (default: standard output)
    scripts/translations.py import <language> <file>     # writes the translations into every catalog that has the text
    scripts/translations.py check [<language>]           # exits with 1 when something is wrong; default: all languages that ship

The file is {"language", "texts": […]}. Every text stands there once, however many catalogs have it:

    "key"          the key in the catalogs
    "english"      what English shows: a text, {"one": …, "other": …} for a text with a number, or a list of Siri phrases
    "comments"     what the code says about it
    "targets"      the catalogs that have it
    "translation"  to fill in: a text, the plural forms of the language, or a list of phrases (as many as sound natural)

A text left empty is skipped. An import also corrects what is already translated; texts not in the file stay.
`import` refuses the whole file when a translation breaks a rule of `check`. The wording is in docs/localization/glossary.md.
After new texts: scripts/update-string-catalogs.py, then export, translate, import, check. A language ships when it stands
in XCSTRINGS_LANGUAGES_TO_COMPILE in project.yml.
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = "en"

# The plural forms a language needs for whole numbers (CLDR). A language not listed here has to be added first.
PLURALS = {
    **dict.fromkeys(["da", "de", "el", "en", "fi", "hu", "nb", "nl", "sv", "tr"], ["one", "other"]),
    **dict.fromkeys(["ca", "es", "fr", "it", "pt", "pt-BR", "pt-PT"], ["one", "many", "other"]),
    **dict.fromkeys(["cs", "pl", "ru", "sk", "uk"], ["one", "few", "many", "other"]),
    **dict.fromkeys(["id", "ja", "ko", "th", "vi", "zh-Hans", "zh-Hant"], ["other"]),
    "ar": ["zero", "one", "two", "few", "many", "other"],
    "he": ["one", "two", "other"],
    "ro": ["one", "few", "other"],
}

APP_NAME = "${applicationName}"
# A space is no flag here: "50% done" puts nothing in.
PLACEHOLDER = re.compile(r"%(?:%|(?:(\d+)\$)?[-+#0]*\d*(?:\.\d+)?((?:ll|l|h|q|z)?[diouxXfFeEgGaAcs]|@))")
VARIABLE = re.compile(r"\$\{\w+\}")


def catalog_paths():
    """Catalog in the repository: its path."""
    paths = glob.glob(os.path.join(ROOT, "Porridge*/**/*.xcstrings"), recursive=True)
    return {os.path.relpath(p, ROOT): p for p in sorted(paths)}


def read_catalogs():
    catalogs = {}
    for name, path in catalog_paths().items():
        with open(path, encoding="utf-8") as f:
            catalogs[name] = json.load(f)
    return catalogs


def write_catalog(path, catalog):
    """Xcode's own layout (" : ", an empty line in an empty entry, no line end), so that opening a catalog in Xcode
    or the next sync changes nothing. The order of the texts is left as it is."""
    text = json.dumps(catalog, ensure_ascii=False, indent=2, separators=(",", " : "))
    text = re.sub(r"^( *)(\".*\" : )\{\}(,?)$", r"\1\2{\n\n\1}\3", text, flags=re.M)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


# One text in one language: a str, {plural form: str}, or [phrase].

def content(localization):
    """(text, translated) of a localization in a catalog; (None, False) without one."""
    if not localization:
        return None, False
    if "stringSet" in localization:
        unit = localization["stringSet"]
        return list(unit["values"]), unit["state"] == "translated"
    if "stringUnit" in localization:
        unit = localization["stringUnit"]
        return unit["value"], unit["state"] == "translated"
    plural = localization.get("variations", {}).get("plural")
    if plural is None or set(localization) != {"variations"} or set(localization["variations"]) != {"plural"}:
        raise ValueError(f"not supported: {json.dumps(localization)}")
    units = {form: unit["stringUnit"] for form, unit in plural.items()}
    return ({form: u["value"] for form, u in units.items()}, all(u["state"] == "translated" for u in units.values()))


def localization(text):
    def unit(value):
        return {"stringUnit": {"state": "translated", "value": value}}
    if isinstance(text, list):
        return {"stringSet": {"state": "translated", "values": text}}
    if isinstance(text, dict):
        return {"variations": {"plural": {form: unit(text[form]) for form in sorted(text)}}}
    return unit(text)


def english(key, entry):
    text, _ = content(entry.get("localizations", {}).get(SOURCE))
    return key if text is None else text


def wanted(key, entry):
    return key != "" and entry.get("extractionState") != "stale" and entry.get("shouldTranslate", True)


def values(text):
    return list(text.values()) if isinstance(text, dict) else text if isinstance(text, list) else [text]


def is_empty(text):
    return not text or not all(isinstance(v, str) and v.strip() for v in values(text))


def identity(key, text):
    """Permission texts have the same key on iPhone and Mac with different English: those are two texts."""
    return key, json.dumps(text, ensure_ascii=False, sort_keys=True)


def placeholders(text):
    """What a text puts in, by its place: ["1@", "2lld"], with the variables ("${applicationName}")."""
    found, place = set(), 0
    for match in PLACEHOLDER.finditer(text):
        if match[2] is None:
            continue
        place += 1
        found.add((match[1] or str(place)) + match[2])
    return sorted(found) + sorted(VARIABLE.findall(text))


def problems(language, source, text):
    """What is wrong with a translation of `source`."""
    found = []
    if type(source) is not type(text):
        # A number may need plural forms in a language even where English says the same for one and many.
        if not (isinstance(source, str) and isinstance(text, dict) and any(p.endswith("d") for p in placeholders(source))):
            return [f"is a {type(text).__name__}, English a {type(source).__name__}"]
    if isinstance(text, dict):
        forms = PLURALS[language]
        found += [f"plural form missing: {f}" for f in forms if f not in text]
        found += [f"not a plural form of {language}: {f}" for f in text if f not in forms]
    if isinstance(text, list):
        found += [f"no {APP_NAME}: {v}" for v in text if v.count(APP_NAME) != 1]
        found += [f"twice: {v}" for v in sorted(set(text)) if text.count(v) > 1]
        return found
    # English plural forms put in the same; "other" is what the key says.
    original = source["other"] if isinstance(source, dict) else source
    for value in values(text):
        if placeholders(value) != placeholders(original):
            found.append(f"placeholders {placeholders(value)} instead of {placeholders(original)}: {value}")
        if value.rstrip().endswith(("…", "...")) and not original.rstrip().endswith(("…", "...")):
            found.append(f"ends in an ellipsis: {value}")
        if (value[:1].isspace(), value[-1:].isspace()) != (original[:1].isspace(), original[-1:].isspace()):
            found.append(f"space at the start or end differs: {value!r}")
    return found


def require_plurals(language):
    if language not in PLURALS:
        sys.exit(f"{language}: add its plural forms to PLURALS in {os.path.relpath(os.path.abspath(__file__), ROOT)}")


def export(language, path):
    require_plurals(language)
    texts = {}
    for name, catalog in read_catalogs().items():
        for key, entry in catalog["strings"].items():
            if not wanted(key, entry):
                continue
            source = english(key, entry)
            text, translated = content(entry.get("localizations", {}).get(language))
            item = texts.setdefault(identity(key, source), {
                "key": key, "english": source, "comments": [], "targets": [], "translation": None, "missing": False})
            item["missing"] |= not translated
            item["targets"].append(name)
            if entry.get("comment") and entry["comment"] not in item["comments"]:
                item["comments"].append(entry["comment"])
            # Another catalog's translation, or one that needs another look, is a start.
            item["translation"] = item["translation"] or text
    missing = [t for t in texts.values() if t.pop("missing")]
    for item in missing:
        if item["translation"] is None:
            source = item["english"]
            if isinstance(source, dict):
                item["translation"] = dict.fromkeys(PLURALS[language], "")
            elif isinstance(source, list):
                item["translation"] = []
            else:
                # Nothing but placeholders and signs ("%@ · %@") is usually the same in every language.
                bare = VARIABLE.sub("", PLACEHOLDER.sub("", source))
                item["translation"] = "" if re.search(r"[^\W\d_]", bare) else source
    text = json.dumps({"language": language, "texts": missing}, ensure_ascii=False, indent=2) + "\n"
    if path:
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        print(f"{len(missing)} texts for {language} in {path}")
    else:
        sys.stdout.write(text)


def import_translations(language, path):
    require_plurals(language)
    if language == SOURCE:
        sys.exit("English stands in the code and in the catalogs.")
    with open(path, encoding="utf-8") as f:
        file = json.load(f)
    if file["language"] != language:
        sys.exit(f"{path} is for {file['language']}")
    translations, skipped, wrong = {}, 0, []
    for item in file["texts"]:
        if is_empty(item["translation"]):
            skipped += 1
            continue
        wrong += [f"{item['key']}: {p}" for p in problems(language, item["english"], item["translation"])]
        translations[identity(item["key"], item["english"])] = item["translation"]
    if wrong:
        sys.exit("\n".join(wrong) + f"\nNothing imported: {len(wrong)} problems.")
    used = set()
    paths = catalog_paths()
    for name, catalog in read_catalogs().items():
        count = 0
        for key, entry in catalog["strings"].items():
            text = identity(key, english(key, entry))
            if text not in translations:
                continue
            used.add(text)
            count += 1
            localizations = {**entry.get("localizations", {}), language: localization(translations[text])}
            entry["localizations"] = dict(sorted(localizations.items()))
            catalog["strings"][key] = dict(sorted(entry.items()))
        write_catalog(paths[name], catalog)
        print(f"{count:5}  {name}")
    for key, _ in sorted(set(translations) - used):
        print(f"       in no catalog with this English text: {key}")
    if skipped:
        print(f"       left empty: {skipped}")


def shipping_languages():
    with open(os.path.join(ROOT, "project.yml"), encoding="utf-8") as f:
        return re.search(r"XCSTRINGS_LANGUAGES_TO_COMPILE: (.+)", f.read())[1].strip(" \"'").split()


def check(language=None):
    """The problems of one language, or of all that ship, as lines."""
    found = []
    for code in [language] if language else [l for l in shipping_languages() if l != SOURCE]:
        require_plurals(code)
        seen = {}
        for name, catalog in read_catalogs().items():
            for key, entry in catalog["strings"].items():
                if not wanted(key, entry):
                    continue
                source = english(key, entry)
                text, translated = content(entry.get("localizations", {}).get(code))
                if is_empty(text):
                    found.append(f"{code}  {name}: {key}: missing")
                    continue
                if not translated:
                    found.append(f"{code}  {name}: {key}: needs review")
                found += [f"{code}  {name}: {key}: {p}" for p in problems(code, source, text)]
                if seen.setdefault(identity(key, source), text) != text:
                    found.append(f"{code}  {name}: {key}: translated differently in another catalog")
    return found


def main():
    arguments = sys.argv[1:]
    command, rest = (arguments[0], arguments[1:]) if arguments else (None, [])
    if command == "export" and len(rest) in (1, 2):
        export(rest[0], rest[1] if len(rest) == 2 else None)
    elif command == "import" and len(rest) == 2:
        import_translations(*rest)
    elif command == "check" and len(rest) <= 1:
        found = check(*rest)
        print("\n".join(found + [f"{len(found)} problems" if found else "Translations are complete."]))
        sys.exit(1 if found else 0)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
