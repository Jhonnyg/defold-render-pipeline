// Compare the four depths before interpolation to avoid inventing a blocker
// midway between a nearby edge and open space.
float gi_tap(uint base, uvec2 uv, float limit, float radius, float extent) {
    uint i=uv.y*10u+uv.x;
    float depth=float((graph[base+i/4u]>>((i%4u)*8u))&255u)*(extent/255.0);
    return smoothstep(limit-radius,limit,depth);
}
// Projected solid angle divided by pi for a sphere above the receiving
// plane. Clamp at contact and fade out before the baked depth range ends.
float gi_disk_weight(float cosine, float radius2, float distance2, float extent) {
    return min(1.0,radius2/distance2)*max(0.0,cosine)
        *(1.0-smoothstep(.64,1.0,distance2/(extent*extent)));
}

float gi_contact(uint site, vec3 p, vec3 n, vec4 obj) {
    vec3 d=obj.xyz-p;
    float ds=dot(d,d), z=dot(d,n);
    float extent=uintBitsToFloat(graph[graph[31]]);
    if(z<=0.0 || ds<=obj.w*obj.w)return 1.0;
    vec3 t=normalize(cross(n,abs(n.y)<.9?vec3(0,1,0):vec3(1,0,0)));
    vec2 uv=vec2(dot(t,d),dot(cross(n,t),d));
    uv=(uv.xx+vec2(1,-1)*uv.yy)/(abs(uv.x)+abs(uv.y)+z);
    vec2 pos=clamp(uv*5.0+4.5,vec2(0),vec2(8.99999));
    uvec2 ij=uvec2(pos);
    vec2 f=fract(pos);
    uint base=gi_tile(site);
    float limit=sqrt(ds)-min(.004,.001*extent);
    float radius=max(obj.w,.01*extent);
    return mix(mix(gi_tap(base,ij,limit,radius,extent),gi_tap(base,ij+uvec2(1,0),limit,radius,extent),f.x),
               mix(gi_tap(base,ij+uvec2(0,1),limit,radius,extent),gi_tap(base,ij+uvec2(1,1),limit,radius,extent),f.x),f.y);
}
