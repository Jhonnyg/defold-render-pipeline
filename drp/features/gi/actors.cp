#version 430
#extension GL_EXT_samplerless_texture_functions : enable
#include "/drp/shaders/clustered_config.glsl"
#define MAX_LIGHT_COUNT DRP_CLUSTER_LIGHT_CAPACITY
#include "/builtins/materials/lighting.glsl"
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/lighting.glsl"
#include "/drp/features/gi/sun.glsl"
#include "/drp/features/gi/spot.glsl"
#include "/drp/features/gi/contact.glsl"
#include "/drp/features/gi/active.glsl"
layout(std430,set=2,binding=7) readonly buffer TransferQuadrature { float samples_data[]; };
layout(std430,set=2,binding=8) buffer TransferLight { vec4 light_data[]; };
layout(std140,set=0,binding=0) uniform ActorSettings {
    vec4 gi_poses[16];
    vec4 gi_gains;
    vec4 gi_support[8];
    vec4 gi_emission[8];
};
layout(local_size_x=128) in;
shared vec4 partial[128];
shared vec4 direct[128];
shared vec4 distant[128];
shared vec4 directional[128];

// Each of the 128 lanes samples one point on this lobe's spherical
// cap. The projected radius covers about 45 degrees from the axis.
// Keep the disk fixed in world space so identical poses give identical
// visibility. Weight only sun-facing points, then normalize so a fully
// visible cap preserves the original axis cosine.
vec2 gi_actor_sun(vec4 obj, vec3 axis, int sun, uint lane) {
    if(sun<0) return vec2(0);
    vec3 l=-light_normalize(lights[sun].direction_range.xyz);
    if(lights[sun].params.y<=0.0 || dot(axis,l)<=0.0) return vec2(0);
    float angle=2.39996323*float(lane); // Golden angle
    float r=.7*sqrt((float(lane)+.5)/float(gl_WorkGroupSize.x));
    vec3 n=axis*sqrt(1.0-r*r)+r*(axis.yzx*cos(angle)+axis.zxy*sin(angle));
    float weight=max(dot(n,l),0.0);
    return vec2(weight*gi_visibility(obj.xyz+obj.w*n,n,sun),weight);
}

// Project the spotlight onto the sphere's facing disk. Sample the center
// and four equally spaced points on the disk to include cone and shadow edges.
void gi_actor_spot(uint base, vec4 obj, vec3 color, int spot) {
    vec4 beam=vec4(0);
    vec3 power=vec3(0);
    if(spot>=0) {
        vec3 delta=lights[spot].position.xyz-obj.xyz;
        float dist=length(delta);
        if(dist>obj.w) {
            vec3 axis=delta/dist;
            vec3 t=normalize(cross(axis,abs(axis.y)<.9 ? vec3(0,1,0) : vec3(1,0,0)));
            vec3 b=cross(axis,t);
            beam=vec4(axis,obj.w/dist);
            for(int j=0;j<5;++j) {
                vec3 tangent=j<2?t:b;
                vec3 n=j==4 ? axis : .6*axis+((j%2)==0 ? .8 : -.8)*tangent;
                vec3 p=obj.xyz+obj.w*n;
                vec3 l,rgb;
                sample_light(spot,p,mat4(1),l,rgb);
                power+=rgb*gi_spot_visibility(p,n,spot);
            }
            power*=color/(5.0*3.14159265);
        }
    }
    light_data[base+GI_ACTOR_SPOT]=beam;
    light_data[base+GI_ACTOR_SPOT+1u]=vec4(power,0);
}

// The unused half in each of the three RGB fields stores one channel of
// the incident radiance from beyond the local gather. Each group scales independently.
vec3 gi_distant(uint at) {
    return vec3(unpackHalf2x16(graph[at]).y,
                unpackHalf2x16(graph[at+2u]).y,
                unpackHalf2x16(graph[at+4u]).y);
}
vec3 tap(uint a) { return vec3(samples_data[a],samples_data[a+1u],samples_data[a+2u]); }

