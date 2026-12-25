#!/usr/bin/env python3
"""Prints the module folders in a folder (backends/, notes/ or pages/), one per line, for meson.

A folder is a module if it has a meson.build. Dropping a new folder in is all
it takes for meson to build it. Modules don't depend on each other, so the
order (alphabetical) means nothing.
"""
import os
import sys

root = sys.argv[1]
print("\n".join(sorted(d for d in os.listdir(root) if os.path.isfile(os.path.join(root, d, "meson.build")))))
