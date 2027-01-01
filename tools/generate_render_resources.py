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

    # The probe materials and shaders are the source templates. Static
    # and skinned receivers share the conventional glTF fragment program.
    opaque = (GI / "probe_opaque.material").read_text()
    for family in ("opaque", "mask", "model", "skinned"):
        if family == "skinned":
            material = (GI / "probe_skinned.material").read_text()
        else:
            material = opaque.replace("probe_opaque", f"probe_{family}")
            if family == "model":
                material = "".join(line for line in material.splitlines(keepends=True)
                                   if not line.startswith('fragment_constants { name: "cluster_'))
            if family != "opaque":
                yield GI / f"probe_{family}.material", material
        yield from probe_variants(material, family)
        yield from shadow_variants(material, family, opaque)

    volume = (GI / "volume_model.material").read_text().replace("volume_model", "volume_shadowed_model")
    volume = volume.replace("volume_shadowed_model.vp", "volume_model.vp")
    yield GI / "volume_shadowed_model.material", shadow_material(volume, opaque, True)


def shadow_material(material, opaque, add_grid):
    if add_grid:
        material += "".join(line for line in opaque.splitlines(keepends=True)
                            if line.startswith('fragment_constants { name: "cluster_'))
    receiver = (DRP / "features/shadows/receiver_opaque.material").read_text()
    material += "".join(line for line in receiver.splitlines(keepends=True)
                        if line.startswith('samplers { name: "drp_shadow_'))
    return material.replace('fragment_program: "/drp/features/gi/', 'fragment_program: "/drp/features/gi/shadowed_')


def shadow_variants(material, family, opaque):
    # Keep GI-only shaders small. Mixed scenes use the full ownership gather
    # for each layout to avoid multiplying the half-rate specializations.
    for variant in ("probe", "diffuse", "hybrid", "atlas", "rough", "half_probe"):
        stem = f"shadowed_{variant}_{family}"
        base = probe_material(material, family, variant).replace("drp_gi_", "drp_gi_shadowed_")
        yield GI / f"{stem}.material", shadow_material(base, opaque, family in ("model", "skinned"))
        if family != "skinned":
            source = "probe_mask.fp" if family == "mask" else "probe_opaque.fp"
            shader = probe_shader(source, variant)
            defines = "#define DRP_SHADOWS\n"
            if family == "model":
                defines += "#define GI_MODEL\n"
            shader = shader.replace("#define DRP_SURFACE_GI", defines + "#define DRP_SURFACE_GI")
            lighting = '#include "/drp/shaders/clustered_pbr.glsl"'
            yield GI / f"{stem}.fp", shader.replace(lighting, lighting + '\n#include "/drp/shaders/shadows.glsl"')


def probe_variants(material, family):
    # All variants share the probe vertex layout. Atlas-only shaders drop
    # the manual sampling path. The half-rate variants defer broad lobes.
    for variant in ("diffuse", "hybrid", "atlas", "rough", "half_probe"):
        stem = f"{variant}_{family}"
        yield GI / f"{stem}.material", probe_material(material, family, variant)
        if family != "skinned":
            yield GI / f"{stem}.fp", probe_shader(f"probe_{family}.fp", variant=variant)
        # Only the two half-rate capture layouts need these specializations.
        # Conventional and skinned models retain the full ownership gather.
        if family in ("opaque", "mask") and variant in ("rough", "half_probe"):
            for effect in ("bounce", "block", "local"):
                specialized = f"{variant}_{effect}_{family}"
                base = probe_material(material, family, variant)
                yield GI / f"{specialized}.material", base.replace(stem, specialized)
                yield GI / f"{specialized}.fp", probe_shader(f"probe_{family}.fp", variant=variant, effect=effect)


def probe_shader(source, variant, effect="full"):
    defines = ""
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
    return (GI / source).read_text().replace("#version 430\n", "#version 430\n" + defines, 1)


def probe_material(source, family, variant):
    unused = ()
    if variant in ("hybrid", "rough", "half_probe"):
        unused = ("drp_output_settings",)
    if variant == "diffuse":
        unused = ("gi_gloss", "gi_probe_sky", "gi_depth_options", "gi_atlas")
    material = "".join(line for line in source.splitlines(keepends=True)
                       if not any(f'name: "{key}"' in line for key in unused))
    material = material.replace(f"probe_{family}", f"{variant}_{family}")
    if family == "skinned":
        material = material.replace("/probe_model.fp", f"/{variant}_model.fp")
        material = material.replace(f"/{variant}_skinned.vp", "/probe_skinned.vp")
    return material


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
