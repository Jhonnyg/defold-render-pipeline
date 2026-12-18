layout(std430,set=2,binding=10) readonly buffer VolumeLinks { uint links[]; };

// Eight RGB reflectances, eight sky records, then mean reflectance.
uint volume_patch(uint id) {
    return 8u+129u*links[0]*links[1]*links[2]+17u*id;
}

vec3 volume_daylight(vec3 dir) {
    float mu = clamp(dot(dir,volume_sun.xyz),0.,1.);
    float cube = mu*mu*mu;
    float lobe = mix(1.,.67+.84*cube*cube,clamp(volume_sky.w,0.,1.));
    return volume_sky.rgb*(lobe*gi_gains.x);
}
