"""Reproduce the two RGB reflection fits. Run with Blender in background mode.

This tool only verifies the shader constants. It is not part of a scene bake.
The integral uses bake.brdf's 1,024 samples per roughness and viewing angle.
"""
from pathlib import Path
import re
import sys

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import bake


def terms(x, y):
    # Cubics in the order used by reflectance.glsl, for both p and q.
    return np.stack((np.ones_like(x), x, x*x, x*x*x, y, x*y, x*x*y,
                     y*y, x*y*y, y*y*y), axis=-1)


def fit(basis, target, weights):
    # Minimize (p - target*q)/q, holding q fixed for each iteration.
    # Fix q's constant at 1 to exclude the trivial all-zero solution.
    matrix = np.column_stack((basis, -target[:, None]*basis[:, 1:]))
    denom = 1
    for _ in range(10):
        w = (weights/denom)[:, None]
        coeff = np.linalg.lstsq(matrix*w, target*w[:, 0], rcond=None)[0]
        denom = 1 + basis[:, 1:] @ coeff[10:]
    return np.insert(coeff, 10, 1)


def check():
    source = (HERE.parents[1] / 'drp/features/gi/reflectance.glsl').read_text()
    pairs = re.findall(r'vec2\(([-.0-9]+),\s*([-.0-9]+)\)', source)
    shader = np.insert(np.array(pairs, dtype=float), 10, 1, axis=0)
    rough = np.linspace(.04, 1, 100)
    x = np.sqrt((np.arange(128)+.5)/128)
    r, v = np.meshgrid(rough, x, indexing='ij')
    samples = np.linspace(0, 1, 257)
    rr, vv = np.meshgrid(.04 + .96*samples, samples)
    endpoints = []
    for i, f0 in enumerate((1., 0.)):
        exact = np.array([bake.brdf(value, f0) for value in rough], dtype=float).ravel()
        basis = terms(v.ravel(), (r*r if f0 else r).ravel())
        # Preserve small grazing contributions on dark reflectors.
        weights = np.ones_like(exact) if f0 else 1/(exact+.08)
        coeff = fit(basis, exact, weights)
        np.testing.assert_allclose(shader[:, i], coeff, atol=1e-6)
        num, den = np.split(shader[:, i], 2)
        fitted = np.clip((basis @ num)/(basis @ den), 0, 1)
        rms = np.sqrt(np.mean((fitted-exact)**2))
        print(f'F0 {f0:g}   RMS {rms:.5f}   peak {abs(fitted-exact).max():.5f}')
        assert rms < (.012 if f0 else .003)
        grid = terms(vv, rr*rr if f0 else rr)
        assert np.min(grid @ den) > .001
        endpoints.append(np.clip((grid @ num)/(grid @ den), 0, 1))

    # White furnace. Metallic interpolates between a white dielectric
    # (diffuse plus specular) and a single-scattering conductor.
    metal, bias = endpoints
    dielectric = .04*metal + .96*np.minimum(metal, bias)
    for m in (0., .1, .5, .9, 1.):
        reflected = (1-m)*dielectric + m*metal
        diffuse = (1-m)*(1-dielectric)
        assert np.all(diffuse+reflected <= 1+1e-6)


if __name__ == '__main__':
    check()
