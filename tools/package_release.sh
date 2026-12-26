#!/usr/bin/env bash
# Package the committed renderer and standalone examples for a stable or release candidate tag.
set -euo pipefail
cd "$(dirname "$0")/.."
tag=${1:?Pass a tag such as v0.1.0 or v0.1.0-rc.3}
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$ ]] || exit 1
archive="defold-render-pipeline-${tag#v}.zip"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
out="$PWD/build/release/$tag"
mkdir -p "$stage/library" "$stage/cornell" "$stage/gallery" "$out"

# The dependency must have one game.project and no dependency on example assets.
git archive HEAD LICENSE drp | tar -xf - -C "$stage/library"
printf '[project]\ntitle = Defold Render Pipeline\nversion = %s\n\n[library]\ninclude_dirs = drp\n' "${tag#v}" > "$stage/library/game.project"
for scene in cornell gallery; do
    git archive "HEAD:examples/$scene" "$scene" input game.project README.md .gitignore .defignore | tar -xf - -C "$stage/$scene"
    cp "$stage/library/LICENSE" "$stage/$scene/"
done

# Gallery uses a loopback server in the development checkout. Ship the same
# published DRP and Lightbaker pair as Cornell, plus the camera package.
pins="$stage/cornell/game.project"
grep -Fxq "dependencies#0 = https://github.com/Jhonnyg/defold-render-pipeline/releases/download/$tag/$archive" "$pins" || {
    echo 'Update the Cornell dependency to match the release tag.' >&2
    exit 1
}
grep -Eq '^dependencies#1 = https://github.com/Jhonnyg/defold-lightbaker/releases/download/v[^/]+/defold-lightbaker-[^/]+\.zip$' "$pins"
grep '^dependencies#[01] = ' "$pins" > "$stage/dependencies"
echo 'dependencies#2 = https://github.com/Jhonnyg/defold-vantage/archive/refs/tags/0.4.0.zip' >> "$stage/dependencies"
sed -e "/^dependencies#0 = /r $stage/dependencies" -e '/^dependencies#/d' "$stage/gallery/game.project" > "$stage/project"
mv "$stage/project" "$stage/gallery/game.project"
grep '^dependencies#' "$stage/gallery/game.project" | cmp - "$stage/dependencies"
# The standalone project has no checkout scripts or local dependency server.
sed '/^## Run from a development checkout$/,$d' examples/gallery/README.md > "$stage/gallery/README.md"
if grep -Eq '127\.0\.0\.1|gallery\.sh|package\.sh' "$stage/gallery/"{game.project,README.md}; then
    echo "The Gallery release still references the local development setup." >&2
    exit 1
fi
grep -q '^bake_reflections: true$' "$stage/gallery/gallery/gallery.surfacegi"
test -s "$stage/library/drp/src/drp.cpp"
for renderer in drp clustered surface_gi compatibility; do
    test -s "$stage/library/drp/$renderer.render"
done
for resource in diffuse.compute rebounce.compute atlas.material hybrid_trace.material hybrid_resolve.material; do
    test -s "$stage/library/drp/features/gi/$resource"
done
# Do not publish a sample or installation guide that points at another build.
while IFS= read -r link; do
    grep -Fq "$link" README.md
    grep -Fq "$link" docs/RELEASE.md
done < <(sed -n 's/^dependencies#[01] = //p' "$pins")
test "$(find "$stage/library" -name game.project | wc -l)" -eq 1

# Always create fresh archives so deleted files cannot survive a rebuild.
(cd "$stage/library" && zip -Xqr "$stage/$archive" game.project LICENSE drp)
(cd "$stage" && zip -XqDr DRP-Cornell.zip cornell && zip -XqDr DRP-Gallery.zip gallery)
for file in "$archive" DRP-Cornell.zip DRP-Gallery.zip; do
    unzip -tq "$stage/$file"
    mv "$stage/$file" "$out/"
done
echo "Packaged $out"
