void main()
{
    vec2 uv = var_texcoord0;
    // Restore the original depth for the transparent geometry drawn next.
    gl_FragDepth = textureLod(gi_z,uv,0.0).r;
    vec4 color = textureLod(gi_source,uv,0.0);
    float z = gi_view_depth(gl_FragDepth);
    // The clear color already uses the destination's color space. Write it
    // explicitly so empty pixels survive the switch back to the scene target.
    if (z <= 0.0 || gl_FragDepth >= 1.0) {
        out_fragColor = vec4(color.rgb,1.0);
        return;
    }
    color.rgb = gi_unpack_hdr(color);
    color.rgb *= color.rgb;
    vec4 normal = textureLod(gi_normal,uv,0.0);
    float visibility = clamp(2.0*length(normal.rgb*2.0-1.0)-1.0,0.0,1.0);
    float gain = gi_screen.x > 0.0 ? gi_screen.x : visibility;
#ifdef GI_RESOLVE_ROUGH
    if (normal.a >= 0.55) {
        vec3 n = normalize(normal.rgb*2.0-1.0);
        vec4 light = gi_reconstruct_rough(uv,gi_view_point(uv,z),n,normal.a);
        vec3 response;
        vec3 incoming = gi_unpack_probe(textureLod(gi_probe,uv,0.0),response);
        color.rgb += gain*response*(light.rgb + incoming*light.a);
    }
    float r = normal.a;
#else
    float r = 0.5*normal.a;
#endif
    float influence = gi_polish(r);
    if (r < 0.5) {
        vec3 response;
        vec3 probe = gi_unpack_probe(textureLod(gi_probe,uv,0.0),response);
        vec3 n = normalize(normal.rgb*2.0-1.0);
        vec3 p = gi_view_point(uv,z);
        float nv = clamp(dot(n,normalize(-p)),0.0,1.0);
        vec4 hits = gi_blur(p,n,n,nv,r,false,12);
        // Each hit is premultiplied by its confidence. Only the
        // unsupported fraction uses the probe. Apply the BRDF once.
        color.rgb += gain*response*(probe*(1.0-influence*hits.a) + influence*hits.rgb);
    }
    if (gi_screen.x >= 0.0) color.rgb = drp_linear_to_srgb(max(color.rgb,vec3(0)));
    out_fragColor = vec4(color.rgb,1.0);
}
