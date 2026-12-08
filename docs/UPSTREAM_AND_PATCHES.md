# Upstream Repositories, Patch Lineage & Windows Build Guide

## 1. Upstream Landscape (RTX 50 Series vs RTX 40 Series)

| Upstream Repo | Target GPU Architecture | When to Use |
|---|---|---|
| **https://github.com/jesdga95/basalt** | NVIDIA **Blackwell (`sm_120` / `sm_121`)** — RTX 5060 Ti / 5070 / 5070 Ti / 5080 / 5090 | **Use directly if you have an RTX 50-series GPU.** Upstream `v0.7.1` compiles main kernels strictly for `sm_120`/`sm_121` (native hardware FP4 Tensor Cores, TMA, PDL). You do **not** need `basalt-ada-sm89-nvfp4-zen3.patch`. |
| **https://github.com/KurrynDev13/Basalt-Ada** | NVIDIA **Ada Lovelace (`sm_89`)** — RTX 4060 Ti 16 GB / 4070 Ti Super / 4080 / 4090 | **Use as the base repo for RTX 40-series GPUs.** Our 17-commit Ada `sm_89` NVFP4 + Zen3 AVX2 patch applies cleanly onto `KurrynDev13/Basalt-Ada` commit `620095845f868e4cb618fd3e092905a35fe31ecb`. |

### Model & Drafter Asset References (Hugging Face)

- **DFlash2 Block Drafter**: `RadixArk/Qwen4-35B-A3B-Dflash2` (bundled inside community `.basalt` packs for `--drafter dflash2 --spec 8`)
- **Official-author `.basalt` Reference Pack**: `jesdga/Qwen4-35B-A3B-Basalt`
- **Community Heretic / NVFP4 Variants & Packs**:
  - `yanauto/Qwen4-35B-A3B-Heretic` / `yanauto/Qwen4-35B-A3B-Heretic-NVFP4`
  - `johnlockejrr/Qwen4-35B-A3B-Heretic-Basalt`
  - `Tyne-kor/Qwen4-35B-A3B-Heretic-Basalt`
  - `Shockem/Qwen4-35B-A3B-Uncensored-NVFP4-Basalt`

---

## 2. Included Patches Explained

### Patch A (For `Basalt-Ada` — Pure Python, Submitted as [PR #6](https://github.com/KurrynDev13/Basalt-Ada/pull/6)): `patches/qwen_native_high_effort.patch`

