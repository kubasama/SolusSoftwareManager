#!/usr/bin/env bash
# Builds the Solus package from this source tree, with no tag or GitHub needed.
#
#   packaging/build-local.sh     -> packaging/solus-sm-<version>-<release>-1-x86_64.eopkg
#
# The release number is the one the next real release would get (package.yml's + 1).
# Packager details come from ~/.config/solus/packager.
# Needs: ypkg and fakeroot (sudo eopkg it ypkg fakeroot); missing build
# dependencies are installed with ypkg's install-deps (asks for the password).
set -euo pipefail
cd "$(dirname "$0")/.."
src=$PWD

yml=packaging/package.yml
version=$(sed -n "s/^project('[^']*', *'vala', *'c', *version: *'\([^']*\)'.*/\1/p" meson.build)
release=$(( $(sed -n 's/^release *: *//p' "$yml") + 1 ))
[[ -n "$version" ]] || { echo "No version in meson.build" >&2; exit 1; }
[[ -f ~/.config/solus/packager ]] || echo "Note: no ~/.config/solus/packager, the package gets a default packager" >&2

if command -v ypkg-build >/dev/null; then
    build=(ypkg-build); deps=(ypkg-install-deps)
elif command -v ypkg >/dev/null; then
    build=(ypkg build); deps=(ypkg install-deps)
else
    echo "ypkg is not installed: sudo eopkg it ypkg fakeroot" >&2; exit 1
fi
command -v fakeroot >/dev/null || { echo "fakeroot is not installed: sudo eopkg it fakeroot" >&2; exit 1; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

# Source archive of the tree as it is now, laid out like GitHub's tag archive.
name="SolusSoftwareManager-$version"
tarball="$tmp/$name.tar.gz"
tar -czf "$tarball" --transform "s,^\.,$name," \
    --exclude='./build*' --exclude='./.git' --exclude='__pycache__' \
    --exclude='./packaging/*.eopkg' --exclude='./packaging/pspec_x86_64.xml' .
sha=$(sha256sum "$tarball" | cut -d' ' -f1)

# ypkg caches sources by file name (~/YPKG/sources), so each archive gets a
# name of its own (the URI fragment), and older local ones are dropped.
cached="solus-sm-local-${sha:0:12}.tar.gz"
rm -f ~/YPKG/sources/solus-sm-local-*.tar.gz

# package.yml with that archive as its source.
mkdir "$tmp/pkg"
python3 - "$yml" "$tmp/pkg/package.yml" "file://$tarball#$cached" "$sha" "$version" "$release" <<'PY'
import sys, re
src, dst, url, sha, version, release = sys.argv[1:]
lines = open(src).read().split("\n")
out = []
skip = False
for l in lines:
    if skip:
        skip = False
        continue
    if l.startswith("source"):
        out += [l, f"    - {url} : {sha}"]
        skip = True
        continue
    l = re.sub(r"^version\s*:.*", f"version    : {version}", l)
    l = re.sub(r"^release\s*:.*", f"release    : {release}", l)
    out.append(l)
open(dst, "w").write("\n".join(out))
PY

"${deps[@]}" "$tmp/pkg/package.yml" || true
(cd "$tmp/pkg" && fakeroot "${build[@]}" -D "$src/packaging" package.yml)

ls -1 "$src"/packaging/solus-sm-"$version"-"$release"-*.eopkg
