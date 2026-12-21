#!/usr/bin/env python3
"""Prints the backend folders under backends/, one per line, for meson.

A folder is a backend if it has a meson.build. A backend that builds on
another one names it in a file called `extends` (one folder name per line),
and is listed after it; the rest are in alphabetical order. Dropping a new
folder in is all it takes for meson to build it.
"""
import os
import sys

root = sys.argv[1]
names = sorted(d for d in os.listdir(root) if os.path.isfile(os.path.join(root, d, "meson.build")))
needs = {}
for d in names:
    path = os.path.join(root, d, "extends")
    lines = open(path).read().split() if os.path.isfile(path) else []
    needs[d] = [n for n in lines if n in names]

done, order = set(), []


def visit(d, seen=()):
    if d in done:
        return
    if d in seen:
        sys.exit("backends: %s and %s extend each other" % (seen[-1], d))
    for n in needs[d]:
        visit(n, seen + (d,))
    done.add(d)
    order.append(d)


for d in names:
    visit(d)
print("\n".join(order))