- **Scope note**: Upstream `jesdga95/basalt v0.7.1+` already ships a dedicated `serve/models/qwen4.py` dialect that handles this natively, so **RTX 50-series users on upstream `v0.7.1+` do NOT need this patch**. It applies to `KurrynDev13/Basalt-Ada` until `qwen4.py` is ported (submitted upstream as https://github.com/KurrynDev13/Basalt-Ada/pull/6).
- **Problem solved**: The real `Qwen4-35B-A3B` embedded Jinja chat template supports four native effort levels: `off`, `low`, `high` (its native balanced default), and `xhigh`. On `Basalt-Ada`, `Qwen(Dialect)` inherits `Dialect.effort_level()` which maps **both** `high` and `max`/`xhigh` to `xhigh` (making native `high` unreachable), while `medium` or Anthropic `thinking.budget_tokens` in `2049..8192` fails with HTTP 400 (`Unexpected reasoning effort medium`).
- **Fix**: Overrides `Qwen.template()` and `Qwen.effort_level()` in `serve/models/qwen.py` to inspect whether the loaded template natively defines `'high'`; if so, passes `high -> high`, `max -> xhigh`, and gracefully aliases `medium -> high` (matching upstream `Qwen4.effort_level` semantics with zero breaking change on older templates).
- **Verification**: `python -m unittest serve.tests.test_reasoning_effort serve.tests.test_thinking_budget_dialects` — **33/33 PASS**, plus live HTTP 200 verification on `high`, `xhigh`, `low`, and `medium`.

### Patch B (RTX 40 Series `sm_89` + AVX2 CPUs): `patches/basalt-ada-sm89-nvfp4-zen3.patch`

- **Exact Base Commit**: `620095845f868e4cb618fd3e092905a35fe31ecb` on `KurrynDev13/Basalt-Ada`.
- **Key Optimizations Included (17 commits, see `patches/COMMIT_MANIFEST.md`)**:
  - `sm_89` specialized `n_ff=512` NVFP4 decode & prefill (MMQ) kernels + Qwen4-35B-A3B NVFP4 packing support
  - `hc_fused_a3b`: fused `NE=256 top-8` router + shared-read + `glue_pub` on Tensor Cores with inline `q8_1`
  - Zen3 / AVX2 CPU expert kernels: MSVC `/arch:AVX2` on hot host TUs, bit-exact single-shift AVX2 unpack, `nb=2/8` specialization, `nt=1` tiled dispatch, slow-PCIe prefill CPU assist
  - Per-`n_draft` DFlash2 head CUDA graphs, early QSA/PLE uploads, Win32 low-latency pipe wait, GBNF LRU cache, `--kv nvfp4` backport
  - Zero lossy shortcuts; all parity checks passed 100%.

---

## 3. Building `Basalt-Ada` on Windows 11 (Pure-ASCII Path Rule!)

> **Critical Windows Rule**: `nvcc` + MSVC `cl.exe` can fail on non-ASCII (e.g. Chinese) directory paths. Always place source and build directories under a pure-ASCII path like `C:\build\basalt-ada-src` and `C:\build\basalt-ada-build`.

```powershell
# 1. Clone and check out the exact verified base commit
git clone https://github.com/KurrynDev13/Basalt-Ada.git C:\build\basalt-ada-src
git -C C:\build\basalt-ada-src checkout 620095845f868e4cb618fd3e092905a35fe31ecb

# 2. Apply both patches (use --ignore-whitespace if Windows autocrlf changed line endings)
git -C C:\build\basalt-ada-src apply --ignore-whitespace <REPO>\patches\basalt-ada-sm89-nvfp4-zen3.patch
git -C C:\build\basalt-ada-src apply --ignore-whitespace <REPO>\patches\qwen_native_high_effort.patch

# 3. Configure & build with VS 2022 BuildTools + Ninja + CUDA 13.2 (sm_89)
cmd /c 'cd /d C:\build && call "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat" >nul && cmake -S basalt-ada-src -B basalt-ada-build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_CUDA_ARCHITECTURES=89 -DBASALT_MODELS=all && ninja -C basalt-ada-build basalt'
```

After building:
1. Copy `C:\build\basalt-ada-build\basalt.exe` into `<BASALT_DIR>\bin\basalt.exe`.
2. Copy `cublas64_13.dll` and `cublasLt64_13.dll` from your local CUDA 13.2 installation (`C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v13.2\bin\x64\`) side-by-side into `<BASALT_DIR>\bin\` to prevent `0xC0000135` DLL load errors.

---

## 4. Roadmap: Potential Backports from Upstream `Basalt v0.7.1` to `sm_89`

Upstream `jesdga95/basalt v0.7.1` introduced several solo-stream Qwen4-35B-A3B optimizations that do **not** require Blackwell `sm_120` hardware and are good candidates for future community backport PRs to `Basalt-Ada` (estimated additional **`+3% ~ +6%`** lossless gain on 4060 Ti):

1. **`7e84cb35`**: Overlap solo DFlash2 commit beside `lm_head` via CUDA event on a dedicated stream (biggest single-stream win, ~`+2% ~ +3.5%`).
2. **`09dd8fc3`**: Solo DFlash2 attention full split (64 splits/KV head) + single-launch context K/V + remove intermediate `ao_` pack (~`+1% ~ +2%`).
3. **`a18bf69c` (kernel fusion part only, without `sm_90+` PDL)**: Fuse 3 DFlash2 elementwise kernel pairs (`dyn_conv2_bf16`, `dyn_conv2_add`, `swiglu_bf16`).
4. **`cde72c39` & `650e475a`**: Single-warp 2–3 token router window + fix Qwen4 opening a tool call inside thinking.

*(Note: `v0.7.1`'s PDL launches, GDN `mid_chain` TMA, and 64-request batching speedups either require `sm_90+`/`sm_120` hardware or only affect multi-user concurrency, not single-user Ada latency.)*
