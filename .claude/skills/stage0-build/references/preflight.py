#!/usr/bin/env python3
"""Pre-flight a held implement_slice response before it is submitted.

usage: preflight.py <response.json> <runs-get.json>

<runs-get.json> is `./engine/staircase wf runs get <run-id> --format json` taken
while the run is parked at implement_slice. Run from the worktree root.
Checks: every test-method test_mapping test_ref is exactly `<repo-relative path>::<TestFn>`
(several functions in one file may be comma-listed) and names a test found in that
file (see TEST_DECL); inspection and analysis entries cite an existing file; a
demonstration entry carries a record; the response carries no key the served
output schema does not declare, and every key it marks `required` (the engine
states most required fields in each field's `doc` rather than flagging them,
so read the docs too). Exit 1 on any failure, listing each one.
"""
import json
import os
import re
import sys

# How a test is declared, with {fn} standing for its name, so that a name which only
# appears in a comment or a call is refused: a Swift Testing function, whose @Test may
# have arguments over several lines, or a shell function at the start of a line.
TEST_DECL = r"(@Test\b(?:(?!\bfunc\b|@Test\b)[\s\S])*\bfunc {fn}\(|^{fn}\(\) *\{)"

resp = json.load(open(sys.argv[1]))
schema = json.load(open(sys.argv[2]))["data"]["output_schema"]
fails = []

# The engine serves {field: {doc, required, type, ...}}; accept JSON Schema too.
if "properties" in schema:
    declared = schema["properties"]
    required = schema.get("required", [])
else:
    declared = schema
    required = [k for k, v in schema.items() if isinstance(v, dict) and v.get("required") is True]
for key in required:
    if key not in resp:
        fails.append(f"missing required key: {key}")
for key in resp:
    if key not in declared:
        fails.append(f"key the schema does not declare: {key}")

entries = []
for e in resp.get("test_mapping") or []:
    r = e.get("test_ref", "")
    for one in (r if isinstance(r, list) else [r]):
        entries.append({**e, "test_ref": one})
for e in entries:
    ref = e.get("test_ref", "")
    method = e.get("method", "test")
    if method == "demonstration":
        if not (e.get("record") or "").strip():
            fails.append(f"demonstration entry without a record: {e.get('criterion_id')}")
        continue
    if method != "test":
        # analysis and inspection cite what was examined; only test entries need <path>::<TestFn>
        if not ref.strip():
            fails.append(f"{method} entry without a test_ref: {e.get('criterion_id')}")
        elif not os.path.exists(ref.split("::")[0]):
            fails.append(f"{method} entry cites a missing file: {ref!r}")
        continue
    if ref.startswith("engine-command: "):
        continue
    m = re.fullmatch(r"([^:,;]+)::(\w+(?:\s*,\s*\w+)*)", ref)
    if not m:
        fails.append(f"test_ref not <path>::<TestFn>: {ref!r}")
        continue
    path, names = m.groups()
    if not os.path.isfile(path):
        fails.append(f"test file missing: {ref}")
        continue
    source = open(path, encoding="utf-8").read()
    for fn in re.split(r"\s*,\s*", names):
        if not re.search(TEST_DECL.replace("{fn}", re.escape(fn)), source, re.M):
            fails.append(f"test not found in {path}: {fn}")

print(f"{len(entries)} test_mapping entries; {len(fails)} failures")
for f in fails:
    print("  " + f)
sys.exit(1 if fails else 0)
