# Benchmarks, Ablations & Negative Results

All measurements below were collected on the same machine under controlled thermal/power conditions with zero concurrent compilation (`nvcc`/`ninja` idle), GPU locked via `CUDA_DEVICE_ORDER=PCI_BUS_ID` + `CUDA_VISIBLE_DEVICES=<UUID>`, and verified to return GPU VRAM to `0 MiB` after shutdown.

## 1. Test Hardware & Environment

- **Compute GPU (GPU 1)**: NVIDIA GeForce RTX 4060 Ti 16 GB (`sm_89`, 34 SM, 288 GB/s GDDR6, 16,380 MiB total / 16,107 MiB CUDA free) over eGPU PCIe Gen3 x4 (`3.3 GB/s` H2D)
- **Display GPU (GPU 0)**: RTX 3050 Ti Laptop 4 GB (handles OS desktop & browser, isolated from compute)
- **CPU / RAM**: AMD Ryzen 7 5800H (8C/16T Zen3, AVX2 + F16C, no AVX-512), 64 GB DDR4-3200
- **OS / Toolchain**: Windows 11 Native, CUDA 13.2 (Driver 13.4), MSVC VS 2022 BuildTools, Ninja
- **Context / KV / Drafter**: `524,288` (`512K`) elastic `--kv k8v4`, `--drafter dflash2 --spec 8`, `--ple-io auto`, `--vision dynamic`, 100% lossless (`--route-tail-skip 0`, no `--relaxed-drafting`, no `--route-prior`)

---

## 2. End-to-End Progression (`UD-Q4_K_XL` -> `NVFP4-DQ8 r1280_w6` -> `NVFP4-DQ8 r640_w6`)

| Metric | `UD-Q4_K_XL` (Phase 4) | `NVFP4-DQ8` (`r1280_w6`) | `NVFP4-DQ8` (`r640_w6` Final) | Gain vs Q4 | Gain vs `r1280` |
|---|---:|---:|---:|---:|---:|
| GPU Resident Expert Slots (/10,240) | 5,684 (55.5%) | 6,738 (65.8%) | **7,117 (69.5%)** | +1,433 slots | +379 slots |
| Chat1 / Chat2 (tok/s) | 78.3 / 86.3 | 80.0 / 93.9 | **83.0 / 89.9** | +6.0% / +4.2% | +3.8% / -4.3% |
| Code1 / Code2 (tok/s) | 97.8 / 129.7 | 100.6 / 138.0 | **110.5 / 131.3** | +13.0% / +1.2% | +9.8% / -4.9% |
| CodeExec (tok/s) | 147.5 | 164.4 | **169.6** | **+15.0%** | +3.2% |
| Multi-turn Incremental Wall (ms) | 1364 / 1320 / 1589 | 906 / 1002 / 1172 | **893 / 996 / 1112** | **-34.5% / -24.5% / -30.0%** | -1.4% / -0.6% / -5.1% |
| Multi-turn Incremental Prefill (ms) | 1001.9 / 1140.8 / 1408.0 | 662.0 / 807.4 / 1025.0 | **619.5 / 790.0 / 937.9** | -38.2% / -30.7% / -33.4% | -6.4% / -2.2% / -8.5% |
| PP18K (tok/s) | 2,437.1 | 2,674.4 | **2,698.8** | **+10.7%** | +0.9% |
| PP70K (tok/s) | 2,864.2 | 3,078.3 | **3,094.5** | **+8.0%** | +0.5% |
| Her2 (tok/s) | 92.5 | 90.8 | **98.3** | +6.3% | +8.3% |
| Vision Cold / Cached (s) | 2.861 / 0.238 | 2.447 / 0.188 | **2.193 / 0.184** | -23.4% / -22.7% | -10.4% / -2.1% |
| **8-Workload Mean (ms/window)** | 29.11 | 28.82 | **26.27** | **+10.8% throughput** | **+9.7% throughput** |
| Peak Whole-Card VRAM (MiB) | 14,893 | 14,889 | **15,527** (581 free) | — | — |
| WDDM `max_evicted_mib` | N/A | 0.0 (47 samples) | **0.0 (42 samples)** | — | — |
| Quality / 70K Needle / 512K 2× Vision | 6/6 · 3/3 · PASS | 6/6 · 3/3 · PASS | **6/6 · 3/3 · PASS** | 100% lossless | 100% lossless |

### Per-Workload Window Breakdown (`NVFP4-DQ8 r640_w6` vs `r1280_w6`)

