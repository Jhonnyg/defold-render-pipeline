"""Compare static regions rendered from the same bake on both Mesa drivers."""

import sys
from pathlib import Path

from PIL import Image
import numpy as np


def read(api, name):
    return np.asarray(Image.open(Path("results") / api / f"{name}.png"), dtype=np.float32)


# Exclude the moving sphere in Cornell and the controls in Gallery.
scene = sys.argv[1]
if scene == "gallery":
    shots = ["idle-3", "scene", "reflections"]
    area = np.s_[:256, :]
else:
    shots = ["scene", "indirect", "dim", "restore"]
    area = np.s_[105:255, 35:70]

with open("results/comparison.txt", "w") as report:
    for name in shots:
        vk = read("vulkan", name)[area]
        gl = read("opengl", name)[area]
        delta = np.abs(vk - gl)
        line = (f"{scene} {name} Vulkan={vk.mean():.3f} GL={gl.mean():.3f} "
                f"mean |RGB difference|={delta.mean():.4f} / 255")
        print(line)
        print(line, file=report)
        # Allow a few pixels of rasterization or rounding disagreement.
        if delta.mean() > 2:
            raise RuntimeError("Investigate differences between rendering APIs")
