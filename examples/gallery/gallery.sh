#!/usr/bin/env bash
# Gallery uses a prebuilt DRP engine. Keep Bob on the local machine.
set -euo pipefail

mode=${1:-run}
if [[ $# -gt 0 ]]; then shift; fi
bob=${BOB:-${DYNAMO_HOME:-}/share/java/bob.jar}
engine=${DMENGINE:-}
[[ "$bob" = /* ]] || bob="$PWD/$bob"
if [[ -n "$engine" && "$engine" != /* ]]; then engine="$PWD/$engine"; fi
cd "$(dirname "$0")"
engine=${engine:-bin/dmengine}
plugin=build/plugins/lightbaker/plugins/share/pluginLightbakerExt.jar

fail() { echo "$*" >&2; exit 1; }

serve() {
    for name in drp lightbaker defold-vantage-0.4.0; do
        [[ -s "libraries/$name.zip" ]] || fail 'Prepare the dependency archives with ./package.sh first.'
    done
    exec jwebserver -b 127.0.0.1 -p 18421 -d "$PWD/libraries"
}

run_bob() {
    [[ -f "$bob" ]] || fail 'Set BOB to bob.jar or set DYNAMO_HOME.'
    java -Djava.awt.headless=true -jar "$bob" --variant debug --platform arm64-macos --architectures arm64-macos \
        --build-server http://127.0.0.1:1 "$@"
}

install_dependencies() {
    mkdir -p build
    serve >build/libraries.log 2>&1 &
    pid=$!
    trap 'kill "$pid" 2>/dev/null || true' EXIT
    for _ in {1..100}; do
        if ! kill -0 "$pid" 2>/dev/null; then cat build/libraries.log >&2; exit 1; fi
        if grep -q 'http://127.0.0.1:18421/' build/libraries.log; then
            run_bob resolve
            return
        fi
        sleep 0.1
    done
    fail 'Local package server did not start. Check build/libraries.log.'
}

surface() {
    [[ -f "$bob" ]] || fail 'Set BOB to bob.jar or set DYNAMO_HOME.'
    [[ -f "$plugin" ]] || fail 'Run ./gallery.sh install before baking.'
    LIGHTBAKER_SMOOTH_CURVES="${LIGHTBAKER_SMOOTH_CURVES:-1}" \
    LIGHTBAKER_LINK_DIRECTIONS="${LIGHTBAKER_LINK_DIRECTIONS:-0}" \
    java --enable-native-access=ALL-UNNAMED -Djava.awt.headless=true -cp "$bob:$plugin" \
        com.defold.extension.pipeline.SurfaceGIBake "--$1" . /gallery/gallery.surfacegi
}

build() {
    # After restore the original collection runs with its live lights.
    if grep -Eq '^[[:space:]]*gi_path[[:space:]]*=' game.project; then
        surface check
    else
        echo 'Building the source collection without GI. Run ./gallery.sh enable to bake it.'
    fi
    # Defold prefers an adjacent game.dmanifest over loose resources. Keep the
    # runnable files separate so a previous bundle cannot mask later edits.
    if [[ "$mode" == run-relit ]]; then
        [[ -s gallery/gallery.rpl && -s gallery/gallery.giz ]] || fail 'Run ./gallery.sh enable and ./gallery.sh relight first.'
        run_bob --output "$1" --settings relight.settings build
    else
        run_bob --output "$1" build
    fi
}

require_engine() {
    [[ -f "$engine" && -x "$engine" ]] || fail 'Set DMENGINE to an existing Apple silicon engine with drp_native.'
}

case "$mode" in
    install) install_dependencies ;;
    serve) serve ;;
    inspect|enable|bake|check|restore) surface "$mode" ;;
    probes)
        tool=build/plugins/lightbaker/plugins/bin/arm64-macos/lightmap-bake
        request=build/surfacegi/gallery/gallery.surfacegirequest
        [[ -x "$tool" && -f "$request" ]] || fail 'Run ./gallery.sh enable before baking probes.'
        surface check
        "$tool" --bake-reflections "$request" --layout gallery/probes.txt --output gallery/gallery.rpb
        ;;
    relight)
        blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
        [[ -x "$blender" ]] || fail 'Set BLENDER to your Blender executable.'
        [[ -s gallery/gallery.giz ]] || fail 'Run ./gallery.sh enable before generating probe links.'
        surface check
        "$blender" --background --factory-startup --disable-autoexec --python-exit-code 1 \
            --python ../../tools/reflections/bake.py -- gallery/gallery.gltf gallery/gallery.giz \
            gallery/probes.txt gallery/gallery.rpl --material-aware --fit-eyes --cover-gaps 1
        ;;
    build) build build/play ;;
    run|run-relit)
        require_engine
        build build/play
        exec "$engine" --graphics-adapter=metal "$@" "$PWD/build/play/game.projectc"
        ;;
    bundle)
        require_engine
        build build/standalone
        # The build step cleans old engine binaries. Supply ours only for bundling.
        mkdir -p build/prebuilt/arm64-osx
        cp "$engine" build/prebuilt/arm64-osx/dmengine
        run_bob --output build/standalone --binary-output "$PWD/build/prebuilt" --bundle-output "$PWD/dist" bundle
        codesign --verify --deep --strict "dist/DRP Gallery.app"
        ;;
    *) fail "Usage: $0 install|serve|inspect|enable|bake|probes|relight|check|build|run|run-relit|bundle|restore" ;;
esac
