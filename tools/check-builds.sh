#!/bin/sh
# Builds and tests the app with each module left out, with only one, and with
# none: a module must never be needed by the app or by another one.
# Last, with a backend the app has never heard of dropped in.
# Usage: tools/check-builds.sh [folder for the builds]
cd "$(dirname "$0")/.." || exit 1
out=${1:-$(mktemp -d)}
mkdir -p "$out"
bad=0
all="-Deopkg=disabled -Dflatpak=disabled -Dsnap=disabled -Dfirmware=disabled -Dsync_notes=disabled"

try() {
    name=$1; shift
    if meson setup "$out/$name" . "$@" >"$out/$name.log" 2>&1 && ninja -C "$out/$name" >>"$out/$name.log" 2>&1 \
       && meson test -C "$out/$name" --no-suite session >>"$out/$name.log" 2>&1
    then echo "ok    $name"; else echo "FAIL  $name ($out/$name.log)"; bad=1; fi
}

for m in eopkg third_party flatpak snap firmware sync_notes app; do try "without-$m" "-D$m=disabled"; done
for m in eopkg flatpak snap firmware sync_notes; do
    # shellcheck disable=SC2046,SC2086  # words on purpose
    try "only-$m" $(echo $all | sed "s/-D$m=disabled//")
done
# shellcheck disable=SC2086
try only-examples $all -Dexamples=true
# shellcheck disable=SC2086
try none $all

# A new package manager is a folder and nothing else.
copy=$(mktemp -d)
tar cf - --exclude=./.git --exclude=./build --exclude=./packaging . | tar xf - -C "$copy"
cp -r tests/drop-in "$copy/backends/drop-in"
(cd "$copy" && try drop-in $all && exit $bad) || bad=1
rm -rf "$copy"
exit $bad
