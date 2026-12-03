#!/usr/bin/env python3
"""Fills the string catalogs (.xcstrings) with the texts Xcode finds in the code.

    scripts/update-string-catalogs.py [<DerivedData>]   # builds iOS and Mac (unsigned, Debug), then updates all catalogs
    scripts/update-string-catalogs.py --info-only       # only the InfoPlist catalogs, no build

Run it after texts changed in the code; run it with --info-only after a permission text or a document type name
changed in project.yml: the catalog's English text wins over the one in Info.plist.

Every target has its own catalogs. Localizable and AppShortcuts come from the compiler's .stringsdata files through
`xcstringstool sync`: new texts are added, texts no longer in the code are removed, or marked stale when they have
a translation. Translations stay. InfoPlist comes from the Info.plist files xcodegen writes.

Texts with a number ("%lld entries") have their English plural variants ("%lld entry") written by hand in the catalog,
in every catalog that has the key; the sync keeps them. The report names texts that look as if they lack them.

DerivedData defaults to build/string-catalogs (ignored by git, kept for the next run). Use a folder no other build uses.
"""
import glob
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# target: (products folder, catalogs filled from the code)
TARGETS = {
    "Porridge": ("Debug-iphonesimulator", ["Porridge/Localization/Localizable", "Porridge/Localization/AppShortcuts"]),
    "PorridgeWidgets": ("Debug-iphonesimulator", ["PorridgeWidgets/Localizable"]),
    "PorridgeShare": ("Debug-iphonesimulator", ["PorridgeShare/Localizable"]),
    "PorridgeMac": ("Debug", ["PorridgeMac/Localization/Localizable"]),
}
BUILDS = [("Porridge", "generic/platform=iOS Simulator"), ("PorridgeMac", "generic/platform=macOS")]
INFO = {
    "Porridge/Info.plist": "Porridge/Localization/InfoPlist.xcstrings",
    "PorridgeMac/Info.plist": "PorridgeMac/Localization/InfoPlist.xcstrings",
}


def write_catalog(path, catalog):
    """Xcode's own layout (sorted keys, " : "), so that opening a catalog in Xcode changes nothing."""
    with open(path, "w", encoding="utf-8") as f:
        f.write(json.dumps(catalog, ensure_ascii=False, indent=2, separators=(",", " : ")))


def info_texts(plist):
    """Key in InfoPlist.strings: English text. Type names are looked up by the text itself, the rest by the plist key."""
    texts = {key: value for key, value in plist.items() if key.endswith("UsageDescription")}
    names = [t.get("CFBundleTypeName") for t in plist.get("CFBundleDocumentTypes", [])]
    for key in ("UTExportedTypeDeclarations", "UTImportedTypeDeclarations"):
        names += [t.get("UTTypeDescription") for t in plist.get(key, [])]
    texts.update({name: name for name in names if name})
    return texts


def update_info():
    for source, path in INFO.items():
        with open(os.path.join(ROOT, source), "rb") as f:
            texts = info_texts(plistlib.load(f))
        path = os.path.join(ROOT, path)
        with open(path, encoding="utf-8") as f:
            catalog = json.load(f)
        old, strings = catalog["strings"], {}
        for key in sorted(texts):
            entry = old.get(key, {})
            localizations = entry.setdefault("localizations", {})
            before = localizations.get("en", {}).get("stringUnit", {}).get("value")
            if before is not None and before != texts[key]:
                for language, localization in localizations.items():
                    if language != "en" and "stringUnit" in localization:
                        localization["stringUnit"]["state"] = "needs_review"
            localizations["en"] = {"stringUnit": {"state": "translated", "value": texts[key]}}
            # "manual": Xcode must not remove or overwrite it when it syncs the catalog.
            entry["extractionState"] = "manual"
            entry["localizations"] = dict(sorted(localizations.items()))
            strings[key] = dict(sorted(entry.items()))
        catalog["strings"] = strings
        write_catalog(path, catalog)


def build(derived):
    # The app targets are compiled anew, so that no .stringsdata of a deleted file is left; the packages stay built.
    shutil.rmtree(os.path.join(derived, "Build/Intermediates.noindex/Porridge.build"), ignore_errors=True)
    for scheme, destination in BUILDS:
        print(f"Building {scheme} …", flush=True)
        subprocess.run(["xcodebuild", "build", "-quiet", "-project", "Porridge.xcodeproj", "-scheme", scheme,
                        "-configuration", "Debug", "-destination", destination, "-derivedDataPath", derived,
                        "CODE_SIGNING_ALLOWED=NO", "ARCHS=arm64"], cwd=ROOT, check=True)


def update_code(derived):
    for target, (products, catalogs) in TARGETS.items():
        folder = os.path.join(derived, "Build/Intermediates.noindex/Porridge.build", products, f"{target}.build")
        data = sorted(glob.glob(os.path.join(folder, "Objects-normal/arm64/*.stringsdata")))
        # Without the compiler's files every text would count as deleted.
        if len(data) < 2:
            sys.exit(f"{target}: no .stringsdata in {folder}")
        paths = [os.path.join(ROOT, c + ".xcstrings") for c in catalogs]
        arguments = [a for d in data for a in ("--stringsdata", d)]
        subprocess.run(["xcrun", "xcstringstool", "sync", *paths, *arguments], check=True)


def english_plural(entry):
    return entry.get("localizations", {}).get("en", {}).get("variations", {}).get("plural")


def lacks_plural(key, entry):
    """One number and soon after it a word in the plural, without variants. A guess, only for the report."""
    return (key.count("lld") == 1 and re.search(r"%(\d\$)?lld( [\w-]+){0,2} ([\w-]{3,}s|entries)\b", key) is not None
            and not english_plural(entry))


def report():
    for path in sorted(glob.glob(os.path.join(ROOT, "Porridge*/**/*.xcstrings"), recursive=True)):
        with open(path, encoding="utf-8") as f:
            strings = json.load(f)["strings"]
        stale = sum(1 for e in strings.values() if e.get("extractionState") == "stale")
        plural = sum(1 for e in strings.values() if english_plural(e))
        print(f"{len(strings):5}  {os.path.relpath(path, ROOT)}" + (f"  ({plural} plural)" if plural else "")
              + (f"  ({stale} stale)" if stale else ""))
        for key in sorted(k for k, e in strings.items() if lacks_plural(k, e)):
            print(f"       no plural variants: {key}")


def main():
    arguments = sys.argv[1:]
    if any(a.startswith("-") and a != "--info-only" for a in arguments) or len(arguments) > 1:
        sys.exit(__doc__)
    if arguments != ["--info-only"]:
        derived = os.path.abspath(arguments[0] if arguments else os.path.join(ROOT, "build/string-catalogs"))
        build(derived)
        update_code(derived)
    update_info()
    report()


if __name__ == "__main__":
    main()
