#!/usr/bin/env bash
# Exercise the packaged example without changing anyone's active project.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/drp-gallery.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
cd "$root"
git ls-files -z LICENSE drp examples/gallery | tar -cf - --null -T - | tar -xf - -C "$scratch"
cd "$scratch/examples/gallery"

./package.sh
cp game.project "$scratch/original.project"
./gallery.sh install
./gallery.sh inspect | tee "$scratch/preview"
grep -q 'Bake .* /gallery#model' "$scratch/preview"
grep -q 'Skip .* /receiver#model' "$scratch/preview"
grep -q '/sun#light .*Live' "$scratch/preview"
test ! -f gallery/gallery.giz
./gallery.sh enable
./gallery.sh check
test -s gallery/gallery.giz
cp gallery/gallery.giz "$scratch/original.giz"

# Dim the print lamp. A fresh check must reject the old graph.
sed '/id: "print_light"/,/id: "plinth_light"/s/number: 10\.6/number: 3.2/' \
    gallery/gallery.collection > "$scratch/changed.collection"
mv "$scratch/changed.collection" gallery/gallery.collection
if ./gallery.sh build > "$scratch/stale.log" 2>&1; then
    echo 'Gallery accepted an outdated bake.' >&2
    exit 1
fi
grep -qi 'stale surface GI bake' "$scratch/stale.log"
./gallery.sh bake
./gallery.sh check
if cmp -s "$scratch/original.giz" gallery/gallery.giz; then
    echo 'Changing the print light should change the bake.' >&2
    exit 1
fi

./gallery.sh bundle
test -s "dist/DRP Gallery.app/Contents/Resources/game.arcd"
./gallery.sh restore
cmp "$scratch/original.project" game.project
./gallery.sh build
test -f build/play/game.projectc
test ! -f build/play/game.dmanifest
echo 'Gallery install, bake, stale check, rebake, bundle and restore passed.'
