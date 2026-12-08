# Patch Commit Manifest

- **Upstream Base Repository**: https://github.com/KurrynDev13/Basalt-Ada
- **Exact Base Commit (origin/main)**: 620095845f868e4cb618fd3e092905a35fe31ecb
- **Diff Summary**: 111 files changed, 4237 insertions(+), 846 deletions(-)

## Included Commits (17 commits, oldest -> newest)

| Commit | Date | Summary |
|---|---|---|
| b2eada77 | 2026-12-07 | qwen4exp: Phase 1-2C optimizations + convert --sections-from dflash2 |
| 489586f1 | 2026-12-07 | qwen4exp: IQ3_XXS dec_moe pairs + BF16 QSA K/V + loopback monitor UI |
| 20e3cf6d | 2026-12-07 | serve: recompute stop_ids after async tokenizer build (fix false finish_reason=length) |
| 843f7a4a | 2026-12-07 | web: add non-invasive Chinese i18n with EN toggle for monitor pages |
| 83943313 | 2026-12-07 | qwen4exp: AVX2 multi-token k-quants, low-latency Win32 pipe wait, GBNF LRU cache, slow-PCIe prefill CPU assist |
| 74145718 | 2026-12-07 | qwen4exp: unlock dec_gdn_rec_split/norm (N=2048) and standalone dec_moe_glue + landed_w (NE=256 / sm_89) |
| ff9171ab | 2026-12-07 | qwen4exp: add hc_fused_a3b (N=2048, LR=256) Tensor Core HC reads + inline q8_1 on sm_89 |
| 1809b50c | 2026-12-07 | qwen4exp: prefill in-place point_group MMQ + early QSA/PLE uploads + per-n_draft DFlash2 head graphs |
| 6ce0d2fa | 2026-12-07 | qwen4exp: backport --kv nvfp4 (E2M1 + E4M3/16) KV cache mode (52891c5b) |
| d2183de9 | 2026-12-07 | build: enable /arch:AVX2 on hot MSVC host decode/prefill/PLE/grammar TUs |
| e6d0c211 | 2026-12-07 | qwen4exp: enable q6k_vhead (2-bit TC screen + exact Q6_K rescore) and q6k_head_mmvq for N=2048 |
| dd450652 | 2026-12-07 | Phase 4B: fuse NE=256 top-8 router, sh_read, and glue_pub into hc_fused_a3b |
| 62fce962 | 2026-12-07 | Phase 4C-1: specialize Q4_K/Q5_K/Q6_K n_ff=512 sub8 down and SMEM-staged n_embd=2048 glue_gu1 |
| 4a12bb5c | 2026-12-07 | Phase 4C-2: pack Q6_K staged_stream SMEM (28->15.75 KB) and stage candidate_pairs mapped-host selector rows |
| 95804105 | 2026-12-07 | Phase 4C-3: bit-exact AVX2 Q4_K/Q5_K/Q6_K single-shift unpack, nb=2/8 specialization, and nt=1 tiled dispatch |
| 3b484dd8 | 2026-12-08 | stage1(nvfp4): support Qwen4-35B-A3B NVFP4 packing and fix sm_89 n_ff=512 decode/prefill correctness |
| 82bc50d7 | 2026-12-08 | qwen4exp(nvfp4): sm_89 n_ff=512 decode/prefill & Zen3 AVX2 (Stage 2) |

## Applying the Patches

`ash
git clone https://github.com/KurrynDev13/Basalt-Ada.git basalt-ada-src
cd basalt-ada-src
git checkout 620095845f868e4cb618fd3e092905a35fe31ecb

# 1. Apply the Ada sm_89 + NVFP4 + Zen3 AVX2 cumulative patch
git apply /path/to/patches/basalt-ada-sm89-nvfp4-zen3.patch

# 2. Apply the native Qwen4 high/xhigh reasoning effort fix (all GPUs)
git apply /path/to/patches/qwen_native_high_effort.patch
`