// Six incident lobes per proxy. Integrate the visible flux from nearby
// patches, including live illumination before filter.cp reuses those slots.
void main() {
    if (gi_reuse != 0u) return;
    uint lane=gl_LocalInvocationID.x, actor=gl_WorkGroupID.x, face=gl_WorkGroupID.y;
    uint base=gi_actor_base(actor);
    vec4 obj=gi_poses[actor*2u];
    vec3 color=gi_poses[actor*2u+1u].rgb;
    vec3 axis=gi_axis(face);
    float extent=uintBitsToFloat(graph[graph[31]]);
    vec3 sum=vec3(0);
    vec4 local=vec4(0);
    vec4 farSum=vec4(0);
    vec3 moment=vec3(0);
    for(uint k=lane;k<gi_count;k+=128u) {
        uint id=gi_ids[k], a=id*104u;
        float area=samples_data[a+12u];
        vec3 first=tap(a)-obj.xyz;
        float ds0=dot(first,first);
        // Reuse the patch average for radiance. Integrate its footprint with
        // all stored points when one sample would cover a large solid angle.
        float blend=smoothstep(GI_REFINE_START,.06,area/max(ds0,1e-8));
        uint count=blend>0.0 ? 8u : 1u;
        if (count==1u && ds0>=extent*extent) continue;
        float da=area/float(count);
        float flux=0.0, support=0.0, axial=0.0;
        for(uint j=0u;j<count;j++){
            uint at=a+13u*j;
            vec3 p=tap(at), v=p-obj.xyz;
            float ds=dot(v,v);
            if(ds>=extent*extent || ds<1e-8)continue;
            vec3 normal=tap(at+3u);
            vec3 d=v*inversesqrt(ds);
            float cosOut=max(0.0,-dot(normal,d));
            if(cosOut<=0.0)continue;
            float w=cosOut*gi_contact(id,p,normal,obj)*(1.0-smoothstep(.64,1.0,ds/(extent*extent)));
            // Blend continuously as a moving proxy crosses the refinement threshold.
            float solid=w*blend*da/(3.14159265*ds+da);
            if(j==0u)solid+=w*(1.0-blend)*area/(3.14159265*ds+area);
            float mu=max(0.0,dot(axis,d));
            float incident=solid*mu;
            axial+=incident*mu*mu*mu;
            flux+=incident;
            // A nearby plane limits how much of the sky and baked lights
            // this side can see. Fade over one to two diameters from
            // the center so lifting the proxy doesn't expose the entire underside.
            float planeDistance=cosOut*sqrt(ds);
            float contact=1.0-smoothstep(2.0*obj.w,4.0*obj.w,planeDistance);
            farSum.w+=incident*contact;
            // Prefer measurements from surfaces facing the same way as this lobe.
            float facing=max(dot(normal,axis),0.0);
            support+=solid*(.01+facing*facing);
        }
        if(support<=0.0)continue;
        vec3 radiance=light_data[id].rgb/max(area,1e-9)+gi_mix(id,2u,gi_gains.xyz);
        sum+=flux*radiance;
        moment+=axial*radiance;
        if (graph[15]!=0u) {
            uint at=gi_tile(id)+26u;
            farSum.rgb+=support*(gi_gains.x*gi_distant(at)+gi_gains.y*gi_distant(at+6u)+gi_gains.z*gi_distant(at+12u));
        }
        // The direct buffer's W is scratch for link reconstruction. The
        // denominator must sum the same weights that multiply the RGB.
        local+=vec4(light_data[gi_direct_base()+id].rgb,1.0)*support;
    }
    // Reduce visible and total sun weights with the existing gather.
    int sun=gi_sun();
    vec2 sunlight=gi_actor_sun(obj,axis,sun,lane);
    partial[lane]=vec4(sum,sunlight.x);
    directional[lane]=vec4(moment,sunlight.y);
    direct[lane]=local;
    distant[lane]=farSum;
    barrier();
    for(uint stepSize=64u;stepSize>0u;stepSize/=2u) {
        if(lane<stepSize) {
            partial[lane]+=partial[lane+stepSize];
            directional[lane]+=directional[lane+stepSize];
            distant[lane]+=distant[lane+stepSize];
            direct[lane]+=direct[lane+stepSize];
        }
        barrier();
    }
    if(lane==0u) {
        if(face==0u) {
            light_data[base]=obj;
            light_data[base+1u]=gi_support[actor];
            light_data[base+GI_ACTOR_EMISSION]=gi_emission[actor];
        }
        vec3 fixedLight=direct[0].rgb/max(.0001,direct[0].a);
        // Emit first-bounce light only. The gathered bounce already lit this proxy.
        vec3 outgoing=fixedLight*(1.0-smoothstep(0.0,1.0,distant[0].w));
        vec3 p=obj.xyz+axis*obj.w;
        int spot=gi_spot();
        if(face==0u)gi_actor_spot(base,obj,color,spot);
        for(int i=0;i<light_count();++i) {
            if(i==spot)continue;
            vec3 l,rgb;
            sample_light(i,p,mat4(1),l,rgb);
            if(i==sun)rgb*=partial[0].w/max(directional[0].w,1e-6);
            outgoing+=max(dot(axis,l),0.0)*rgb/3.14159265;
        }
        // Under uniform illumination the cosine-weighted mean of mu^3 is 2/5.
        // For radiance proportional to 1 + a*(mu^3 - 2/5), the variance of
        // mu^3 under cosine weighting is 9/100. The excess at mu=1 is
        // (1-2/5)/(9/100) times the measured bias. Only strengthen blocking
        // where the local gather provides evidence of concentrated light.
        vec3 bias=directional[0].xyz-.4*partial[0].xyz;
        vec3 concentration=clamp((20.0/3.0)*bias/max(partial[0].xyz,vec3(1e-5)),vec3(0),vec3(1));
        light_data[base+GI_ACTOR_OCCLUSION+face]=vec4(concentration,0);
        light_data[base+2u+face]=vec4(partial[0].xyz+distant[0].rgb/max(.0001,direct[0].a),1);
        light_data[base+8u+face]=vec4(outgoing*color,1);
        light_data[base+14u+face]=vec4(fixedLight,1);
    }
}
