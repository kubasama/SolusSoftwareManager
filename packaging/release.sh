#!/usr/bin/env bash
# Builds the Solus package of a tagged release.
#
#   packaging/release.sh            fill in package.yml for the version in meson.build, build the .eopkg
#   packaging/release.sh --publish  the same, then create the GitHub release and attach the .eopkg
#
# Before: bump the version in meson.build, add a <release> to the metainfo,
# commit, then `git tag vX.Y.Z && git push origin main vX.Y.Z`.
# Needs: curl, solbuild (sudo eopkg it solbuild && sudo solbuild init), gh for --publish.
set -euo pipefail
cd "$(dirname "$0")/.."

repo=kubasama/SolSoftwareManager
yml=packaging/package.yml
metainfo=data/io.github.kubasama.SolSoftwareManager.metainfo.xml
publish=0
[[ "${1:-}" == "--publish" ]] && publish=1

version=$(sed -n "s/^project('[^']*', *'vala', *'c', *version: *'\([^']*\)'.*/\1/p" meson.build)
[[ -n "$version" ]] || { echo "No version in meson.build" >&2; exit 1; }
tag="v$version"

grep -q "<release version=\"$version\"" "$metainfo" || { echo "$metainfo has no <release> for $version" >&2; exit 1; }
git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null || { echo "Tag $tag is not on GitHub yet" >&2; exit 1; }

url="https://github.com/$repo/archive/refs/tags/$tag.tar.gz"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/src.tar.gz" "$url"
sha=$(sha256sum "$tmp/src.tar.gz" | cut -d' ' -f1)

# A new version or a new source gets a new release number, as eopkg upgrades by release.
old_version=$(sed -n 's/^version *: *//p' "$yml")
old_source=$(grep -A1 '^source' "$yml" | tail -1)
release=$(sed -n 's/^release *: *//p' "$yml")
new_source="    - $url : $sha"
if [[ "$old_version" != "$version" || "$old_source" != "$new_source" ]]; then
    release=$((release + 1))
fi
sed -i -e "s/^version *:.*/version    : $version/" -e "s/^release *:.*/release    : $release/" "$yml"
python3 - "$yml" "$new_source" <<'PY'
import sys
path, line = sys.argv[1], sys.argv[2]
lines = open(path).read().split("\n")
i = lines.index("source     :")
lines[i + 1] = line
open(path, "w").write("\n".join(lines))
PY
echo "package.yml: $version-$release ($sha)"

(cd packaging && sudo solbuild build package.yml)
pkg=$(ls -t packaging/sol-sm-"$version"-"$release"-*.eopkg | grep -v dbginfo | head -1)
echo "Built $pkg"

if (( publish )); then
    gh release view "$tag" --repo "$repo" >/dev/null 2>&1 \
        || gh release create "$tag" --repo "$repo" --title "$tag" --generate-notes
    gh release upload "$tag" "$pkg" --repo "$repo" --clobber
    echo "Attached to https://github.com/$repo/releases/tag/$tag"
fi
echo "Commit $yml (and pspec_x86_64.xml if wanted) so the next release counts from here."
