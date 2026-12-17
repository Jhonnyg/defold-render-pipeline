// Include after graph.glsl, lighting.glsl and the TransferLight declaration.
layout(std430,set=2,binding=10) readonly buffer VolumeLinks { uint links[]; };
layout(std430,set=2,binding=11) readonly buffer VolumeField { vec4 field[]; };
vec3 volume_point(uint i) {
    return uintBitsToFloat(uvec3(links[i],links[i+1u],links[i+2u]));
}

// The same visibility and normalization rules apply to static pixels and moving vertices.
// With directional patches the RGB field includes skylight, and the fixture slot holds diffuse fill.
float volume_receive(vec3 p,vec3 n,vec4 options,vec3 skyColor,out vec3 indirect,out vec3 fixedLight,out vec3 fixtures) {
    indirect=vec3(0); fixedLight=vec3(0); fixtures=vec3(0);
    uvec3 size=uvec3(links[0],links[1],links[2]);
    float spacing=uintBitsToFloat(links[7]);
    vec3 loc=(p-volume_point(4u))/spacing;
    vec3 edge=min(loc,vec3(size-1u)-loc);
    float border=min(min(edge.x,edge.y),edge.z);
    if(!(border>0.0) || options.x<1.5)return 0.0;
    float coverage=smoothstep(0.0,.5,border);
    uvec3 cell=min(uvec3(loc),size-2u);
    vec3 f=loc-vec3(cell);
    vec4 basis=vec4(1,n);
    float sum=0.0,nearest=1e20;
    uint closest=graph[1];
    vec3 bounce=vec3(0), mean=vec3(0);
    float sky=0.0;
    for(uint j=0u;j<8u;j++) {
        uvec3 corner=uvec3(j&1u,(j>>1u)&1u,j>>2u);
        uvec3 c=cell+corner;
        uint site=c.x+size.x*(c.y+size.y*c.z), k=8u+site*129u;
        vec3 delta=f-vec3(corner);
        vec3 ray=delta/max(.0001,max(max(abs(delta.x),abs(delta.y)),abs(delta.z)));
        uvec3 bin=uvec3(floor(ray+1.5));
        float distance=uintBitsToFloat(links[k+6u+bin.x+3u*bin.y+9u*bin.z]);
        float gap=length(delta)*spacing-distance;
        float visibility=float(links[k+1u])*(1.0-smoothstep(.01*spacing,.14*spacing,gap));
        if(visibility<=0.0)continue;
        if(options.x<2.5) {
            vec3 d=volume_point(k+3u)-p;
            float score=dot(d,d);
            if(score<nearest && visibility>.1) {nearest=score;closest=links[k];}
            continue;
        }
        vec3 w=1.0-abs(delta);
        float weight=w.x*w.y*w.z*visibility;
        uint o=site*5u;
        bounce+=weight*vec3(dot(field[o],basis),dot(field[o+1u],basis),dot(field[o+2u],basis));
        sky+=weight*dot(field[o+3u],basis);
        mean+=weight*vec3(field[o].x,field[o+1u].x,field[o+2u].x);
        fixtures+=weight*field[o+4u].rgb;
        sum+=weight;
    }
    if(options.x<2.5 && closest<graph[1]) {
        indirect=light_data[transfer_receiver_base()+closest].rgb;
        fixedLight=light_data[gi_direct_base()+closest].rgb;
        fixtures=vec3(0);
        return coverage;
    }
    // Never use an occluded site as the fallback for a blocked stencil.
    if(!(sum>.001))return 0.0;
    fixtures/=sum;
    if(options.y>.5) {
        // Damp L1 ringing in very directional light while leaving the mean
        // unchanged. Keep a little diffuse energy on the far side of the lobe.
        indirect=max(.21*mean,mean+.84*(bounce-mean))/sum+fixtures;
    } else {
        indirect=max(bounce/sum,vec3(0));
        fixedLight=skyColor*max(0.0,sky/sum);
    }
    return coverage*smoothstep(.001,.12,sum);
}
