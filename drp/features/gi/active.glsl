// gi_reuse is zero on a full solve and one when lighting can be reused.
// Only passes that append or reset the list need write access. WGSL
// can prove the early return before a barrier is uniform for readers.
layout(std430,set=2,binding=9)
#ifndef GI_ACTIVE_WRITE
readonly
#endif
buffer GiActive { uint gi_count; uint gi_reuse; uint gi_ids[]; };
// Area divided by squared distance where the actor gather starts using extra taps.
const float GI_REFINE_START = .02;
