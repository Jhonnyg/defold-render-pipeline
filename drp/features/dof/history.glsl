// Compare premultiplied samples before clipping. A reflection can move
// across a stationary surface and a new occluder can have the same depth.
float dofHistoryTrust(vec3 current, float coverage, vec3 history, float oldCoverage, float motion)
{
    // Scale the noise floor with coverage so a thin, dim edge gets the
    // same protection as a fully covered sample of the same radiance.
    float floorValue = 0.01 * max(coverage, oldCoverage);
    vec3 change = abs(current - history) / (floorValue + max(current, history));
    float reactive = max(change.x, max(change.y, change.z));
    return (1.0 - smoothstep(0.06, 0.32, reactive))
         * (1.0 - smoothstep(0.02, 0.13, abs(oldCoverage - coverage)))
         * (1.0 - smoothstep(2.0, 24.0, motion));
}
