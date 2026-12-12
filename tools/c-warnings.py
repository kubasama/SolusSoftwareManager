#!/usr/bin/env python3
"""Recompiles the generated C of a build dir with the GCC warnings that meson hides.

Usage: tools/c-warnings.py build
"""
import json, re, shlex, subprocess, sys

build = sys.argv[1] if len(sys.argv) > 1 else "build"
found = set()
for c in json.load(open(f"{build}/compile_commands.json")):
    if not c["file"].endswith(".c"):
        continue
    args, out, skip = shlex.split(c["command"]), [], False
    for a in args:
        if skip:
            skip = False
            continue
        if a in ("-MF", "-MQ", "-o"):
            skip = True
            continue
        if a not in ("-MD", "-c", "-w"):
            out.append(a)
    out += ["-fsyntax-only", "-Wincompatible-pointer-types", "-Wdeprecated-declarations", "-Wreturn-type", "-Waddress", "-fdiagnostics-color=never"]
    r = subprocess.run(out, cwd=c["directory"], capture_output=True, text=True)
    for line in r.stderr.splitlines():
        if "warning:" in line and ("incompatible-pointer" in line or "deprecated" in line) and "/usr/include/" not in line:
            found.add(re.sub(r"^.*?/(app|lib|backends|tests|tools)/", r"\1/", line))
for line in sorted(found):
    print(line)
print(f"{len(found)} warning(s)")
sys.exit(1 if found else 0)
