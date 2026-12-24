layout(std430, set=2, binding=8) readonly buffer TransferLight { vec4 light_data[]; };
#ifndef GI_DIFFUSE_ONLY
#include "/drp/features/gi/probe_layout.glsl"
#ifdef GI_PROBE_RECEIVER
uniform GiProbeSky { vec4 gi_probe_sky; vec4 gi_depth_options; };
#endif
// RPB1 follows the validated graph (including any optional ray table).
// Each RGB9E5 pair contains sun-only and full-light captures at the baked angle.
vec3 gi_probe_vector(uint index)
{
    return uintBitsToFloat(uvec3(graph[index],graph[index+1u],graph[index+2u]));
}

// Intersect the reflected ray with the room shell. A thin overlap between
// neighboring rooms can put a receiver just outside either projection box.
vec3 gi_probe_project(vec3 p, vec3 ray, vec3 eye, vec3 lo, vec3 hi)
{
    vec3 origin = clamp(p,lo,hi);
    vec3 side = mix(lo,hi,greaterThan(ray,vec3(0)));
    vec3 dist = abs(side-origin)/max(abs(ray),vec3(1e-7));
    dist = mix(dist,vec3(1e20),lessThan(abs(ray),vec3(1e-7)));
    return origin + ray * min(min(dist.x,dist.y),dist.z) - eye;
}

#ifdef GI_PROBE_RECEIVER
#include "/drp/features/gi/probe_depth.glsl"
#endif

vec3 gi_probe_lookup(uint i, vec2 f)
{
    vec3 a = mix(gi_decode_rgb(uintBitsToFloat(graph[i])),
                 gi_decode_rgb(uintBitsToFloat(graph[i+2u])),f.x);
    vec3 b = mix(gi_decode_rgb(uintBitsToFloat(graph[i+132u])),
                 gi_decode_rgb(uintBitsToFloat(graph[i+134u])),f.x);
    return mix(a,b,f.y);
}

vec4 gi_relight_lookup(uint i, vec2 f)
{
    vec4 a = mix(light_data[i],light_data[i+1u],f.x);
    vec4 b = mix(light_data[i+18u],light_data[i+19u],f.x);
    return mix(a,b,f.y);
}

#if !defined(GI_ROUGH_PASS) && !defined(GI_ATLAS_ONLY)
// Manual fallback when the atlas is unavailable or depth rejection is active.
vec3 gi_polished_texel(uint start, uint colors, uint i, float gain)
{
    vec3 rgb = light_data[start+i].rgb;
    if (gain > 0.0) rgb += gain*gi_decode_rgb(uintBitsToFloat(graph[colors+i]));
    return rgb;
}

vec3 gi_polished_lookup(uint start, uint colors, uint i, uint width, vec2 f, float gain)
{
    vec3 a = mix(gi_polished_texel(start,colors,i,gain),
                 gi_polished_texel(start,colors,i+1u,gain),f.x);
    vec3 b = mix(gi_polished_texel(start,colors,i+width,gain),
                 gi_polished_texel(start,colors,i+width+1u,gain),f.x);
    return mix(a,b,f.y);
}
#endif

#ifdef GI_PROBE_RECEIVER
uniform sampler2D gi_atlas;

// Address the same four guard texels as the manual bilinear lookup.
vec2 gi_face_texel(vec3 direction)
{
    uint face;
    vec2 uv = gi_face_uv(direction,face);
    return vec2(18u*face,0u) + uv*8.0 + 9.0;
}

vec4 gi_read_layer(vec2 pixel, float layer)
{
    vec2 uv = vec2(pixel.x,pixel.y+18.0*layer)*gi_depth_options.zy;
    return textureLod(gi_atlas,uv,0.0);
}

#ifndef GI_ROUGH_PASS
vec3 gi_polished_atlas(vec3 direction, uint firstLevel, uint side, float blendLevels)
{
    uint face;
    vec2 uv = gi_face_uv(direction,face);
    float tile = float(side+2u);
    vec2 origin = vec2(face%3u,2u*firstLevel+face/3u)*tile;
    origin.y += gi_depth_options.w;
    vec2 pixel = origin + 0.5*(uv*float(side)+tile);
    vec2 stepUV = gi_depth_options.zy;
    vec3 rgb = vec3(0.0);
    if (blendLevels < 1.0)
        rgb = (1.0-blendLevels)*textureLod(gi_atlas,pixel*stepUV,0.0).rgb;
    if (blendLevels > 0.0)
        rgb += blendLevels*textureLod(gi_atlas,(pixel+vec2(0,2.0*tile))*stepUV,0.0).rgb;
    return rgb;
}
#endif

