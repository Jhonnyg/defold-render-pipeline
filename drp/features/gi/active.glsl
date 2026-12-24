// gi_reuse is zero on a full solve, one for reuse, or two if the temporal
// resolve needs fresh unblended input from the single-scale filter.
layout(std430,set=2,binding=9) buffer GiActive { uint gi_count; uint gi_reuse; uint gi_ids[]; };
// Area divided by squared distance where the actor gather starts using extra taps.
const float GI_REFINE_START = .02;
