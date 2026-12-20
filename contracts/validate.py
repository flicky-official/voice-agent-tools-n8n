"""Minimal JSON Schema validator (Python stdlib only).

Supports only the keywords used by voice-payload.schema.json:
type, enum, const, required, properties, additionalProperties,
pattern, minLength, maxLength, oneOf (exactly one must match).
It is NOT a general JSON Schema implementation.

usage: python3 validate.py SCHEMA.json valid|invalid FILE [FILE ...]
exit 0 only if every file behaves as declared.
"""
import json
import re
import sys

TYPES = {"object": dict, "string": str, "array": list, "boolean": bool,
         "number": (int, float), "integer": int}


def errors(value, schema, path="$"):
    errs = []
    t = schema.get("type")
    if t and (not isinstance(value, TYPES[t]) or (t != "boolean" and isinstance(value, bool))):
        return [f"{path}: expected {t}"]
    if "enum" in schema and value not in schema["enum"]:
        errs.append(f"{path}: not in enum")
    if "const" in schema and value != schema["const"]:
        errs.append(f"{path}: not const")
    if isinstance(value, str):
        if "pattern" in schema and not re.search(schema["pattern"], value):
            errs.append(f"{path}: pattern mismatch")
        if "minLength" in schema and len(value) < schema["minLength"]:
            errs.append(f"{path}: too short")
        if "maxLength" in schema and len(value) > schema["maxLength"]:
            errs.append(f"{path}: too long")
    if isinstance(value, dict):
        for key in schema.get("required", []):
            if key not in value:
                errs.append(f"{path}: missing {key}")
        props = schema.get("properties", {})
        for key, sub in value.items():
            if key in props:
                errs += errors(sub, props[key], f"{path}.{key}")
            elif schema.get("additionalProperties") is False:
                errs.append(f"{path}: unexpected {key}")
    if "oneOf" in schema:
        ok = sum(1 for s in schema["oneOf"] if not errors(value, s, path))
        if ok != 1:
            errs.append(f"{path}: matches {ok} of oneOf, need exactly 1")
    return errs


def main():
    schema = json.load(open(sys.argv[1]))
    expect_valid = sys.argv[2] == "valid"
    bad = 0
    for f in sys.argv[3:]:
        errs = errors(json.load(open(f)), schema)
        good = (not errs) == expect_valid
        print(("PASS" if good else "FAIL"), f, "" if not errs else "(" + errs[0] + ")")
        bad += 0 if good else 1
    sys.exit(1 if bad else 0)


main()
