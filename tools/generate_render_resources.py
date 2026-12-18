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

    # Conventional model receivers use the engine's light list directly.
    # Only the clustered materials need the cluster_* constants.
    opaque = (GI / "opaque.material").read_text()
    model = "".join(line for line in opaque.splitlines(keepends=True)
                    if not line.startswith('fragment_constants { name: "cluster_'))
    for family in ("opaque", "mask", "model"):
        for adaptive in (False, True):
            name = ("adaptive_" if adaptive else "") + family
            if name == "opaque":
                continue
            material = model if family == "model" else opaque
            material = material.replace("drp_gi_opaque", f"drp_gi_{name}")
            material = material.replace("/opaque.fp", f"/{name}.fp")
            if adaptive:
                material = material.replace("/receiver.vp", "/adaptive.vp")
            yield GI / f"{name}.material", material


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
