import importlib.util
import re
import shutil
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("prepare_compatibility", ROOT / "tools/prepare_compatibility.py")
exporter = importlib.util.module_from_spec(spec)
spec.loader.exec_module(exporter)


class RendererVariants(unittest.TestCase):
    def test_texture_filtering_covers_all_pbr_materials(self):
        drp = ROOT / "drp"
        feature = (drp / "features/textures/textures.lua").read_text()
        renderer = (drp / "drp.render").read_text()
        for material in drp.rglob("*.material"):
            samplers = re.findall(r'samplers\s*\{\s*name:\s*"(Pbr[^"]+)"', material.read_text())
            if samplers:
                # The renderer retains materials even before any matching model is spawned.
                self.assertIn(f'"/{material.relative_to(ROOT).as_posix()}"', renderer)
                self.assertIn(f'"{material.relative_to(drp).with_suffix("").as_posix()}"', feature)
                for sampler in samplers:
                    self.assertIn(f'hash("{sampler}")', feature)

    def test_program_selection(self):
        def programs(renderer):
            text = (ROOT / f"drp/{renderer}.render").read_text()
            entries = re.findall(r'render_resources\s*\{\s*name:\s*"([^"]+)"\s*path:\s*"([^"]+)"\s*\}', text)
            self.assertEqual(len(entries), text.count("render_resources"))
            self.assertEqual(len(entries), len(dict(entries)))
            for _, path in entries:
                self.assertTrue((ROOT / path.lstrip("/")).is_file(), path)
            return dict(entries)

        full, surface, clustered = (programs(name) for name in ("drp", "surface_gi", "clustered"))
        volumes = {"drp_gi_volume", "drp_gi_volume_sources", "drp_gi_volume_model", "drp_gi_volume_shadowed_model"}
        self.assertTrue(volumes.issubset(full))
        self.assertEqual(surface, {k: v for k, v in full.items() if k not in volumes})
        self.assertEqual(clustered, {k: v for k, v in surface.items() if "/features/gi/" not in v})
        self.assertIn("drp_cluster_assign", clustered)
        for name in ("clustered_skinned", "cluster_depth_skinned"):
            path = clustered[f"drp_{name}"]
            self.assertEqual(path, f"/drp/materials/{name}.material")
            material = (ROOT / path.lstrip("/")).read_text()
            self.assertIn('vertex_program: "/builtins/materials/gltf_skinned.vp"', material)
            self.assertIn('name: "pose_matrix_cache"', material)
        self.assertEqual(clustered["drp_shadow_contacts"], "/drp/features/shadows/contacts.material")
        for renderer in (full, surface, clustered, programs("compatibility")):
            self.assertEqual(renderer["drp_gtao_depth_skinned"], "/drp/features/gtao/depth_skinned.material")
            for stage in ("tiles", "neighbor", "gather"):
                name = "drp_motion_blur_" + stage
                self.assertEqual(renderer[name], f"/drp/features/motion_blur/{stage}.material")
                material = (ROOT / renderer[name].lstrip("/")).read_text()
                self.assertIn(f'tags: "{name}"', material)
                self.assertIn(f'fragment_program: "/drp/features/motion_blur/{stage}.fp"', material)
            for stage in ("edges", "weights", "blend", "resolve", "present", "resolve_motion", "motion", "motion_mask",
                          "motion_transparent", "motion_skinned"):
                name = ("drp_smaa_" if stage in ("edges", "weights", "blend") else "drp_taa_") + stage
                self.assertEqual(renderer[name], f"/drp/features/aa/{stage}.material")
                material = (ROOT / renderer[name].lstrip("/")).read_text()
                self.assertIn(f'tags: "{name}"', material)
                fragment = "motion" if stage == "motion_skinned" else stage
                self.assertIn(f'fragment_program: "/drp/features/aa/{fragment}.fp"', material)
            for stage in ("coc", "tiles", "dilate", "prefilter", "down", "gather", "blur", "guide", "temporal", "composite"):
                name = "drp_dof_" + stage
                self.assertEqual(renderer[name], f"/drp/features/dof/{stage}.material")
                material = (ROOT / renderer[name].lstrip("/")).read_text()
                self.assertIn(f'tags: "{name}"', material)
                self.assertIn(f'fragment_program: "/drp/features/dof/{stage}.fp"', material)
        self.assertNotIn("drp_gi_gather", full)
        for family in ("opaque", "mask", "model", "skinned"):
            self.assertNotIn("drp_gi_adaptive_" + family, full)
            for variant in ("diffuse", "probe", "atlas", "hybrid", "rough", "half_probe"):
                name = f"drp_gi_{variant}_{family}"
                material = (ROOT / surface[name].lstrip("/")).read_text()
                vertex = "probe_skinned" if family == "skinned" else "probe"
                fragment = "model" if family == "skinned" else family
                self.assertIn(f'/gi/{vertex}.vp"', material)
                self.assertIn(f'/gi/{variant}_{fragment}.fp"', material)
                self.assertEqual('name: "cluster_grid"' in material, fragment != "model")
                self.assertEqual('name: "gi_atlas"' in material, variant != "diffuse")
                self.assertNotIn('name: "gi_hits"', material)
                self.assertNotIn('name: "gi_source"', material)
                mixed = (ROOT / surface[f"drp_gi_shadowed_{variant}_{family}"].lstrip("/")).read_text()
                self.assertIn(f'/gi/shadowed_{variant}_{fragment}.fp"', mixed)
                for binding in ("cluster_grid", "cluster_debug", "drp_shadow_local", "drp_shadow_directional",
                                "drp_ao_projection", "drp_ao_texture"):
                    self.assertIn(f'name: "{binding}"', mixed)
                self.assertNotIn('name: "drp_shadow_local"', material)


