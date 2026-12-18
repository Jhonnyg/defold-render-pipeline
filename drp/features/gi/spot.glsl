// First native spotlight, in the same engine-owned order as gi_sun().
int gi_spot() {
    int count=light_count();
    for(int i=0;i<count;++i)
        if(int(lights[i].params.x)==LIGHT_SPOT) return i;
    return -1;
}
vec4 gi_beam(vec3 p,int i) {
    vec3 axis=light_normalize(lights[i].direction_range.xyz);
    vec3 u=normalize(cross(abs(axis.y)<.99?vec3(0,1,0):vec3(0,0,1),axis));
    vec3 d=p-lights[i].position.xyz;
    float scale=tan(clamp(.5*lights[i].params.w,.02,1.56));
    float z=dot(d,axis);
    float far_z=max(lights[i].direction_range.w,.01);
    float near_z=far_z*.001;
    return vec4(dot(d,u)/scale,dot(d,cross(axis,u))/scale,
                ((far_z+near_z)*z-2.0*near_z*far_z)/(far_z-near_z),z);
}
#ifndef GI_DEPTH
uniform sampler2D gi_spot_shadow;
float gi_spot_visibility(vec3 p,vec3 n,int i) {
    ivec2 size=textureSize(gi_spot_shadow,0);
    float limit=max(lights[i].direction_range.w,.01);
    float texel=1.0/float(size.x);
    vec4 clip=gi_beam(p+n*(.65*texel*limit),i);
    if(clip.w<=0.0 || any(greaterThan(abs(clip.xy),vec2(clip.w)))) return 1.0;
    vec2 uv=(clip.xy/clip.w*.5+.5)*vec2(size)-.5;
    float z=clip.w/limit-.55*texel;
    vec2 f=fract(uv);
    float sum=0.0;
    for(int k=0;k<4;++k) {
        ivec2 tap=ivec2(k%2,k/2);
        ivec2 pixel=clamp(ivec2(floor(uv))+tap,ivec2(0),size-1);
        vec2 w=mix(1.0-f,f,vec2(tap));
        sum+=w.x*w.y*step(z,texelFetch(gi_spot_shadow,pixel,0).r);
    }
    return sum;
}
#endif
