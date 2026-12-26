#!/usr/bin/env bash
# Build the public examples, without loading renderer files from the checkout.
set -euo pipefail

scene=${1:?Pass gallery or cornell}
case "$scene" in gallery|cornell) ;; *) exit 2 ;; esac
version=0.2.0-rc.2
url="https://github.com/Jhonnyg/defold-render-pipeline/releases/download/v$version"
root="$PWD"
work="$(mktemp -d)"
cd "$work"
for file in SHA256SUMS DRP-Gallery.zip DRP-Cornell.zip "defold-render-pipeline-$version.zip"; do
    curl -fsSL --retry 4 "$url/$file" -o "$file"
done
sha256sum --check SHA256SUMS
unzip -q "DRP-${scene^}.zip"

# Use the same Bob and native extension SDK for both graphics APIs.
curl -fsSL --retry 4 https://github.com/defold/defold/releases/download/1.14.3-beta/bob.jar -o bob.jar
echo '1d235c5b49b599fe5d3df62d435a93ec86ffc76bbab95eee92e01909cd7d4fba  bob.jar' | sha256sum --check
java -jar bob.jar --version
cd "$scene"
bob=(java -Djava.awt.headless=true -jar "$work/bob.jar" --variant debug --platform x86_64-linux)
grep -Fx "dependencies#0 = $url/defold-render-pipeline-$version.zip" game.project
grep -Fx 'dependencies#1 = https://github.com/Jhonnyg/defold-lightbaker/releases/download/v0.3.0/defold-lightbaker-0.3.0.zip' game.project
"${bob[@]}" resolve
sha256sum .internal/lib/*.zip | tee "$root/results/dependencies.txt"
grep -Fq "$(sha256sum "$work/defold-render-pipeline-$version.zip" | cut -d' ' -f1)" "$root/results/dependencies.txt"
grep -Fq '20d41c0b07ca0e543a993a690a5bce797ef0386cbc274cf07d95e89006b3cc37' "$root/results/dependencies.txt"

plugin=build/plugins/lightbaker/plugins/share/pluginLightbakerExt.jar
for stage in inspect enable check; do
    java --enable-native-access=ALL-UNNAMED -Djava.awt.headless=true -cp "$work/bob.jar:$plugin" \
        com.defold.extension.pipeline.SurfaceGIBake "--$stage" . "/$scene/$scene.surfacegi"
done
sha256sum "$scene/$scene.giz" > "$root/results/bakes.txt"
if [[ "$scene" == gallery ]]; then
    sha256sum gallery/gallery_gi/reflections.rpl >> "$root/results/bakes.txt"
fi

"${bob[@]}" --archive --bundle-output "$root/play" --debug-output-spirv true --debug-output-glsl true build bundle
test -x "$root"/play/*/*.x86_64
