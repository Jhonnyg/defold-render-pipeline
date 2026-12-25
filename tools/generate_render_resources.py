"""Generate checked-in renderer and receiver variants for Defold."""
import argparse
from pathlib import Path

DRP = Path(__file__).resolve().parents[1] / "drp"
GI = DRP / "features/gi"


def variants():
    # Keep one resource per line in drp.render, the complete renderer.
    resources = (DRP / "drp.render").read_text().splitlines(keepends=True)
    for name, prefix in (("clustered", "drp_gi_"), ("surface_gi", "drp_gi_volume")):
        yield DRP / f"{name}.render", "".join(
            line for line in resources if f'name: "{prefix}' not in line
        )

    # Opaque actors keep the same material contract, with a separate draw tag
    # so the background can be sampled before they cover it.
    opaque_actor = (DRP / "materials/clustered_opaque.material").read_text()
    yield DRP / "materials/clustered_moving.material", opaque_actor.replace(
        "drp_clustered_opaque", "drp_clustered_moving").replace("drp_cluster_opaque", "drp_cluster_moving")

    # Conventional model receivers use the engine's light list directly.
    # Only the clustered materials need the cluster_* constants.
    opaque = (GI / "opaque.material").read_text()
    model = "".join(line for line in opaque.splitlines(keepends=True)
                    if not line.startswith('fragment_constants { name: "cluster_'))
    for family in ("opaque", "mask", "model"):
        for adaptive in (False, True):
            name = ("adaptive_" if adaptive else "") + family
            material = model if family == "model" else opaque
            material = material.replace("drp_gi_opaque", f"drp_gi_{name}")
            material = material.replace("/opaque.fp", f"/{name}.fp")
            if adaptive:
                material = material.replace("/receiver.vp", "/adaptive.vp")
            if name != "opaque":
                yield GI / f"{name}.material", material
            if adaptive:
                yield from probe_variants(material, name, family)

    # The existing edge threshold of zero disables adaptive interpolation.
    # This lets the probe path share one variant for either receiver setting.
    yield GI / "probe.vp", probe_shader("adaptive.vp")
    yield GI / "probe_skinned.vp", probe_shader("receiver_skinned.vp", skinned=True)
    yield from probe_variants((GI / "receiver_skinned.material").read_text(),
                              "receiver_skinned", "skinned")


def probe_variants(material, name, family):
    # All variants share the probe vertex layout. Atlas-only shaders drop
    # the manual sampling path. The half-rate variants defer broad lobes.
    for variant in ("diffuse", "probe", "hybrid", "atlas", "rough", "half_probe"):
        stem = f"{variant}_{family}"
        yield GI / f"{stem}.material", probe_material(material, name, family, variant)
        if family != "skinned":
            yield GI / f"{stem}.fp", probe_shader(f"{name}.fp", variant=variant)
        # Only the two half-rate capture layouts need these specializations.
        # Conventional and skinned models retain the full ownership gather.
        if family in ("opaque", "mask") and variant in ("rough", "half_probe"):
            for effect in ("bounce", "block", "local"):
                specialized = f"{variant}_{effect}_{family}"
                base = probe_material(material, name, family, variant)
                yield GI / f"{specialized}.material", base.replace(stem, specialized)
                yield GI / f"{specialized}.fp", probe_shader(f"{name}.fp", variant=variant, effect=effect)


def probe_shader(source, skinned=False, variant="probe", effect="full"):
    defines = "#define GI_PROBE_RECEIVER\n"
    if effect in ("block", "local"):
        defines += "#define GI_SKIP_BOUNCE\n"
    if effect in ("bounce", "local"):
        defines += "#define GI_SKIP_BLOCK\n"
    if variant == "diffuse":
        defines += "#define GI_DIFFUSE_ONLY\n"
    if variant in ("atlas", "rough", "half_probe"):
        defines += "#define GI_ATLAS_ONLY\n"
    if variant == "half_probe":
        defines += "#define GI_PROBE_HALF\n"
    if variant in ("rough", "half_probe"):
        defines += "#define GI_DEFER_ROUGH\n"
    if variant in ("hybrid", "rough", "half_probe"):
        defines += "#define GI_HALF_SSR\n"
    if skinned:
        defines += "#define GI_ADAPTIVE\n"
    return (GI / source).read_text().replace("#version 430\n", "#version 430\n" + defines, 1)


def probe_material(source, name, family, variant):
    unused = ("gi_vertex_gains", "gi_vertex_gloss", "gi_screen", "gi_source", "gi_hits")
    if variant in ("hybrid", "rough", "half_probe"):
        unused += ("drp_output_settings",)
    if variant == "diffuse":
        unused += ("gi_gloss",)
    material = "".join(line for line in source.splitlines(keepends=True)
                       if not any(f'name: "{key}"' in line for key in unused))
    material = material.replace(f"drp_gi_{name}", f"drp_gi_{variant}_{family}")
    if variant != "diffuse":
        material += 'fragment_constants { name: "gi_probe_sky" type: CONSTANT_TYPE_USER }\n'
        material += 'fragment_constants { name: "gi_depth_options" type: CONSTANT_TYPE_USER }\n'
        material += ('samplers { name: "gi_atlas" wrap_u: WRAP_MODE_CLAMP_TO_EDGE wrap_v: WRAP_MODE_CLAMP_TO_EDGE '
                     'filter_min: FILTER_MODE_MIN_LINEAR filter_mag: FILTER_MODE_MAG_LINEAR }\n')
    material = material.replace("/adaptive.vp", "/probe.vp").replace("/receiver_skinned.vp", "/probe_skinned.vp")
    if family == "skinned":
        return material.replace("/model.fp", f"/{variant}_model.fp")
    return material.replace(f"/{name}.fp", f"/{variant}_{family}.fp")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail if any variant is stale")
    args = parser.parse_args()
    stale = False
    for path, text in variants():
        if path.is_file() and path.read_text() == text:
            continue
        if args.check:
            stale = True
            print(f"Regenerate {path.name} with python3 tools/generate_render_resources.py")
        else:
            path.write_text(text)
    return int(stale)


if __name__ == "__main__":
    raise SystemExit(main())