vec4 gi_read_lobes(vec2 pixel, float layer, float low, float high)
{
    vec4 value = vec4(0.0);
    if (low > 0.0) value += low*gi_read_layer(pixel,layer);
    if (high > 0.0) value += high*gi_read_layer(pixel,layer+1.0);
    return value;
}

// Interpolate decoded source directions, never the bit patterns.
vec3 gi_emitter_lookup(uint i, vec2 f, out vec4 source)
{
    vec4 a = light_data[i], b = light_data[i+1u];
    vec4 c = light_data[i+18u], d = light_data[i+19u];
    source = mix(mix(gi_unpack_source(a.w),gi_unpack_source(b.w),f.x),
                 mix(gi_unpack_source(c.w),gi_unpack_source(d.w),f.x),f.y);
    return mix(mix(a.rgb,b.rgb,f.x),mix(c.rgb,d.rgb,f.x),f.y);
}
#endif

float gi_box_weight(uint meta, uint layoutMask, vec2 xz)
{
    if ((graph[meta+3u]&layoutMask)==0u) return 0.0;
    vec2 lower = uintBitsToFloat(uvec2(graph[meta+7u],graph[meta+12u]));
    vec2 upper = uintBitsToFloat(uvec2(graph[meta+11u],graph[meta+13u]));
    vec2 fade = uintBitsToFloat(uvec2(graph[meta+14u],graph[meta+15u]));
    vec2 w = smoothstep(vec2(0),fade,min(xz-lower,upper-xz));
    return w.x*w.y;
}

#if defined(GI_ATLAS_ONLY) && !defined(GI_DEFER_ROUGH)
#define GI_BROAD_FORWARD
// At the last baked roughness the BRDF uses just the broadest lobe.
// Its emitter lookup follows the bent ray in every box. Surface radiance
// and sky coverage still need the box projection at the receiver.
vec4 gi_broad_probe(uint base, vec3 p, vec3 ray, float gain, float local)
{
    vec2 emitter = gi_face_texel(ray);
    vec4 result = vec4(0.0);
    vec3 emission = vec3(0.0);
    float total = 0.0;
    uint count = graph[base+1u];
    for (uint k=0u;k<count;++k) {
        uint meta = base+GI_PROBE_HEADER+k*(GI_PROBE_META+GI_PROBE_TEXELS*GI_PROBE_PAIRS);
        float weight = gi_box_weight(meta,2u,p.xz);
        if (weight <= 0.0) continue;
        vec3 eye = gi_probe_vector(meta);
        vec3 box = gi_probe_project(p,ray,eye,gi_probe_vector(meta+4u),gi_probe_vector(meta+8u));
        float layer = float(3u*k+2u);
        result += weight*gi_read_layer(gi_face_texel(box),layer);
        // The renderer sets gain to zero when the atlas has no source rows.
        if (gain > 0.0) {
            vec4 mean = gi_read_layer(emitter,float(6u*count+k));
            vec3 light = gi_read_layer(emitter,float(3u*count)+layer).rgb;
            emission += weight*gi_source_weight(0u,mean,p-eye,false)*light;
        }
        total += weight;
    }
    if (total <= 0.0) return vec4(0.0);
    vec3 distant = mix(result.rgb,gi_probe_sky.rgb*result.a,local)+gain*emission;
    return vec4(distant/max(total,1e-7),local);
}
#endif

