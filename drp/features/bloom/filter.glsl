// Scene-linear threshold with a quadratic transition. At zero knee use
// the hard threshold. Scale all channels equally to preserve highlight hue.
float bloomContribution(float peak, float threshold, float softKnee)
{
    float knee = threshold * softKnee;
    float soft = clamp(peak - threshold + knee, 0.0, 2.0 * knee);
    soft = soft * soft / max(4.0 * knee, 0.00001);
    return max(soft, peak - threshold) / max(peak, 0.00001);
}
