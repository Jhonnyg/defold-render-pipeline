#include "/drp/features/gi/contact.glsl"
vec3 gi_lobes(uint base,vec3 d) {
    uvec3 offsets=uvec3(lessThan(d,vec3(0)))+uvec3(0,2,4);
    vec3 w=d*d;
    return w.x*light_data[base+offsets.x].rgb+
           w.y*light_data[base+offsets.y].rgb+
           w.z*light_data[base+offsets.z].rgb;
}

#ifndef GI_SKIP_BOUNCE
// A point close to a sphere sees a small cap. Interpolating the lit
// side across the terminator lights the underside right at contact.
// Reconstruct the signed incident gradient from opposite lobe pairs.
vec3 gi_reflected(uint base, vec3 d, float angularRadius) {
    vec3 smoothValue=gi_lobes(base,d);
    if(angularRadius<=0.3)return smoothValue;
    vec3 gx=light_data[base].rgb-light_data[base+1u].rgb;
    vec3 gy=light_data[base+2u].rgb-light_data[base+3u].rgb;
    vec3 gz=light_data[base+4u].rgb-light_data[base+5u].rgb;
    vec3 projected=d.x*gx+d.y*gy+d.z*gz;
    vec3 floorLight=min(min(light_data[base].rgb,light_data[base+1u].rgb),
                        min(min(light_data[base+2u].rgb,light_data[base+3u].rgb),
                            min(light_data[base+4u].rgb,light_data[base+5u].rgb)));
    vec3 cap=floorLight+max(vec3(0),projected);
    return mix(smoothValue,cap,smoothstep(.3,.72,angularRadius));
}

// The closest visible part of a nearby sphere is a cap facing the receiver.
// Approximate its projected normal and integrate a softened Lambert terminator.
vec3 gi_spot_bounce(uint base,vec3 d,vec3 n,float s) {
    vec4 beam=light_data[base+GI_ACTOR_SPOT];
    if(beam.w<=0.0)return vec3(0);
    float c=dot(d,beam.xyz);
    // Approximate the mean visible normal from 2/3 for a distant
    // projected disk to 1 at contact. Tilt it toward the receiving plane.
    float mu=.66666667+.5*s-.16666667*s*s;
    float tilt=.25*s*(1.0-.65*s);
    float facing=mu*c+tilt*(c+dot(n,beam.xyz)/max(s,-dot(n,d)));
    float width=pow(max(0.0,1.0-s),.8)*sqrt(max(0.0,1.0-c*c));
    // Subtract radius/light distance for parallax, then average the
    // positive part of the cosine over [light-width, light+width].
    float light=facing-beam.w;
    float edge=max(0.0,width-abs(light));
    float cosine=max(0.0,light)+.25*edge*edge/max(width,1e-5);
    return light_data[base+GI_ACTOR_SPOT+1u].rgb*cosine;
}

#endif

// Follow the nearest registered body on an unbound mesh. Multiple spheres
// can share one owner, e.g. joints in a single animated character.
float gi_owner(vec3 p) {
    uint hint=var_gi_anchor >> 24u;
    float best=1.0, owner=0.0;
    for(uint i=0u;i<uint(gi_motion.x);++i) {
        uint base=gi_actor_base(i);
        vec4 obj=light_data[base];
        vec3 delta=p-obj.xyz;
        // Reduce a retiring proxy's ownership before dropping its slot.
        vec4 settings=light_data[base+1u];
        bool skin=settings.z<0.0;
        float ds=dot(delta,delta)*abs(settings.z);
        if(ds>=1.0)continue;
        // Fitted bones apply only to skins. Keep the proximity fallback
        // for legacy untagged proxies and off-center rigid models.
        if(skin && hint!=GI_SKIN_HINT)continue;
        if(skin || hint==i+1u)ds-=1.0;
        if(ds<best) {
            best=ds;
            owner=settings.w;
        }
    }
    return owner;
}

