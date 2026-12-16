#!/usr/bin/env python3
"""Generate the Persian/Swedish extension of the iOS localization tables.

Use the Android v1.11 checkout as the only argument. Keep the already shipped
catalogs unchanged; preserve their argument ABI and fall back to English for
missing or incompatible Android strings.
"""
import copy
import json
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / "App/BitChord/Resources"
SPEC = re.compile(r"%(?:(\d+)\$)?([-#+ 0,(]*\d*(?:\.\d+)?)(lld|ld|d|@|s|f)")

def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}

def convert(el):
    raw = "".join(el.itertext())
    raw = raw.replace("\\'", "'").replace('\\"', '"').replace("\\n", "\n").replace("\\t", "\t").replace("\\@", "@").replace("\\?", "?")
    if len(raw) > 1 and raw[0] == raw[-1] == '"':
        raw = raw[1:-1]
    return SPEC.sub(lambda m: "%" + (m[1] + "$" if m[1] else "") + m[2] + {"s": "@", "d": "lld"}.get(m[3], m[3]), raw)

def signature(s):
    return sorted((int(m[1] or i+1), m[3]) for i, m in enumerate(SPEC.finditer(s.replace("%%", ""))))

def translated(en, element):
    if "substitutions" in en:
        # A text count accompanied by the numeric count for plural selection.
        if element.tag != "plurals":
            return None
        result = copy.deepcopy(en)
        for sub in result["substitutions"].values():
            base = sub["variations"]["plural"]
            reference = base["other"]["stringUnit"]["value"]
            forms = {item.get("quantity"): unit(convert(item)) for item in element}
            if not {"one", "other"} <= forms.keys() or any(signature(v["stringUnit"]["value"]) != signature(reference) for v in forms.values()):
                return None
            sub["variations"]["plural"] = {k: forms[k] for k in ("one", "other")}
        return result
    if "variations" in en:
        if element.tag != "plurals":
            return None
        reference = en["variations"]["plural"]["other"]["stringUnit"]["value"]
        forms = {item.get("quantity"): unit(convert(item)) for item in element}
        if not {"one", "other"} <= forms.keys() or any(signature(v["stringUnit"]["value"]) != signature(reference) for v in forms.values()):
            return None
        return {"variations": {"plural": {k: forms[k] for k in ("one", "other")}}}
    if element.tag != "string" or "stringUnit" not in en:
        return None
    value = convert(element)
    reference = en["stringUnit"]["value"]
    if signature(value) != signature(reference):
        return None
    # Don't change a literal percent into a formatting directive.
    return unit(value)

def main():
    upstream = Path(sys.argv[1])
    translations = {}
    for code in ("fa", "sv"):
        translations[code] = {}
        for folder in ("sharedUi/src/commonMain/composeResources", "app/src/main/res"):
            for el in ET.parse(upstream / folder / ("values-" + code) / "strings.xml").getroot():
                translations[code][el.get("name")] = el
    output = {"sourceLanguage": "en", "strings": {}, "version": "1.0"}
    fallback = {"fa": [], "sv": []}
    for table in ("Localizable", "V111"):
        source = json.loads((RES / (table + ".xcstrings")).read_text())
        for key, entry in source["strings"].items():
            en = entry.get("localizations", {}).get("en")
            if not en:
                continue
            locs = {"en": en}
            for code, values in translations.items():
                el = values.get(key)
                loc = translated(en, el) if el is not None else None
                if not loc:
                    fallback[code].append(key)
                    loc = copy.deepcopy(en)
                locs[code] = loc
            output["strings"][table + "." + key] = {"extractionState": "manual", "localizations": locs}
    (RES / "V111Languages.xcstrings").write_text(
        '{"sourceLanguage":"en","strings":{\n' +
        ',\n'.join('  ' + json.dumps(key, ensure_ascii=False) + ': ' +
                   json.dumps(entry, ensure_ascii=False, separators=(',', ':'))
                   for key, entry in output["strings"].items()) +
        '\n},"version":"1.0"}\n', encoding="utf-8")
    for code, keys in fallback.items():
        print(code, "English fallback", len(keys), ", ".join(keys))

if __name__ == "__main__":
    main()
