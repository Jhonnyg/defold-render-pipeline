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
test -s gallery/gallery_gi/reflections.rpl
grep -qx 'gi_profile = high' game.project
grep -qx 'gi_reflections = auto' game.project
grep -qx 'gi_group_labels = Sky,Skylight,Art lights' game.project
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

# Request WGSL without an app manifest, which would also request a remote
# engine build. The scratch project only needs Bob's local shader tools.
mkdir webgpu
cat > webgpu/ext.manifest <<'EOF'
name: "webgpu"
platforms:
  wasm-web:
    context:
      excludeSymbols: [GraphicsAdapterOpenGL]
      symbols: [GraphicsAdapterWebGPU]
EOF
java -Djava.awt.headless=true -jar "${BOB:-${DYNAMO_HOME:-}/share/java/bob.jar}" \
    --variant debug --platform wasm-web --architectures wasm-web \
    --build-server http://127.0.0.1:1 --output build/webgpu build
mv webgpu "$scratch/"
python3 - <<'PY'
import re
from pathlib import Path

root = Path("build/webgpu")
for name in ("actors", "diffuse", "selective"):
    assert b"@compute" in (root / f"drp/features/gi/{name}.spc").read_bytes(), name

# Tint can emit valid WGSL that fails pipeline creation. Chrome counts
# front_facing against the same 16-input limit as the user varyings.
receivers = 0
for shader in root.rglob("*.spc"):
    for args in re.findall(rb"@fragment\s+fn\s+\w+\((.*?)\)\s*->", shader.read_bytes(), re.S):
        if b"var_gi_anchor" in args:
            receivers += 1
            count = args.count(b"@location") + args.count(b"@builtin(front_facing)")
            assert count <= 16, f"{shader} needs {count} fragment inputs"
assert receivers, "No WGSL GI receivers found"
print(f"Gallery WebGPU shader checks passed for {receivers} receiver programs.")
PY

./gallery.sh restore
cmp "$scratch/original.project" game.project
./gallery.sh build
test -f build/play/game.projectc
test ! -f build/play/game.dmanifest
echo 'Gallery install, bake, stale check, rebake, bundle and restore passed.'

# The compatibility exporter expects a local drp directory. Use the same
# library contents and the restored collection with its original lights.
host="$scratch/host"
mkdir "$host"
cp -R gallery input gallery.sh "$host/"
sed '/^dependencies#/d' game.project > "$host/game.project"
unzip -q libraries/drp.zip 'drp/*' -d "$host"
tar -xf libraries/defold-vantage-0.4.0.zip -C "$host" --strip-components 1 '*/vantage/*'
python3 "$root/tools/prepare_compatibility.py" --project "$host" --output "$scratch/portable"
"$scratch/portable/gallery.sh" bundle

# Check the actual bundle graphs. Lua modules may be reachable through the
# preset registry even when none of the GI programs or materials are loaded.
python3 - "$scratch/portable" <<'PY'
import json
import sys
from pathlib import Path


def graph(project):
    path = Path(project) / "build/standalone/game.graph.json"
    return json.loads(path.read_text())


enabled = graph(".")
portable = graph(sys.argv[1])
for path in ("/gallery/gallery.giz", "/gallery/gallery_gi/reflections.rpl", "/drp/features/gi/relight.computec",
             "/drp/features/gi/update.computec",
             "/drp/features/gi/diffuse.computec", "/drp/features/gi/invert.computec", "/drp/features/gi/changed.computec",
             "/drp/features/gi/scatter.computec", "/drp/features/gi/selective.computec"):
    if path not in enabled["outputs"]:
        sys.exit(f"Missing resource in the Gallery GI bundle: {path}")
for path in ("/drp/features/gi/gather.computec", "/drp/features/gi/adaptive_opaque.materialc",
             "/drp/features/gi/screen.luac"):
    if path in enabled["outputs"]:
        sys.exit(f"Retired reflection resource in the Gallery GI bundle: {path}")
for path in ("/gallery/gallery.collectionc", "/drp/compatibility.renderc"):
    if path not in portable["bootstrap"]:
        sys.exit(f"Expected the compatibility bundle to start with {path}")
for path in portable["outputs"]:
    if path.endswith((".computec", ".giz", ".rpl")) or (
        path.startswith("/drp/features/gi/") and not path.endswith(".luac")
    ):
        sys.exit(f"Unexpected resource in the Gallery compatibility bundle: {path}")
PY
echo 'Gallery GI and compatibility bundle checks passed.'