class CompatibilityExport(unittest.TestCase):
    def test_reachable_resources_are_portable_and_source_is_unchanged(self):
        with tempfile.TemporaryDirectory() as tmp:
            project, output = Path(tmp) / "source", Path(tmp) / "export"
            project.mkdir()
            shutil.copytree(ROOT / "drp", project / "drp")
            settings = "[bootstrap]\nmain_collection = /main.collectionc\nrender = /drp/drp.renderc\n[drp]\ndefault_profile = ultra\n"
            (project / "game.project").write_text(settings)
            scene = '\n'.join(f'material: "/drp/materials/clustered_{s}.material"' for s in ("opaque", "mask", "transparent"))
            (project / "scene.model").write_text(scene)
            cached = project / ".internal/lib/cached.zip"
            cached.parent.mkdir(parents=True)
            cached.write_bytes(b"dependency archive")
            original = {p.relative_to(project): p.read_bytes() for p in project.rglob("*") if p.is_file()}
            exporter.prepare(project, output)
            for name, data in original.items():
                self.assertEqual((project / name).read_bytes(), data)
            self.assertEqual((output / "scene.model").read_text(), scene)
            self.assertEqual((output / ".internal/lib/cached.zip").read_bytes(), cached.read_bytes())
            self.assertIn("clustered_resources = 0", (output / "game.project").read_text())
            self.assertIn("default_profile = low", (output / "game.project").read_text())
            self.assertIn("fallback_profile = low", (output / "game.project").read_text())
            self.assertIn("render = /drp/compatibility.renderc", (output / "game.project").read_text())

            # Walk the actual material/include/render dependencies, starting
            # from all stock renderer paths and the unchanged model material slots.
            visited = set()
            def visit(path):
                # Engine and library resources are mounted outside the export.
                if path in visited or path.startswith(("/builtins/", "/defold-pbr/")):
                    return
                self.assertFalse(path.startswith("/drp/features/gi/"), path)
                visited.add(path)
                self.assertFalse(path.endswith((".compute", ".cp")), path)
                text = (output / path.lstrip("/")).read_text()
                if path.endswith((".fp", ".glsl")):
                    self.assertNotRegex(text, r"\bbuffer\s+\w+\s*\{")
                for reference in re.findall(r'"(/[^"\n]+)"', text):
                    if reference.endswith((".material", ".fp", ".vp", ".glsl", ".compute")):
                        visit(reference)
            for path in ("/drp/drp.render", "/drp/clustered.render", "/drp/surface_gi.render",
                         "/drp/compatibility.render", "/scene.model"):
                visit(path)
            self.assertGreater(len(visited), 8)
            for surface in ("opaque", "mask", "transparent"):
                self.assertIn(f'tags: "drp_cluster_{surface}"',
                    (output / f"drp/materials/clustered_{surface}.material").read_text())

    def test_refuses_existing_or_nested_output(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "source"
            source.mkdir()
            for output in (source, source / "export", Path(tmp)):
                with self.assertRaises(ValueError):
                    exporter.prepare(source, output)

    def test_settings_preserve_other_sections(self):
        before = "[drp]\ndefault_profile = ultra\n\n[display]\nwidth = 960\n"
        after = exporter.set_setting(before, "drp", "clustered_resources", "0")
        self.assertEqual(after.count("[drp]"), 1)
        self.assertIn("[display]\nwidth = 960", after)
        self.assertLess(after.index("clustered_resources"), after.index("[display]"))


if __name__ == "__main__":
    unittest.main()
