#!/usr/bin/env bash
# Build the isolated Gallery demo using an existing DRP-enabled Metal engine.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
scene=${1:?Use gallery}
action=${2:-run}
[[ $scene == gallery ]] || { echo 'Use gallery' >&2; exit 2; }
shift "$(( $# > 1 ? 2 : 1 ))"
base=${CROWD_OUTPUT:-"$root/build/crowd"}
dest="$base/$scene"
gallery=${GALLERY:-"$root/examples/gallery"}
engine=${DMENGINE:-"$gallery/bin/dmengine"}
vantage=${VANTAGE_ZIP:-"$gallery/libraries/defold-vantage-0.4.0.zip"}
blender=${BLENDER:-"/Applications/Blender.app/Contents/MacOS/Blender"}
bob=${BOB:-"${DYNAMO_HOME:-}/share/java/bob.jar"}
python=${PYTHON:-python3}
if [[ $action == run || $action == verify ]]; then
    if [[ $action == verify ]]; then set -- --config=crowd.validate=1 "$@"; fi
    exec "$engine" --graphics-adapter=metal --config=display.high_dpi=0 --config=drp.draw_gui=0 "$@" "$dest/build/default/game.projectc"
fi
[[ $action == build ]] || { echo 'Use build, run, or verify' >&2; exit 2; }
test -f "$gallery/gallery/gallery_gi/main.collection"
test -f "$gallery/gallery/gallery.giz"
test -f "$vantage"
test -f "$bob"
mkdir -p "$base"
src="$gallery/gallery/gallery.gltf"
giz="$gallery/gallery/gallery.giz"
"$python" "$here/stage.py" --dest "$dest" --gallery "$gallery" --vantage "$vantage" --giz "$giz"
"$blender" -b --factory-startup --python-exit-code 1 -P "$here/bake.py" -- "$src" "$giz" "$dest/crowd"
cd "$dest"
java -Djava.awt.headless=true -XX:+UseSerialGC -Xmx2200m -jar "$bob" --platform arm64-macos \
    --architectures arm64-macos --build-server http://127.0.0.1:1 build
