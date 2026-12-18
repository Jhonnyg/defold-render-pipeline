#!/usr/bin/env bash
# Prepare the three dependencies for the local-engine Gallery project.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
drp="$here/../.."
lb=${LIGHTBAKER:?Set LIGHTBAKER to a Lightbaker checkout with its plugin and arm64-macos host built}
host=lightbaker/plugins/bin/arm64-macos
plugin=lightbaker/plugins/share/pluginLightbakerExt.jar
vantage=defold-vantage-0.4.0.zip

[[ -f "$drp/drp/features/gi/gi.lua" && -f "$lb/$plugin" && -x "$lb/$host/lightmap-bake" ]] || {
    echo 'Missing DRP, Lightbaker plugin or Apple silicon host. See README.md.' >&2
    exit 1
}
stage=$(mktemp -d "${TMPDIR:-/tmp}/gallery.XXXXXXXX")
stage=$(cd "$stage" && pwd)
trap 'rm -rf "$stage"' EXIT

# Keep ext.manifest for the editor and Bob plugin discovery. The local
# engine already provides drp_native. Gallery needs no native runtime from
# Lightbaker, only its authoring tools. Omit ZIP directory entries (-D)
# so Bob does not mistake editor/src for native code.
printf '[project]\ntitle = DRP\n[library]\ninclude_dirs = drp\n' > "$stage/game.project"
(cd "$stage" && zip -Xq drp.zip game.project)
(
    cd "$drp"
    zip -XqD -r "$stage/drp.zip" LICENSE drp -x 'drp/src/*' '*/.DS_Store'
)
printf '[project]\ntitle = Defold Lightbaker\n[library]\ninclude_dirs = lightbaker\n' > "$stage/game.project"
(cd "$stage" && zip -Xq lightbaker.zip game.project)
(
    cd "$lb"
    zip -XqD -r "$stage/lightbaker.zip" THIRD_PARTY_NOTICES.md lightbaker/ext.manifest \
        lightbaker/{assets,editor,lightbaker.editor_script} "$plugin" "$host" -x '*/.DS_Store'
)

if [[ -n "${VANTAGE_ZIP:-}" ]]; then
    cp "$VANTAGE_ZIP" "$stage/$vantage"
elif [[ -f "$here/libraries/$vantage" ]]; then
    cp "$here/libraries/$vantage" "$stage/$vantage"
else
    curl -fsSL https://github.com/Jhonnyg/defold-vantage/archive/refs/tags/0.4.0.zip -o "$stage/$vantage"
fi
unzip -tq "$stage/$vantage" defold-vantage-0.4.0/vantage/vantage_core.lua
mkdir -p "$here/libraries"
mv "$stage"/*.zip "$here/libraries/"
