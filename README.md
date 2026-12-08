# Qwen4-35B-A3B · 16GB VRAM Windows 100% Lossless NVFP4 Optimization & Deployment Guide

> **English Summary** | [完整中文原理与部署指南 (`docs/GUIDE_ZH.md`)](docs/GUIDE_ZH.md) | [基准与消融数据 (`docs/BENCHMARKS.md`)](docs/BENCHMARKS.md) | [上游与补丁说明 (`docs/UPSTREAM_AND_PATCHES.md`)](docs/UPSTREAM_AND_PATCHES.md)
>
> Reproducible production tuning, Windows WDDM zero-paging methodology, client anti-truncation templates, and verified `sm_89` (Ada Lovelace) + Zen3 AVX2 source patches for running **Qwen4-35B-A3B (NVFP4-DQ8 + DFlash2, 512K elastic KV, dynamic GPU vision)** at **100% lossless** quality on a **16 GB consumer NVIDIA GPU under Windows 11**.

> [!IMPORTANT]
> **Read Before Picking an Engine Version / 版本选择必读（别一开始就盲走旧基线！）**
> - **RTX 50 Series (Blackwell `sm_120`: 5060 Ti / 5070 / 5070 Ti / 5080 / 5090)**: **Do NOT use this repo's older `Basalt-Ada` (`0.5.7`-base) C++ patch or `qwen.py` patch.** Go straight to upstream [**jesdga95/basalt `v0.7.1+`**](https://github.com/jesdga95/basalt) (native hardware FP4 Tensor Cores, solo DFlash2 overlap, and built-in `serve/models/qwen4.py` — e.g. RTX 5070 Ti Windows reaches `264–440 tok/s`). You only need this repo's **Windows WDDM tuning, startup flags, `--answer-room 24576`, and client config**.
> - **RTX 40 Series (Ada Lovelace `sm_89`: 4060 Ti 16GB / 4070 Ti Super / 4080 / 4090)**: Upstream `jesdga95/basalt v0.7.1` compiles main kernels strictly for `sm_120`/`sm_121` and cannot run natively on `sm_89`. Check [**KurrynDev13/Basalt-Ada**](https://github.com/KurrynDev13/Basalt-Ada) first (actively porting upstream Windows WDDM `--release-vram-commit`, swap ranker, and background loan return; our `qwen.py` fix is submitted as [**Basalt-Ada PR #6**](https://github.com/KurrynDev13/Basalt-Ada/pull/6)) — if latest `Basalt-Ada` already carries `sm_89` NVFP4 + `v0.7.1+` improvements, prefer that newer build; otherwise use our verified patch against base `62009584` (`patches/basalt-ada-sm89-nvfp4-zen3.patch`) or cherry-pick individual commits.

---

## Headline Measured Results (External RTX 4060 Ti 16GB · PCIe 3.0 x4 · Windows 11)

Test platform: Laptop + eGPU **RTX 4060 Ti 16GB** (`sm_89`, 288 GB/s GDDR6, PCIe 3.0 x4 = 3.3 GB/s) + Ryzen 7 5800H (8C/16T Zen3, AVX2 only) + 64 GB DDR4-3200 + Windows 11 Native (`512K` context, 100% lossless, **no** `--route-tail-skip` / `--relaxed-drafting` / `--route-prior`).

| Metric | Community `llama.cpp` (16 GB) | `UD-Q4_K_XL` (Basalt Phase 4) | `NVFP4-DQ8` (`r1280_w6`) | **`NVFP4-DQ8` (`r640_w6` Final)** |
|---|---:|---:|---:|---:|
| Chat (tok/s) | 41–55 | 78.3 / 86.3 | 80.0 / 93.9 | **83.0 / 89.9** |
| Code (tok/s) | 45–60 | 97.8 / 129.7 | 100.6 / 138.0 | **110.5 / 131.3** |
| CodeExec (tok/s) | ~60 | 147.5 | 164.4 | **169.6** |
| Real 53K Agent Long-Gen (tok/s) | — | — | — | **105.2 (`98.0%` GPU hit, `0%` PCIe)** |
| Prefill PP18K / PP70K (tok/s) | 300–1,000 | 2,437 / 2,864 | 2,674 / 3,078 | **2,699 / 3,095** |
| Dynamic GPU Vision (cold / cached) | usually off/CPU | 2.86s / 0.24s | 2.45s / 0.19s | **2.19s / 0.18s** |
| 8-Workload Mean Window Latency | — | 29.11 ms/w | 28.82 ms/w | **26.27 ms/w (`+9.7%` vs `r1280`)** |
| Resident GPU Expert Slots (/10,240) | — | 5,684 (55.5%) | 6,738 (65.8%) | **7,117 (69.5%)** |
| Peak VRAM / WDDM Evicted / After Stop | often spills | 14,893 / — / 0 MiB | 14,889 / 0.0 / 0 MiB | **15,527 / 0.0 / 0 MiB** |
| Quality / 70K Needle / 512K 2× Vision | — | 6/6 · 3/3 · PASS | 6/6 · 3/3 · PASS | **6/6 · 3/3 · PASS** |

---

## What Is Included in This Repository

| Path | Description |
|---|---|
| [`docs/GUIDE_ZH.md`](docs/GUIDE_ZH.md) | 完整中文深度指南：架构原理、Mermaid 数据流、Windows WDDM 零换页边界、`w6` 核拓扑、9 条已证伪避坑清单、6 步部署教程与不同显卡迁移表 |
| [`docs/BENCHMARKS.md`](docs/BENCHMARKS.md) | 完整可溯源基准与消融数据（含 `r640_w6` 逐负载窗耗、WDDM 采样、Stage 5 树形投机 NO-GO 实证、Stage 4A / `w7` / `r512` 淘汰记录） |
| [`docs/UPSTREAM_AND_PATCHES.md`](docs/UPSTREAM_AND_PATCHES.md) | 上游关系说明（`jesdga95/basalt` vs `KurrynDev13/Basalt-Ada`）、50 系与 40 系分工、Windows ASCII 目录编译指南与 `0.7.1` solo-decode 反向移植路线图 |
| [`patches/qwen_native_high_effort.patch`](patches/qwen_native_high_effort.patch) | **针对 `Basalt-Ada` 的 12 行纯 Python 修复**（已提上游 [**PR #6**](https://github.com/KurrynDev13/Basalt-Ada/pull/6)）：解除 Qwen4 原生 `high` 被强转 `xhigh` 及 `medium`/Anthropic 中档预算报 400 的问题（注：上游 `jesdga95/basalt v0.7.1+` 已内置 `serve/models/qwen4.py`，50 系无需此补丁） |
| [`patches/basalt-ada-sm89-nvfp4-zen3.patch`](patches/basalt-ada-sm89-nvfp4-zen3.patch) | 针对 `KurrynDev13/Basalt-Ada` 基线 `62009584` 的 17-commit 累计补丁（`sm_89` NVFP4 `n_ff=512` 解码/预填充、`hc_fused_a3b`、Zen3 AVX2 解包等；清单见 [`patches/COMMIT_MANIFEST.md`](patches/COMMIT_MANIFEST.md)） |
| [`scripts/start-qwen4-nvfp4.ps1`](scripts/start-qwen4-nvfp4.ps1) | 脱敏可直接运行的 Windows PowerShell 5.1 生产启动脚本（UUID 锁卡、同目录 cuBLAS 自检、`r640_w6` 参数、`--answer-room 24576`、端口就绪探针） |
| [`scripts/check-wddm-paging.ps1`](scripts/check-wddm-paging.ps1) | Windows WDDM 换页实时检测脚本（校验 `Dedicated Usage == Local Usage`、`<= 15650 MiB`、受载 PCIe 链路） |
| [`scripts/probe-efforts.py`](scripts/probe-efforts.py) | 本地无代理（`trust_env=False`）四档思考 `high/xhigh/low/medium` + `max_tokens=65536` 实测验收脚本 |
| [`configs/client-model-template.yml`](configs/client-model-template.yml) | OpenAI 兼容客户端配置模板（`maxTokens: 65536`、原生四档 `off/low/high/xhigh` 默认 `high`） |
| [`configs/agent-long-file-rules.md`](configs/agent-long-file-rules.md) | 防长文件单次 `write` 截断与思考区手算坐标的 Agent 系统提示词规则 |

---

## Quick Start (Choose Your GPU Family)

1. **RTX 50 Series (Blackwell `sm_120`: 5060 Ti / 5070 / 5070 Ti / 5080 / 5090)**
   - Use upstream [**jesdga95/basalt**](https://github.com/jesdga95/basalt) directly (native FP4 Tensor Cores; no Ada C++ patch needed).
   - Optionally apply [`patches/qwen_native_high_effort.patch`](patches/qwen_native_high_effort.patch) if your Qwen4 template uses native `high`/`xhigh`.
   - Follow [`docs/GUIDE_ZH.md`](docs/GUIDE_ZH.md) + [`scripts/start-qwen4-nvfp4.ps1`](scripts/start-qwen4-nvfp4.ps1) and validate zero WDDM paging with [`scripts/check-wddm-paging.ps1`](scripts/check-wddm-paging.ps1).
2. **RTX 40 Series (Ada Lovelace `sm_89`: 4060 Ti 16GB / 4070 Ti Super / 4080 / 4090)**
   - Start from [**KurrynDev13/Basalt-Ada**](https://github.com/KurrynDev13/Basalt-Ada) at base commit `620095845f868e4cb618fd3e092905a35fe31ecb`.
   - Apply both patches in [`patches/`](patches/COMMIT_MANIFEST.md) and compile with VS 2022 + Ninja + CUDA 13.2 in a pure-ASCII directory (see [`docs/UPSTREAM_AND_PATCHES.md`](docs/UPSTREAM_AND_PATCHES.md)).
   - Run [`scripts/start-qwen4-nvfp4.ps1`](scripts/start-qwen4-nvfp4.ps1), verify WDDM zero paging with [`scripts/check-wddm-paging.ps1`](scripts/check-wddm-paging.ps1), and run [`scripts/probe-efforts.py`](scripts/probe-efforts.py).

> **Important Note on Single-GPU vs Dual-GPU Windows Hosts**  
> `--vram-reserve-mib 640` is validated on a dedicated compute GPU (desktop display driven by a second GPU). If your 16 GB GPU also drives your monitor (DWM + browser uses ~0.8–1.5 GiB), start at `--vram-reserve-mib 1280` and step down by `128 MiB` while verifying `Dedicated Usage == Local Usage` via `scripts/check-wddm-paging.ps1`.

---

## Upstream Attribution & Disclaimer

- Upstream Blackwell engine: https://github.com/jesdga95/basalt (MIT)
- Upstream Ada port: https://github.com/KurrynDev13/Basalt-Ada (MIT)
- Model & drafter references: `jesdga/Qwen4-35B-A3B-Basalt`, `RadixArk/Qwen4-35B-A3B-Dflash2`, community Heretic / NVFP4 packs on Hugging Face.
- This repository contains **only** documentation, sanitized scripts, config templates, and source patches — **no model weights, no proprietary binaries, no CUDA DLLs, and no private keys**. Provided as-is for community sharing and discussion; PRs and cross-GPU benchmarks are welcome!
