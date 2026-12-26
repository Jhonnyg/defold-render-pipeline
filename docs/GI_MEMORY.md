# Surface GI memory budgets

Start with **High** and **Auto**. Open **F1 → Surface GI** and check
the MiB figure at the bottom of the panel. The first number estimates
the current GPU allocation for GI. The second gives the target for
the selected profile. If the panel says **over**, your chosen settings
stay active.

| Profile | Target | Gallery | Bistro | Amberwick |
| --- | ---: | ---: | ---: | ---: |
| Standard | 240 MiB | 133.2 MiB | 220.9 MiB | 186.1 MiB |
| High | 256 MiB | 147.2 MiB | 232.8 MiB | 198.0 MiB |
| Ultra | 272 MiB | 165.9 MiB | 241.3 MiB | 203.3 MiB |

These are desktop planning targets. They allow about 19–31 MiB above
the largest scene for each profile at roughly 1080p. A larger
bake, more probes or a higher resolution can exceed any of them.
Check your project's most demanding camera and resolution.

## What we measured

The Metal runs used eight moving objects, four moving spotlights,
128 links per patch and Auto reflections. Gallery rendered at
1920 × 1280 and the other scenes at 1920 × 1080. The comparison used
32-pixel polished probe faces for Standard and High, and a separate
64-pixel bake for Ultra. Changing the profile at runtime keeps the
loaded bake. High and Ultra use the same amount of target memory for
the same bake and viewport. Ultra reuses a blur target to keep a copy
of the background behind moving objects.

DRP adds the following fields to get `total_bytes`. One MiB is 1,048,576 bytes.

| Field | Includes |
| --- | --- |
| `buffer_bytes` | Surface data, solver scratch, probe data, denoising history and optional L1 and selective update storage |
| `shadow_bytes` | Sun and spotlight color and depth targets, 40 MiB together |
| `probe_atlas_bytes` | Filtered probe faces in RGBA16F |
| `probe_pass_bytes` | Probe-only targets, about 43.5 MiB at 1080p |
| `half_ssr_bytes` | Hybrid targets, about 55.4 MiB at 1080p |

Only one of the last two passes can be active. For a viewport of width
`w` and height `h`, let `p = w × h` and `q = ceil(w / 2) × ceil(h / 2)`.
The probe-only pass uses `20p + 8q` bytes and hybrid uses `24p + 16q`.
Depth is estimated at four bytes per pixel.

The breakdown fields `probe_bytes`, `volume_bytes`, `selection_bytes`,
`snapshot_bytes` and `denoise_bytes` are already part of `buffer_bytes`.
The active proxy list (`proxy_mask_bytes`) shares the cluster buffer,
so its allocation belongs to clustered lighting. These estimates exclude
the rest of the renderer, meshes, material textures, driver alignment,
transient copies, shader binaries and CPU memory. They cannot predict
the process's peak memory use.

## Check a project

Read the figures in the render script after drawing a representative
frame. The diagnostics reflect allocated buffers even when a particular
view skips a pass.

```lua
local drp = require("drp.drp")
local gi = drp.get_feature_diagnostics("gi")
if gi and gi.available then
    print(("%s GI uses %.1f of %.0f MiB%s"):format(gi.profile,
        gi.total_bytes / 1048576, gi.budget_bytes / 1048576,
        gi.budget_exceeded and " (over budget)" or ""))
end
```

## If a scene exceeds its target

1. If screen targets dominate, try **Standard** with **Auto**.
   Set `gi_probe_half = 0` under `[drp]` to shade probes directly and
   release the probe pass targets. Check frame time on the target device.
2. If `probe_bytes` dominates, reduce the polished face resolution or
   probe count in Lightbaker and rebake. **Off** releases targets and
   retains uploaded data for switching back. Disable **Bake Reflections**
   and rebake to remove the probe buffers too.
3. If surface storage dominates, try a wider patch spacing. Check the
   corners and thin geometry after rebaking. Use `gi_updates = auto` to
   avoid the extra reverse index used by selective updates.

See the [profile and reflection controls](../drp/features/gi/README.md#choosing-a-gi-profile)
for project settings and runtime commands.
