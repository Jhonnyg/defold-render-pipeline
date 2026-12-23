#!/usr/bin/env python3
"""Export an editable project with authored mask and normal mips for one DRP model."""

import argparse
from pathlib import Path
import re
import subprocess

from prepare_compatibility import copy_project, set_setting


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bob", required=True, type=Path, help="Bob jar with KTX2 import support")
    parser.add_argument("--project", default=root, type=Path)
    parser.add_argument("--model", default=Path("examples/sponza/sponza.model"), type=Path,
                        help="Project-relative model with explicit DRP texture bindings")
    parser.add_argument("--cutoff", default=0.5, type=float, help="Shared effective cutoff for masked slots")
    parser.add_argument("--output", required=True, type=Path, help="New directory outside the source tree")
    args = parser.parse_args()
    if not args.bob.is_file() or not 0 < args.cutoff <= 1:
        parser.error("Provide a Bob jar and a cutoff in (0, 1]")
    model = args.model
    if (model.is_absolute() or ".." in model.parts or model.suffix != ".model"
            or not (args.project / model).is_file()):
        parser.error("Expected an existing project-relative .model path")
    try:
        output = copy_project(args.project, args.output)
        tool = root / "drp/features/textures/PbrMips.java"
        baked = model.with_suffix(".baked.model")
        subprocess.run(["java", "-Djava.awt.headless=true", "-cp", args.bob.resolve(), tool,
                        "model", model, baked, str(args.cutoff)], cwd=output, check=True)
        (output / baked).replace(output / model)
        project = output / "game.project"
        settings = project.read_text()
        if not re.search(r"^\s*texture_profiles\s*=", settings, re.M):
            settings = set_setting(settings, "graphics", "texture_profiles",
                                   "/drp/features/textures/pbr.texture_profiles")
        if not re.search(r"^\s*texture_filtering\s*=", settings, re.M):
            settings = set_setting(settings, "drp", "texture_filtering", "4x")
        project.write_text(settings)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Could not prepare mipmaps: {error}\n")
    print(f"Build the exported project at {output}")


if __name__ == "__main__":
    main()
