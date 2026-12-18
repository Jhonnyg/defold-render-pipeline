// Gallery's three fixed fixtures are removed from the live LightBuffer by the bake.
float fixture(vec3 delta,vec3 n,float radius) {
    float ds=max(dot(delta,delta),.001);
    float a=ds/(radius*radius);
    return max(0.0,1.0-a*a)*max(0.0,dot(n,delta)*inversesqrt(ds))/(3.14159265*ds);
}

vec3 volume_fixtures(vec3 p,vec3 n,vec3 lamps,vec4 gains) {
    vec3 fixedLight=vec3(0);
    fixedLight+=lamps.x*gains.z*vec3(.32,.68,1)*18.9*fixture(vec3(-.62,4.32,-3.15)-p,n,7.8);
    fixedLight+=lamps.y*gains.w*vec3(1,.865,.715)*10.6*fixture(vec3(2.8,3.54,2.38)-p,n,5.65);
    fixedLight+=lamps.z*gains.w*vec3(1,.855,.7)*8.6*fixture(vec3(-1.88,3.58,2.64)-p,n,5.8);
    return fixedLight;
}