#ifdef GI_ROUGH_PASS
vec4 gi_probe_components(vec3 p, vec3 n, vec3 v, float r, vec4 settings)
#else
vec3 gi_probe_reflection(vec3 p, vec3 n, vec3 v, float r, vec4 settings, vec3 incoming)
#endif
{
    uint base = gi_probe_base();
#ifdef GI_ATLAS_ONLY
    const uint side = 16u;
#else
    uint side = graph[base+2u];
#endif
    bool relight = side == 16u;
    uint count = graph[base+1u];
#ifdef GI_ATLAS_ONLY
    // Mode 9 always projects into the local box layout (mode 5).
    const uint mode = 5u;
#else
    uint mode = uint(settings.x);
#endif
    bool projected = mode == 4u || mode == 5u;
    uint layoutMask = mode == 4u || mode == 6u ? 1u : 2u;
    vec3 ray = reflect(-v,n);
#ifdef GI_PROBE_RECEIVER
    // A broad GGX lobe sees more of the hemisphere above the surface.
    // Project its dominant direction instead of a grazing mirror ray.
#ifdef GI_ROUGH_PASS
    float support = gi_probe_sky.w;
#else
    float support = relight ? gi_probe_sky.w * smoothstep(0.99,1.0,var_gi.a) : 0.0;
#endif
    float alpha = clamp(r*r,0.0,1.0);
    float smoothness = 1.0-alpha;
    float bend = 1.0-smoothness*(sqrt(smoothness)+alpha);
    ray = mix(ray,n,support*bend);
#endif
#ifdef GI_BROAD_FORWARD
    // Keep the interpolated box weights when the optional grid is active.
    if (r >= GI_ROUGH && gi_depth_options.x <= 3.0) {
        float local = support*smoothstep(GI_SMOOTH,1.0,r);
        vec4 broad = gi_broad_probe(base,p,ray/max(length(ray),1e-6),settings.z,local);
#ifdef GI_ROUGH_PASS
        return broad;
#else
        return broad.rgb+incoming*broad.a;
#endif
    }
#endif
    uint level = r >= GI_MID ? 1u : 0u;
    float t = clamp(level == 0u ? (r-GI_SMOOTH)/(GI_MID-GI_SMOOTH) : (r-GI_MID)/(GI_ROUGH-GI_MID),0.0,1.0);
    // Filter radiance only. The receiver applies its own RGB response
    // once, at full resolution, even when the probe pass is reduced.
    float low = 1.0-t;
    float high = t;
    const uint stride = 6u*66u*66u*2u;
    vec4 result = vec4(0.0);
    vec4 fallback = vec4(0.0);
    vec3 emission = vec3(0.0);
    float total = 0.0;
    float available = 0.0;
    bool hasEmission = graph[base] == GI_PROBE_EMISSION;
    uint depthBase = gi_probe_tail(base,count)+1u;
    uint flags = 0u;
    if (graph[base] == GI_PROBE_DEPTH) {
        flags = graph[depthBase-1u];
        hasEmission = (flags & 1u) != 0u;
    }
#ifndef GI_ROUGH_PASS
    uint polishedSide = gi_polished_side(flags);
    float sharp = polishedSide > 0u ? clamp((GI_SMOOTH-r)/(GI_SMOOTH-0.20),0.0,1.0) : 0.0;
    uint levelMask = flags >> 16u;
    float polishedBlend = clamp((r-0.05)/0.15,0.0,1.0);
#endif
#ifdef GI_PROBE_RECEIVER
#ifdef GI_ATLAS_ONLY
    const bool correct = true, reject = false;
#ifdef GI_ROUGH_PASS
    const float parallax = 0.0;
#else
    float parallax = 1.0-smoothstep(0.40,0.56,r);
#endif
#else
    bool correct = projected && graph[base] == GI_PROBE_DEPTH && gi_depth_options.x > 0.5;
    // Broad lobes are insensitive to the precise hit on the room shell.
    // They can still be dominated by a nearby lamp, handled independently.
    bool selective = gi_depth_options.x > 2.5;
    bool reject = correct && !selective && gi_depth_options.x > 1.5;
    float parallax = selective ? 1.0-smoothstep(0.40,0.56,r) : 1.0;
#endif
    if (correct) ray /= max(length(ray),1e-6);
#endif
    uint iterations = count;
#ifdef GI_ATLAS_ONLY
    uint ids = 0u;
    float blend = 0.0;
    if (gi_depth_options.x > 3.0) {
        uint grid = base + uint(gi_depth_options.x);
        vec2 lo = uintBitsToFloat(uvec2(graph[grid],graph[grid+1u]));
        vec2 hi = uintBitsToFloat(uvec2(graph[grid+2u],graph[grid+3u]));
        vec2 xy = (p.xz-lo)*128.0/(hi-lo);
        if (all(greaterThanEqual(xy,vec2(0))) && all(lessThan(xy,vec2(128)))) {
            uint cell = grid + 4u + 2u*(uint(xy.y)*128u+uint(xy.x));
            ids = graph[cell];
            // Zero requests the exact box loop, including uncovered edges.
            if (ids != 0u) {
                iterations = ids > 255u ? 2u : 1u;
                vec4 weights = unpackUnorm4x8(graph[cell+1u]);
                vec2 f = fract(xy);
                blend = mix(mix(weights.x,weights.y,f.x),mix(weights.z,weights.w,f.x),f.y);
            }
        }
    }
#endif
    for (uint index=0u;index<iterations;++index) {
        uint k = index;
        float weight = 1.0;
#ifdef GI_ATLAS_ONLY
        if (ids != 0u) {
            k = ((ids >> (8u*index)) & 255u)-1u;
            weight = index == 0u ? 1.0-blend : blend;
        }
#endif
        uint words = relight ? GI_PROBE_TEXELS*GI_PROBE_PAIRS : 3u*stride;
        uint meta = base + GI_PROBE_HEADER + k*(GI_PROBE_META+words);
#ifdef GI_ATLAS_ONLY
        if (ids == 0u)
#endif
            weight = gi_box_weight(meta,layoutMask,p.xz);
        if (weight <= 0.0) continue;
        available += weight;
        vec3 direction = ray;
        vec3 eye = gi_probe_vector(meta);
        if (projected)
            direction = gi_probe_project(p,ray,eye,gi_probe_vector(meta+4u),gi_probe_vector(meta+8u));
        float visibility = 1.0;
#ifndef GI_ROUGH_PASS
        uint bits = levelMask == 0u ? 3u : (levelMask >> (2u*k)) & 3u;
        float narrow = bits == 0u ? 0.0 : sharp;
#endif
#ifdef GI_PROBE_RECEIVER
        float confidence = 1.0, hemisphere = 1.0;
        uint depth = depthBase+k*GI_DEPTH_WORDS;
        vec3 offset = p-eye;
        if (correct && parallax > 0.0) {
            vec3 projectedHit = gi_depth_project(depth,offset,ray,direction,n,r,confidence,hemisphere);
            direction = mix(direction,projectedHit,parallax);
            if (reject) {
                visibility = gi_depth_visible(depth,offset);
                // A single path cannot represent a hemisphere-wide lobe.
                float segment = gi_depth_visible(depth,mix(offset,direction,0.5));
                visibility *= mix(segment,1.0,smoothstep(GI_SMOOTH,GI_ROUGH,r));
            }
        }
#endif
#ifndef GI_ROUGH_PASS
        low = (1.0-t)*(1.0-narrow);
        if (narrow > 0.0) {
            // A single stored level is the 0.20 lobe. Smoother runtime
            // overrides clamp to that level without sampling another probe.
            uint firstLevel = gi_polished_before(flags,k);
            float blendLevels = bits == 3u ? polishedBlend : 0.0;
            vec3 radiance;
#ifdef GI_PROBE_RECEIVER
#ifndef GI_ATLAS_ONLY
            if (correct && selective && gi_depth_options.y > 0.0)
#endif
                radiance = gi_polished_atlas(direction,firstLevel,polishedSide,blendLevels);
#ifndef GI_ATLAS_ONLY
            else
#endif
#endif
#ifndef GI_ATLAS_ONLY
            {
                uint size = gi_polished_level(polishedSide);
                uint texels = gi_polished_before(flags,count)*size;
                uint start = gi_polished_light(count,hasEmission);
                uint first = gi_polished_base(depthBase,count,hasEmission);
                uint colors = gi_polished_sky(first,texels,flags) + texels/4u;
                vec2 frac;
                uint i = firstLevel*size + gi_probe_address(direction,polishedSide,frac);
                float gain = hasEmission ? settings.z : 0.0;
                radiance = vec3(0.0);
                if (blendLevels < 1.0)
                    radiance += (1.0-blendLevels)*gi_polished_lookup(start,colors,i,polishedSide+2u,frac,gain);
                if (blendLevels > 0.0)
                    radiance += blendLevels*gi_polished_lookup(start,colors,i+size,polishedSide+2u,frac,gain);
            }
#endif
#ifdef GI_PROBE_RECEIVER
            // The local diffuse estimate has no sharp directional detail.
            // Use it as a soft upper bound where the depth fit breaks down.
            float limit = max(incoming.r,max(incoming.g,incoming.b));
            float peak = max(radiance.r,max(radiance.g,radiance.b));
            float scale = min(1.0, limit/max(peak,1e-6));
            radiance *= mix(1.0,scale,(1.0-confidence)*support) * hemisphere;
#endif
            result.rgb += weight*visibility*narrow*radiance;
            fallback.rgb += weight*narrow*radiance;
            if (narrow >= 1.0) {
                total += weight*visibility;
                continue;
            }
        }
#endif
#ifdef GI_PROBE_RECEIVER
#ifndef GI_ATLAS_ONLY
        if (correct && selective && gi_depth_options.y > 0.0)
#endif
        {
            // The selective path never rejects overlapping probe weights.
            float layer = float(3u*k+level);
            vec2 pixel = gi_face_texel(direction);
            result += weight*gi_read_lobes(pixel,layer,low,high);
            if (hasEmission && settings.z > 0.0) {
                vec3 axis = mix(direction/max(length(direction),1e-6),ray,smoothstep(GI_SMOOTH,GI_ROUGH,r));
                pixel = gi_face_texel(axis);
                vec4 mean = gi_read_layer(pixel,float(6u*count+k));
                vec3 light = gi_read_lobes(pixel,float(3u*count)+layer,low,high).rgb;
                emission += weight*gi_source_weight(depth,mean,offset,false)*light;
            }
            total += weight;
            continue;
        }
#endif
#ifndef GI_ATLAS_ONLY
        vec2 f;
        uint uv = gi_probe_address(direction,side,f);
        if (relight) {
            uint start = gi_glossy()+k*GI_PROBE_TEXELS+level*GI_PROBE_LEVEL+uv;
            vec4 value = high*gi_relight_lookup(start+GI_PROBE_LEVEL,f);
            if (low > 0.0) value += low*gi_relight_lookup(start,f);
            fallback += weight*value;
            result += weight*visibility*value;
            if (hasEmission && settings.z > 0.0) {
                uint glow = start+count*GI_PROBE_TEXELS;
                float scale = 1.0;
#ifdef GI_PROBE_RECEIVER
                if (correct) {
                    // The emitting mesh need not lie on the box or even be
                    // resolved by a capture ray. Use its own range for broad lobes.
                    vec3 axis = mix(direction/max(length(direction),1e-6),ray,smoothstep(GI_SMOOTH,GI_ROUGH,r));
                    uint sampleUv = gi_probe_address(axis,side,f);
                    glow = glow-uv+sampleUv;
                    uv = sampleUv;
                }
#endif
                vec3 light;
#ifdef GI_PROBE_RECEIVER
                if (correct && selective) {
                    vec4 mean;
                    light = high*gi_emitter_lookup(glow+GI_PROBE_LEVEL,f,mean);
                    scale = gi_source_weight(depth,mean,offset,false);
                } else
#endif
                {
                    light = high*gi_relight_lookup(glow+GI_PROBE_LEVEL,f).rgb;
#ifdef GI_PROBE_RECEIVER
                    if (correct) {
                        uint field = gi_source_base(depthBase,count,k);
                        scale = gi_source_weight(depth,gi_source_field(field,uv,f),offset,reject);
                    }
#endif
                }
                if (low > 0.0) light += low*gi_relight_lookup(glow,f).rgb;
                emission += weight*scale*light;
            }
        } else {
            uint start = meta+GI_PROBE_META+level*stride+2u*uv+uint(settings.z);
            result.rgb += weight*(low*gi_probe_lookup(start,f)+high*gi_probe_lookup(start+stride,f));
        }
        total += weight*visibility;
#endif
    }
#ifdef GI_ATLAS_ONLY
    result /= max(available,1e-7);
#else
    if (available <= 0.0) return vec3(0.0);
    // Prefer visible neighbors. Where no probe has a reliable view,
    // fill the missing weight from the corrected lobe to avoid black holes.
    float missing = max(0.25*available-total,0.0);
    result = (result + fallback*(missing/max(available,1e-7))) / max(total+missing,1e-7);
#endif
    // The local diffuse gather has no view of the glowing mesh itself.
    // Add its filtered radiance exactly once, independent of the blend.
    emission *= settings.z/max(available,1e-7);
#ifdef GI_PROBE_RECEIVER
    // Incoming is irradiance / pi, before receiver albedo. Use it as a
    // local estimate of broad reflected surfaces. Direct sky isn't part
    // of that gather, so preserve the probe's escape term.
#ifdef GI_ROUGH_PASS
    // Reconstruct distant light and its local coefficient separately.
    // A receiver outside every box has neither contribution.
    float local = available > 0.0 ? support*smoothstep(GI_SMOOTH,1.0,r) : 0.0;
    return vec4(mix(result.rgb,gi_probe_sky.rgb*result.a,local)+emission,local);
#else
#ifdef GI_ATLAS_ONLY
    if (available <= 0.0) return vec3(0.0);
#endif
    vec3 localEstimate = incoming + gi_probe_sky.rgb*result.a;
    return mix(result.rgb,localEstimate,support*smoothstep(GI_SMOOTH,1.0,r)) + emission;
#endif
#else
    return result.rgb + emission;
#endif
}

#endif
