#!/usr/bin/env bash
# Build the material chart in an isolated project, using a local DRP engine.
set -euo pipefail
cd "$(dirname "$0")"
repo=$(cd ../.. && pwd)
baker=${LIGHTBAKER:-"$(dirname "$repo")/defold-lightbaker"}
bob=${BOB:-${DYNAMO_HOME:-}/share/java/bob.jar}
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
project=$PWD/build/project

function build_studio() {
    local plugin="$baker/lightbaker/plugins/share/pluginLightbakerExt.jar"
    [[ -s "$plugin" && -s "$bob" && -x "$blender" ]] || {
        echo 'Set LIGHTBAKER, BOB and BLENDER as described in README.md.' >&2
        exit 1
    }
    python3 generate.py
    mkdir -p "$project"/{drp,lightbaker}
    cp game.project "$project/"
    cp -R studio input "$project/"
    rsync -a --exclude=/ext.manifest --exclude=/src "$repo/drp/" "$project/drp/"
    rsync -a "$baker/lightbaker/plugins/" "$project/lightbaker/plugins/"
    (
        cd "$project"
        LIGHTBAKER_SMOOTH_CURVES=1 java --enable-native-access=ALL-UNNAMED -Djava.awt.headless=true \
            -cp "$bob:$plugin" com.defold.extension.pipeline.SurfaceGIBake --enable . /studio/rack.surfacegi
        local probe_args=(studio/rack.gltf studio/rack.giz studio/probes.txt studio/rack.rpl)
        if [[ ${POLISHED_SIDE:-32} != 0 ]]; then
            probe_args+=(--polished-side "${POLISHED_SIDE:-32}")
        fi
        "$blender" -b --factory-startup --disable-autoexec --python-exit-code 1 \
            --python "$repo/tools/reflections/bake.py" -- "${probe_args[@]}"
        # The bake action picks medium. Restore the profile used for the test.
        printf '[drp]\ndefault_profile = ultra\n' > studio.settings
        java -Djava.awt.headless=true --enable-native-access=ALL-UNNAMED -jar "$bob" --platform arm64-macos \
            --architectures arm64-macos --settings studio.settings --build-server http://127.0.0.1:1 build
    )
}

case "${1:-}" in
    build) build_studio ;;
    cycles)
        python3 generate.py
        mkdir -p build
        for scene in rack marker; do
            if [[ "$scene" == marker ]]; then
                options=(--samples 192 --marker)
            else
                options=(--samples 256)
            fi
            "$blender" -b --factory-startup --disable-autoexec --python-exit-code 1 \
                --python cycles.py -- "build/$scene.exr" "${options[@]}"
        done
        ;;
    off|probe|hybrid|layer)
        [[ -s "$project/build/default/game.projectc" ]] || { echo 'Run ./studio.sh build first.' >&2; exit 1; }
        specular=1
        mode=9
        layers=0
        case "$1" in
            off) specular=0 ;;
            probe) mode=5 ;;
            layer) layers=1 ;;
        esac
        shift
        cd "$project/build/default"
        exec "${DMENGINE:?Set DMENGINE to a DRP-enabled Defold engine}" --graphics-adapter=metal \
            --config=drp.gi_specular=$specular --config=drp.gi_reconstruction=$mode \
            --config=drp.gi_ssr_layers=$layers "$@" "$PWD/game.projectc"
        ;;
    *) echo 'Usage: ./studio.sh build|cycles|off|probe|hybrid|layer' >&2; exit 1 ;;
esac