| Workload | `r1280_w6` ms/win | `r640_w6` ms/win | `r640_w6` tok/win | `r640_w6` tok/s |
|---|---:|---:|---:|---:|
| Chat1 | 23.70 | **22.69** | 1.88 | 83.0 |
| Chat2 | 22.52 | **21.92** | 1.97 | 89.9 |
| Code1 | 33.05 | **28.26** | 3.12 | 110.5 |
| Code2 | 26.13 | **25.65** | 3.37 | 131.3 |
| CodeExec | 29.19 | **26.78** | 4.54 | 169.6 |
| PP70K | 39.17 | **30.93** | 3.47 | 112.0 |
| Her1 | 29.26 | **28.47** | 1.47 | 51.6 |
| Her2 | 27.54 | **25.49** | 2.51 | 98.3 |

---

## 3. Hardware Tuning Matrix & Negative Results (Avoid Re-Testing!)

### 3.1 VRAM Reserve & Worker Count Sweep (Windows 11 + 8C/16T Zen3)

| Config | 8-Workload Mean (ms/win) | Relative to `r640_w6` | Verdict |
|---|---:|---:|---|
| **`r640_w6`** (`reserve=640, workers=6, Core 0 free`) | **26.27** | **Baseline (Best)** | **LOCKED PRODUCTION** (`0.0 MiB` WDDM evicted, 512K 2× vision PASS) |
| `r768_w6` | ~27.32 | -4.0% slower | Safe fallback if tighter headroom is needed |
| `r1280_w6` | 28.82 | -9.7% slower | Conservative baseline for single-GPU display hosts |
| `r640_w7` (`workers=7`, intrudes on Core 0) | ~27.77 | **-5.4% slower** | **REJECTED** — OS timer interrupts stall Core 0 (~+1.5 ms/w jitter) |
| `r640_w8` (`workers=8`, disables affinity) | worse | slower + high jitter | **REJECTED** |
| `r512` (`--vram-reserve-mib <= 512`) | — | — | **HARD REJECTED** — triggers Windows WDDM implicit paging & deadlock |

### 3.2 Stage 4A (`hc_fused_a3b` 2 CTA/SM + `CN_DIRECT_SC`) — **REJECTED**

- Measured regression: **`-8.45%`** on `sm_89` due to register/cache pressure; cleanly reverted.

### 3.3 Stage 5 (100% Lossless Top-2 Single-Fork Tree Speculative Verification) — **NO-GO**

- **Correctness gates PASSED**:
  - `ple_win_parity`, `qsa_topk_parity --selftest`, `qsa_dec_attn_parity`: bitwise PASS (`dec_gdn_parity` & `dense_ops_parity` require `sm_90+` thread-block clusters, skipped on `sm_89`).
  - Pinned-slot `temp=0` (`--spec 0` vs `--spec 8 --exp dflash2_tree=1`, `--adapt-swaps 0`, 7,117 slots): **22/22 exact match** (131 tree windows, 25 Branch B wins, 36 extra tokens).
  - Sampling `temp=0.7, seed=42, repetition_penalty=1.1`: **6/6 exact match** (69 tree windows, 24 Branch B wins, 44 extra tokens).
- **Performance A/B FAILED GO bar**:
  - Warm 6-prompt interleaved (`A1 -> B1 -> A2 -> B2`): aggregate `+0.63%` (`112.83` -> `113.55 tok/s`), window latency **regressed** (`29.35` -> `29.82 ms/w`), and **3/6 core workloads regressed** (`chat_en -4.86%`, `code_py -4.68%`, `code_cpp -6.54%`).
  - Full 8-workload suite: **6/8 workloads had worse `ms/window`** (`Chat1 -4.46%`, `Chat2 -5.25%`, `Code2 -3.76%`, `CodeExec -2.84%`, `Her1 -0.19%`, `Her2 -2.51%`), and `tree=1` overall mean (`26.95 ms/w`) remained slower than clean Stage 2 (`26.27 ms/w`).
  - **Action**: Cleanly rolled back to Stage 2 (`82bc50d7`).

---

## 4. Reference Community Numbers (from Basalt `v0.7.1` Repo Benchmarks)

For hardware upgrade sizing (same model family `Qwen4-35B-A3B` NVFP4 + DFlash2 on upstream Basalt `v0.7.x`):

| GPU | OS | Prefill 16K / 64K (tok/s) | Decode Conv (tok/s) | Decode Struct/Code (tok/s) |
|---|---|---:|---:|---:|
| RTX 5060 Ti 16 GB (GDDR7 448 GB/s) | Linux | 6,639–8,135 / 8,131–9,010 | 158–165 | 281–286 |
| RTX 5070 12 GB | Windows | 4,940 / 6,035 | 152.3 | 307.5 |
| RTX 5070 Ti 16 GB (GDDR7 896 GB/s) | Windows | 8,478 / 10,104 | **264.7** | **440.3** |
| RTX 5070 Ti 16 GB (GDDR7 896 GB/s) | Linux | 14,823 / 16,713 | **372.6** | **563.1** |
| RTX 5090 32 GB (GDDR7 1.79 TB/s) | Linux/Win | 15,000+ | 400+ | 550–580+ |