void gi_dynamic(vec3 p, vec3 n, vec3 viewPosition, inout vec3 indirect, inout vec3 direct, uint anchor) {
    float owner=var_gi.a<.5 ? gi_owner(p) : 0.0;
    // Only proxies need the local light gather. A static surface still
    // receives direct emission through the transfer data with both effects off.
    if(owner==0.0 && (anchor==0u || (gi_motion.y==0.0 && gi_motion.z==0.0)))return;
    uint activeCount=uint(gi_motion.x);
    uint count=activeCount, slots=0u;
#ifndef GI_MODEL
    // Ownership support can extend beyond the contact radius. Only prune
    // the static receiver loop. The fallback covers missing mask storage.
    if(owner==0.0 && cluster_z_params.z>0.5) {
        uvec3 grid=uvec3(cluster_grid.xyz);
        slots=cluster_overflow[grid.x*grid.y*grid.z+drp_cluster_index(viewPosition)];
        count=slots&15u;
        if(count==0u)return;
    }
#endif
    float extent=uintBitsToFloat(graph[graph[31]]);
    float total=0.0, support=0.0;
    vec3 emitted=vec3(0);
    vec3 localDirect=vec3(0), localBounce=vec3(0), reflected=vec3(0), blocked=vec3(0);
    // A full list contains every slot in order, just like the unclustered
    // fallback. Only partial lists need to decode the packed indices.
    for(uint k=0u;k<count;++k) {
        uint i=count==activeCount ? k : ((slots>>(4u+3u*k))&7u);
        uint base=gi_actor_base(i);
        vec4 obj=light_data[base];
        vec3 v=obj.xyz-p;
        float ds=dot(v,v), r2=obj.w*obj.w;
        // Static receivers have no ownership contribution. Reject the
        // zero-weight half-space and range before sampling depth or lobes.
        if(owner==0.0 && (ds>=extent*extent || dot(n,v)<=0.0))continue;
        // Inverse squared reach, fade, ownership distance scale, owner.
        vec4 settings=light_data[base+1u];
        if(owner==settings.w) {
            float influence=settings.y*(1.0-smoothstep(0.0,1.0,ds*settings.x));
            support+=influence;
            localBounce+=influence*gi_lobes(base+2u,n);
            localDirect+=influence*gi_lobes(base+14u,n);
            continue;
        }
        if(ds>=extent*extent || ds<1e-8)continue;
        vec3 d=v*inversesqrt(ds);
        float w=gi_disk_weight(dot(n,d),r2,ds,extent);
        if(w<=0.0)continue;
        if(owner==0.0) {
            w*=gi_contact(anchor-1u,p,n,obj);
            if(w<=0.0)continue;
        }
        // Static receivers already have direct emission in the patch
        // buffer. Only other moving objects need an analytic first hit.
        if(owner!=0.0 && i<uint(gi_motion.w))
            emitted+=w*light_data[base+GI_ACTOR_EMISSION].rgb;
#ifndef GI_SKIP_BOUNCE
        float s=min(1.0,obj.w*inversesqrt(ds));
        // At normal incidence the facing cap contributes more than its rim.
        // Blend angular size and alignment to limit spill on raised proxies.
        float capRadius=sqrt(s*max(s,dot(n,d)));
        reflected+=settings.y*w*(gi_reflected(base+8u,-d,capRadius)+gi_spot_bounce(base,-d,n,s));
        total+=settings.y*w;
#endif
#ifndef GI_SKIP_BLOCK
        // An axial lobe describes the blocked light best near the normal.
        // w + (1-w)*w*bias stays bounded even at full contact.
        float alignment=smoothstep(.2,.75,dot(n,d));
        blocked+=settings.y*w*(vec3(1.0)+(1.0-w)*alignment*gi_lobes(base+GI_ACTOR_OCCLUSION,n));
#endif
    }
    if(support>0.0) {
        indirect=localBounce/support;
        direct=localDirect/support;
    }
    direct+=emitted;
    indirect=indirect*(1.0-gi_motion.z*min(blocked,vec3(1)))+gi_motion.y*reflected/max(1.0,total);
}
