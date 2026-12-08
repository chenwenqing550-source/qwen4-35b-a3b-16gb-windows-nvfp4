> **仓库导航**：[README](../README.md) | [完整基准与消融数据](BENCHMARKS.md) | [上游关系与编译补丁说明](UPSTREAM_AND_PATCHES.md) | [补丁包](../patches/COMMIT_MANIFEST.md) | [脱敏脚本](../scripts/start-qwen4-nvfp4.ps1)

> [!IMPORTANT]
> **版本选择先看这条（别一开始就盲目走旧基线！）**
> - **RTX 50 系显卡（Blackwell `sm_120`：5060 Ti / 5070 / 5070 Ti / 5080 / 5090）**：**请直接用官方上游最新 [`jesdga95/basalt v0.7.1+`](https://github.com/jesdga95/basalt)**（原生硬件 FP4 Tensor Core + 0.7.1 单流 DFlash2 并行重叠，5070 Ti Windows 实测 `264–440 tok/s`），**不要用本仓面向 40 系旧基线的 C++ 补丁**；直接复用本文的 Windows WDDM 零换页调优、启动参数、`--answer-room 24576`、客户端配置和 `qwen.py` 修复即可。
> - **RTX 40 系显卡（Ada `sm_89`：4060 Ti 16G / 4070 Ti Super / 4080 / 4090）**：官方上游 `v0.7.1` 硬锁 `sm_120/121` 无法直接在 40 系编译，需走 [`KurrynDev13/Basalt-Ada`](https://github.com/KurrynDev13/Basalt-Ada)。**请先查看 `Basalt-Ada` 最新 `main` 是否已合入 `v0.7.1+` 与 `sm_89` NVFP4 支持**——若已合入优先用新版；若尚未合入，再使用本仓基于 `62009584` 验证过的 `patches/basalt-ada-sm89-nvfp4-zen3.patch`（并可参考 [UPSTREAM_AND_PATCHES.md](UPSTREAM_AND_PATCHES.md) 继续反向移植 `0.7.1` 的 4 项单流 DFlash2 优化）。

# Qwen4-35B-A3B（NVFP4-DQ8 + Basalt）16GB 显存 Windows 100% 无损极致优化与部署指南

> **适用目标**：在消费级 **16GB 显存 NVIDIA 显卡 + 64GB 内存 + Windows 11 原生环境**下，以 **100% 无损输出** 运行 `Qwen4-35B-A3B`（完整多模态 + `512K`/`1M` 弹性长上下文 + 动态 GPU 识图 + DFlash2 投机解码），榨干硬件物理极限并彻底规避 Windows WDDM 隐式换页崩盘。
>
> **实测验证平台**：笔记本外接显卡坞 **RTX 4060 Ti 16GB（Ada `sm_89`，288 GB/s，PCIe 3.0 x4 仅 3.3 GB/s）** + Ryzen 7 5800H（8C/16T Zen3，无 AVX-512）+ 64GB DDR4-3200 + Windows 11。  
> **脱敏说明**：本文所有路径、UUID、密钥均使用通用占位符，可直接用于社区交流或按本机路径替换执行。

---

## 一、实测成绩与“读完能否直接复现”说明

### 1.1 实测性能演进（外接 RTX 4060 Ti 16GB，512K 上下文，100% 无损）

| 指标 | 社区常规 `llama.cpp`（16GB 卡） | `UD-Q4_K_XL`（Basalt Phase 4） | `NVFP4-DQ8`（`r1280_w6`） | **`NVFP4-DQ8`（最终版 `r640_w6`）** |
|---|---:|---:|---:|---:|
| **日常 Chat（tok/s）** | 41–55 | 78.3 / 86.3 | 80.0 / 93.9 | **83.0 / 89.9** |
| **写代码 Code（tok/s）** | 45–60 | 97.8 / 129.7 | 100.6 / 138.0 | **110.5 / 131.3** |
| **高命中代码 CodeExec（tok/s）** | ~60 | 147.5 | 164.4 | **169.6** |
| **53K 真实 Agent 长生成（tok/s）** | 易换页掉速 | — | — | **105.2（GPU 专家命中 98.0%）** |
| **预填充 PP18K / PP70K（tok/s）** | 300–1,000 | 2,437 / 2,864 | 2,674 / 3,078 | **2,699 / 3,095** |
| **动态 GPU 识图（首帧 / 缓存）** | 多关闭或纯 CPU | 2.86s / 0.24s | 2.45s / 0.19s | **2.19s / 0.18s** |
| **8 负载平均窗口耗时（ms/win）** | — | 29.11 | 28.82 | **26.27（较 `r1280` 快 +9.7%）** |
| **GPU 常驻专家槽（共 10,240 槽）** | — | 5,684（55.5%） | 6,738（65.8%） | **7,117（69.5%）** |
| **峰值显存 / WDDM 换页 / 停服** | 易触发换页 | 14,893 / — / 0 MiB | 14,889 / 0.0 / 0 MiB | **15,527 / 0.0 / 0 MiB** |
| **质量 / 70K 大海捞针 / 512K 2×视觉** | — | 6/6 · 3/3 · 过 | 6/6 · 3/3 · 过 | **6/6 · 3/3 · 过** |

### 1.2 实话实说：别人看这份文档能复现到什么程度？

为了避免“照抄跑不出同样速度”的困惑，把整套收益明确拆成两层：

1. **零改源码、直接照抄即可复现的 85%–90% 收益（通用层）**：
   - 使用 `Basalt` 引擎 + `NVFP4-DQ8` 模型包（含 DFlash2 投机头与 PLE 表）+ 本文第 5 节的完整启动参数、WDDM 零换页标定、CPU 核隔离、客户端防截断配置与 `qwen.py` 12 行纯 Python 补丁。
   - **如果你的显卡是 RTX 50 系（Blackwell `sm_120`，如 5070 Ti / 5080 / 5090）**：上游官方 Basalt 原生即针对 `sm_120` 硬件 FP4 Tensor Core 深度优化，**无需任何 C++/CUDA 源码改造**，照抄本文通用部署即可满血，台式机直插 5070 Ti 日常可达 `200–350+ tok/s`，5090 可达 `400–580+ tok/s`。
2. **仅 40 系 Ada（`sm_89`）+ 无 AVX-512 CPU 才需要的最后 10%–15% 极限收益（定制源码层）**：
   - 上游 `jesdga95/basalt` 主力面向 Blackwell（`sm_120`）；40 系 Ada 用户可先从社区分支 `KurrynDev13/Basalt-Ada` 起步。
   - 本测试平台在 `Basalt-Ada` 上进一步补充了 `sm_89` 专属 NVFP4 `n_ff=512` 解码/预填充、路由融合（`hc_fused_a3b`）与 Zen3 AVX2 单移位解包等定制优化（详见第 2.7 节）；若读者直接用上游预编译版 + 本文参数，依然能远超 `llama.cpp`（轻松突破 `60+ tok/s`），若要榨干最后 10%–15% 则需合入对应 `sm_89` / AVX2 补丁或使用编译好的二进制。

---

## 二、核心原理与多维度技术拆解

### 2.1 Qwen4-35B-A3B 内存拓扑与数据流

`Qwen4-35B-A3B` 虽然标称 35B / 每次激活 3B，但完整文件包含 **20B 级 PLE（Per-Layer Embedding / N-gram）查找表**、**40 层 × 256 个路由专家（共 10,240 个专家）**、**DFlash2 5 层块级投机头** 以及 **视觉编码器（mmproj）**，总包体约 `42.8 GiB`（其中实际加载的核心+专家权重 `20.2 GiB`，PLE 表约 `20.3 GiB`）。

16GB 显存跑出高吞吐的本质，是把 **“高频算子与热专家锁死在显存、冷专家锁死在页锁定内存、PLE 后台零阻塞晋升内存、投机解码把 1 次访存变 2–5 个 token”**：

```mermaid
flowchart LR
    SSD["NVMe SSD\n42.8 GiB .basalt 包"] -->|"冷启动异步装载\n(~27s READY)"| RAM
    SSD -->|"--ple-io auto\n就绪时直读，后台 32s 晋升锁定内存"| PLE["锁定 RAM: PLE 表\n(~20.3 GiB)"]
    RAM["页锁定 RAM (64GB 主机)\n冷专家补集 15.7 GiB\n+ 对话缓存 12 GiB\n+ 视觉权重 864 MiB"] <-->|"--adapt-every 1\n--adapt-swaps 12\n异步热专家换入"| VRAM
    RAM -->|"未命中专家 (~2%–25%)\n6 物理核 AVX2 并行计算"| CPU["CPU 专家池\n物理核 1–6 (6 workers)\n核 7 主控 · 核 0 留空给 OS"]
    VRAM["16GB 独立算力卡 VRAM\n常驻专家 7,117 槽 (11.7 GiB, 69.5%)\n+ 弹性 KV k8v4 (0.4~4.8 GiB)\n+ 密集层 / HC8 / Q8 Head / DFlash2\n+ 640 MiB 安全保留 (0 WDDM 换页)"] -->|"DFlash2 spec=8\n单窗验证 1–8 tokens"| OUT["100% 无损输出\n83–170 tok/s"]
    CPU -->|"仅传激活残差\n零 PCIe 权重回传"| VRAM
```

### 2.2 为什么选 `NVFP4-DQ8` 而不是 `UD-Q4_K_XL` 或 `Q3`？

1. **专家显存密度更高**：同样 `r640` 预算下，`UD-Q4_K_XL` 只能常驻 `5,684` 个专家槽（55.5%），换成 `NVFP4-DQ8`（专家 4-bit FP4 + 关键头/投机/密集层高精 DQ8/Q8_0）直接塞进 **`7,117` 个槽位（69.5%）**。
2. **命中率非线性跃升**：MoE 路由服从长尾分布，常驻槽位从 55.5% 提到 69.5% 后，配合每步动态换入（`--adapt-every 1 --adapt-swaps 12`），实战连续对话/写代码中的 GPU 专家命中率可稳定在 **90%–98%**，极大削弱了 CPU 内存带宽短板。
3. **100% 无损底线**：严禁靠降到 `Q3`/`IQ3` 或启用 `--route-tail-skip`、`--relaxed-drafting`、`--route-prior` 来“注水刷分”，因为代码生成与复杂逻辑推理对路由与投机校验极其敏感。

### 2.3 弹性 KV（`--kv k8v4`）与动态视觉（`--vision dynamic`）

- **为什么开 `512K` 上下文不拖慢中短对话？**  
  Basalt 的弹性 KV（Key 8-bit / Value 4-bit）在启动时仅为会话预留 `32,768` cells（仅占 **`0.4 GiB`** 显存），其余 `4.4 GiB` 上下文空间**平时照样划给专家缓存使用**；只有当真实对话超过 32K 时，KV 才按需向专家缓存末端“借槽”，对话结束后自动归还。因此中短对话下 `512K` 与 `256K` 速度几乎一致。
- **为什么 16GB 显存塞满专家还能 GPU 识图？**  
  开启 `--vision dynamic` 后，864 MiB 视觉编码器平时停放在页锁定 RAM 中不占显存；收到图片请求时，临时向专家缓存借用约 `1.54 GiB` 显存完成 GPU 编码（首帧 `2.19s`，缓存命中 `0.18s`），编码完立刻释放归还给专家槽，全程零 OOM、零换页。

### 2.4 Windows 独有生死线：WDDM 隐式换页与 `r640` 悬崖

在 Windows 上运行 16GB 显卡，最大的隐藏杀手是 **WDDM（Windows Display Driver Model）共享内存静默换页**：
- 一旦驱动判定本地显存紧张，WDDM 不会直接报 CUDA OOM，而是悄悄把部分显存页踢到系统内存（`Dedicated Usage > Local Usage`），结果生成速度直接从 `100 tok/s` 断崖跌至 `7–15 tok/s` 甚至硬死锁。
- **实测规律（双卡架构，RTX 4060 Ti 仅作纯算力卡，桌面显示由另一张卡承担）**：
  - `--vram-reserve-mib 1280`：常驻 `6,738` 槽，峰值 `14,889 MiB`，安全但浪费了 1.2 GiB 宝贵显存（均窗 `28.82 ms/w`）。
  - **`--vram-reserve-mib 640`（黄金甜点）**：常驻 **`7,117` 槽**，峰值 `15,527 MiB`（剩余 `581 MiB`），全套压测 + 512K 2×视觉下 **WDDM `max_evicted_mib = 0.0`**，均窗降至 `26.27 ms/w`（**提速 +9.7%**）。
  - `--vram-reserve-mib <= 512`（红线禁区）：必然触发 WDDM 换页甚至硬死锁。
- **单卡用户注意**：如果你只有**一张** 16GB 显卡同时接显示器（桌面 DWM + 浏览器会吃掉 0.8–1.5 GiB 显存），**切勿直接照抄 `640`**，请从 `1280` 起步按第 6 节 WDDM 计数器逐步下探。

### 2.5 CPU 核拓扑哲学：为什么 8 核 CPU 选 `w6` 反而比 `w7` 快 `+5.7%`？

在 8 核 16 线程 CPU（如 Ryzen 7 5800H）上，CPU 专家池不是线程越多越快：
- **`--pool-workers 6 --pool-affinity auto`（最优）**：
  - 6 个专家 worker 独占 **物理核 1–6**（逻辑核 `2, 4, 6, 8, 10, 12`，避开超线程争抢 AVX2 执行单元）；
  - Basalt 主控/CUDA 提交线程独占 **物理核 7**（逻辑核 `14`）；
  - **完整留出物理核 0（逻辑核 `0, 1`）给 Windows 中断、网卡、输入法和浏览器**。
  - 同时把已知后台抖动进程（如输入法、硬件控制中心）可逆地降权至 `BELOW_NORMAL + EcoQoS` 并绑到核 `0, 1`，确保推理核 1–7 零抢占。
- **反例**：`--pool-workers 7` 会挤占物理核 0，Windows 定时中断打断推理同步点，实测窗口抖动增加 `~1.5 ms/w`，总速度反而**倒退 `-5.4%`**；`--pool-workers 8` 会直接退化为无核绑定，抖动更严重。

### 2.6 DFlash2 投机解码与热专家种子档

- `--drafter dflash2 --spec 8`：用 5 层轻量级块级草稿模型一次预测最多 8 个 token，目标模型单次前向窗口验证并 100% 精确接受匹配前缀（写代码和长文时单窗平均产出 `2.5–4.8 tokens`，是把 288 GB/s 卡推上 `105–170 tok/s` 的核心杠杆）。
- `--expert-profile <seed.prof> --expert-profile-save <cur.prof>`：预先跑一轮混合负载（Chat + Code + 长文）生成热专家排序档案作为种子；后续每次启动按热力排序直接把最常用的 7,117 个专家装入显存，开局即满血，无需慢热。

### 2.7 进阶原理：Ada（`sm_89`）+ Zen3 AVX2 源码层都优化了什么？

如果社区开发者希望在 40 系 Ada（`sm_89`）与无 AVX-512 的 CPU 上复现最后 10%–15% 吞吐，核心改造点如下（按提交阶段整理）：
1. **Ada `sm_89` NVFP4 专化核（`n_ff=512`）**：为 Qwen4-35B-A3B 的 `n_ff=512` 专家维度补齐 `sm_89` 专属 NVFP4 解码与预填充（MMQ）核函数，避免走低效通用 fallback。
2. **Router + Shared-Read + Glue 算子融合（`hc_fused_a3b`）**：将 `NE=256 top-8` 路由、共享读取与 `glue_pub` 合并为单 kernel，削减逐层启动延迟（Windows WDDM 下减少 kernel launch 开销收益极高）。
3. **Host CPU Zen3 AVX2 极致解包**：开启 MSVC `/arch:AVX2` 编译热路径 TU，实现 bit-exact AVX2 单移位解包、`nb=2/8` 专化及 `nt=1` 分块调度，降低未命中专家的 CPU 尾延迟。
4. **DFlash2 按 `n_draft` 独立 CUDA Graph 捕获 + 预填充就地 `point_group` MMQ**：减少图重录与显存碎片。
5. **修复 `serve/models/qwen.py` 思考档位映射缺陷（纯 Python，所有卡通用！）**：Qwen4-35B-A3B 模板真实支持 `off / low / high / xhigh`（默认 `high`），但上游基类 `Dialect.effort_level` 把 `high` 也强转成了 `xhigh`，导致选 `high` 仍触发极限过度思考。修复后 `high` 与 `xhigh` 真实分离。

---

## 三、实测踩坑与已证伪的“伪优化”清单

下面这些方向看似很美，但都在严格受控 A/B 中**实测证伪**，社区复现时请直接绕开，避免浪费几十小时：

| 已证伪方向 | 实测现象与淘汰原因 |
|---|---|
| **Stage 5：Top-2 单分叉树形投机验证** | 固定专家槽下 22/22 `temp=0` 与 6/6 `temp>0` 虽实现 100% 无损，但 Ada 卡上额外树形开销大于分叉收益：热机 6 负载中 3/6 核心负载回退（`-4.7%` ~ `-6.5%`），全套 6/8 负载单窗耗时变慢，已果断 NO-GO 回退。 |
| **Stage 4A：`hc_fused_a3b` 2 CTA/SM + `CN_DIRECT_SC`** | 在 `sm_89` 上加剧寄存器/缓存竞争，实测整体 **倒退 `-8.45%`**。 |
| **`--vram-reserve-mib <= 512`** | Windows WDDM 隐式换页与硬死锁，零容忍。 |
| **`--pool-workers 7` 或 `8`（8C CPU）** | `w7` 挤占 Core 0 导致速度下降 `-5.4%` 且系统卡顿；`w8` 取消核绑定。 |
| **`--adapt-swaps 16/24`（配合 `--adapt-every 1`）** | 过度换入挤占 PCIe 3.0 x4 带宽，反而不如 `adapt-every=1, adapt-swaps=12` 稳快。 |
| **有损加速（`--route-tail-skip` / `--relaxed-drafting` / `--route-prior`）** | 破坏严格数学等价性，长代码与工具调用易出现隐性逻辑错误。 |
| **`REALTIME_PRIORITY_CLASS`** | 极易饿死 Windows 键鼠与显示驱动线程导致假死；仅使用 `HIGH_PRIORITY_CLASS`。 |
| **客户端 `maxTokens: 32768` + 默认 `xhigh`** | Basalt 默认 `--answer-room auto` 只给正文留 25%（`8,192` tokens），模型把 `24,576` tokens 烧在 `<think>` 里后，调用 `write` 写长文件时 JSON 未闭合即被截断作废。 |
| **热更新插件只改内部 import 不换入口名** | Node.js ESM 按入口 URL 缓存模块；修改插件逻辑后若宿主机未重启，需切换入口文件名（如 `plugin-v3.mjs`）才能绕过缓存，否则旧逻辑会误启旧模型触发 `404 model_not_found`。 |

---

## 四、从零部署教程（Windows 11 原生，可直接复制）

### Step 1：确认硬件环境与显卡 UUID

在 PowerShell 5.1 中检查显卡列表、UUID、显存和 CUDA 驱动（需 CUDA 13.x 驱动与 64GB 系统内存）：

```powershell
nvidia-smi -L
nvidia-smi --query-gpu=index,uuid,name,memory.total,memory.used,memory.free,pcie.link.gen.current,pcie.link.width.current --format=csv,noheader,nounits
```

记下你用于推理的 16GB 显卡 UUID（下文统一写作 `<GPU_UUID>`）。**务必通过 UUID 锁卡**，防止核显或另一张亮机卡被误用。

### Step 2：获取上游仓库、模型包与同目录 cuBLAS DLL

#### 2.1 上游仓库与模型资产指引

| 类别 | 推荐上游仓库 / 模型页 | 适用场景与说明 |
|---|---|---|
| **Basalt 官方上游引擎** | https://github.com/jesdga95/basalt | **RTX 50 系（Blackwell `sm_120`）首选**，原生满血硬件 FP4 Tensor Core |
| **Basalt-Ada 40 系适配上游** | https://github.com/KurrynDev13/Basalt-Ada | **RTX 40 系（Ada `sm_89`）起步仓库**；本实测在此基础上继续迭代了 `sm_89` NVFP4 `n_ff=512` 与 Zen3 AVX2 定制提交 |
| **DFlash2 块级投机头** | Hugging Face：`RadixArk/Qwen4-35B-A3B-Dflash2` | 供 `--drafter dflash2 --spec 8` 使用（多数社区 `.basalt` 包已内嵌） |
| **原版 `.basalt` 容器包** | Hugging Face：`jesdga/Qwen4-35B-A3B-Basalt` | Basalt 作者提供的标准 Qwen4 `.basalt` 打包参考 |
| **社区 Heretic / NVFP4 变体** | Hugging Face：`yanauto/Qwen4-35B-A3B-Heretic`（含 `-NVFP4`）、`johnlockejrr/Qwen4-35B-A3B-Heretic-Basalt`、`Tyne-kor/Qwen4-35B-A3B-Heretic-Basalt`、`Shockem/Qwen4-35B-A3B-Uncensored-NVFP4-Basalt` | 按需选择原版或社区已打包的 NVFP4 `.basalt`；也可使用 Basalt 自带打包工具将权重 + DFlash2 + PLE 自行封成单个 `.basalt` 包 |

> **Windows 自行源码编译避坑**：若需从源码编译 `basalt.exe`，请务必将源码与构建目录放在**纯英文 ASCII 路径**（如 `C:\build\basalt-src`、`C:\build\basalt-out`），在 VS 2022 `vcvars64.bat` 环境下使用 `CMake + Ninja + CUDA 13.2` 编译，避免中文路径触发 `nvcc`/`cl` 失败。

#### 2.2 目录准备与 DLL 避坑

建议将引擎和模型放在纯英文短路径（如 `C:\llm\basalt`、`E:\models`）。

1. 确认已就位以下文件：
   - 引擎目录 `<BASALT_DIR>`：包含 `bin\basalt.exe` 及 `serve\`（Python HTTP 服务层）
   - Python 3.10+ 虚拟环境 `<VENV_PYTHON>`（安装 `psutil`、`pyyaml` 等服务依赖）
   - 模型包 `<MODEL_DIR>\Qwen4-35B-A3B-Heretic-NVFP4-DQ8.basalt`（含内嵌 DFlash2 投机头与 PLE 表；若使用原版则替换为对应 `.basalt` 文件名）
2. **关键避坑（消除 `0xC0000135` 找不到 DLL 错误）**：  
   将与你 CUDA 版本匹配的 `cublas64_13.dll` 和 `cublasLt64_13.dll` **直接复制一份放到 `<BASALT_DIR>\bin\` 与 `basalt.exe` 同目录**，不要仅依赖环境变量 `PATH`。

### Step 3：修复 `serve/models/qwen.py` 原生 `high` 思考档映射（强烈推荐）

打开 `<BASALT_DIR>\serve\models\qwen.py`，将 `Qwen.template` 替换为以下代码，解锁 Qwen4-35B-A3B 原生 `high` 均衡档（不再被暗改成 `xhigh`），同时兼容 `medium` 请求不报 400：

```python
    def template(self, source):
        self._native_high = "'high'" in source or '"high"' in source
        self._native_medium = "'medium'" in source or '"medium"' in source
        return frontend.ChatTemplate(source)

    def effort_level(self, level):
        if isinstance(level, int):
            raise ValueError(f"unknown reasoning effort {level!r}: use none, low, medium, high or max")
        if getattr(self, "_native_high", False):
            if level == "max":
                return "xhigh"
            if level == "medium" and not getattr(self, "_native_medium", False):
                return "high"
            return level
        return super().effort_level(level)
```

修改后在 `<BASALT_DIR>` 下运行单元测试确认无回归：

```powershell
& "<VENV_PYTHON>" -m unittest serve.tests.test_reasoning_effort -q
```

### Step 4：最优无损启动命令（核心生产参数）

在 PowerShell 5.1 中执行（将 `<...>` 替换为你的实际路径与随机 API Key；单卡同时接显示器时，请先将 `--vram-reserve-mib` 改为 `1280` 测试）：

```powershell
$env:CUDA_DEVICE_ORDER = 'PCI_BUS_ID'
$env:CUDA_VISIBLE_DEVICES = '<GPU_UUID>'
$env:BASALT_API_KEY = '<自定义32位以上随机API密钥>'
$env:PYTHONUTF8 = '1'
$env:PYTHONUNBUFFERED = '1'

Set-Location '<BASALT_DIR>'
& '<VENV_PYTHON>' -u -m serve.server `
  --engine-bin '<BASALT_DIR>\bin\basalt.exe' `
  --model '<MODEL_DIR>\Qwen4-35B-A3B-Heretic-NVFP4-DQ8.basalt' `
  --alias 'qwen4-35b-a3b-heretic-nvfp4-dq8-512k' `
  --host 127.0.0.1 `
  --port 18204 `
  --vision dynamic `
  --max-context 524288 `
  --kv k8v4 `
  --resident-experts `
  --vram-reserve-mib 640 `
  --ram-reserve-mib 2048 `
  --pool-workers 6 `
  --pool-affinity auto `
  --adapt-every 1 `
  --adapt-swaps 12 `
  --conversation-cache-mib 12288 `
  --conversation-cache-slots 8 `
  --conversation-cache-min-tokens 1024 `
  --answer-room 24576 `
  --drafter dflash2 `
  --spec 8 `
  --ple-io auto `
  --expert-profile-save '<STATE_DIR>\learned-nvfp4-512k.prof'
```

> **热专家种子档用法**：第一次跑完 5–10 轮日常对话+写代码后正常退出（`Ctrl+C`），引擎会自动保存 `<STATE_DIR>\learned-nvfp4-512k.prof`。之后启动时多加一个参数 `--expert-profile '<STATE_DIR>\learned-nvfp4-512k.prof'`，即可每次冷启直接预填最热的 7,117 个专家！

#### 关键参数速查表

| 参数 | 推荐值 | 核心作用 |
|---|---|---|
| `--vram-reserve-mib` | 双卡独立算力卡 `640`；单卡接显示器 `1024–1280` | 显存安全垫；越小常驻专家越多，但必须满足 WDDM 换页 `== 0` |
| `--pool-workers` | `物理核数 - 2`（8C 选 `6`，6C 选 `4`，12C+ 可选 `8`） | 留 1 核给主控线程、留 Core 0 给 OS/浏览器 |
| `--pool-affinity` | `auto` | 自动绑物理核，杜绝超线程争抢与跨核抖动 |
| `--kv` | `k8v4` | 弹性 KV 压缩，512K 初始仅占 0.4 GiB |
| `--adapt-every / --adapt-swaps` | `1 / 12` | 每步轻量异步热专家换入，迅速爬升至 90%–98% 命中 |
| `--drafter / --spec` | `dflash2 / 8` | 100% 无损块级投机解码，提速核心杠杆 |
| `--ple-io` | `auto` | 就绪时 SSD 直读快启，后台 ~32s 自动把 20.3 GiB PLE 表升入锁定 RAM |
| `--vision` | `dynamic` | 平时零显存，识图时动态借槽、用完归还 |
| `--answer-room` | `24576` | 配合客户端 `maxTokens=65536`，保证无论思考多深，至少留 24K 给正文与工具调用 |

### Step 5：系统级稳定性守卫（生产级推荐）

如果封装守护进程脚本（Python / PowerShell），建议加上三条硬护栏：
1. **进程优先级**：将 `basalt.exe` 与 `serve.server` 设为 `HIGH_PRIORITY_CLASS`（**绝不要用 `REALTIME`**）。
2. **后台降噪**：启动期间可逆地将输入法/厂商控制台等突发后台进程降为 `BELOW_NORMAL + EcoQoS` 并绑到物理核 0（`CPU 0, 1`），停服时自动恢复原设置。
3. **NVML 显存红线**：每 200ms 采样目标显卡显存，若 `used > 15800 MiB` 或 `free < 384 MiB`（针对 16GB 独立算力卡；单卡按实际安全线调低）则立刻通过 Windows Job Object 终止整个进程树，严防拖死系统。

### Step 6：客户端防截断与防过思配置（以 OpenAI 兼容客户端 / Agent 为例）

1. **模型声明配置（YAML / JSON）**：
   - `api`: `openai-completions`
   - `baseURL`: `http://127.0.0.1:18204/v1`（注意本地回环请求务必关闭系统代理：`trust_env=False` / `Proxy=$null`）
   - `contextWindow`: `524288`（或 `262144` / `1048576`）
   - **`maxTokens`: `65536`**（关键！512K 弹性 KV 下无额外显存开销；配合服务端 `--answer-room 24576`，允许最多 `40,960` 思考 + 保底 `24,576` 正文/工具调用）
   - `input`: `[text, image]`
   - `reasoningEfforts`: 严格对应模型原生四档 **`off` / `low` / `high` / `xhigh`**，**日常默认设为 `high`**，遇高难算法/排错再手动切 `xhigh`。
2. **Agent 系统提示词建议（防大型单文件截断）**：
   > 生成大型单文件（如复杂 HTML/SVG/动画/前端页面）时：重复几何元素（辐条、粒子、建筑、帧序列等）优先用 JS 循环或参数化代码生成，不要在思考区手算大量静态坐标；预计文件超过约 400 行时，优先先写入主体骨架再分块编辑补全，避免单次工具调用因超长截断而整段作废。

---

## 五、五步上线验收清单（确认真正跑满且零隐患）

部署完成后，按以下 5 项逐条验收：

1. **核查运行态无有损开关**：
   ```powershell
   (Get-CimInstance Win32_Process -Filter "Name='basalt.exe'").CommandLine
   ```
   确认包含 `--kv k8v4`、`--drafter dflash2`、`--spec 8`、`--ple-io auto`，且**绝不包含** `--route-tail-skip` / `--relaxed-drafting` / `--route-prior`。
2. **核查 Windows WDDM 零换页（最关键！）**：
   在运行大段长输出或识图推理期间，另开 PowerShell 连续采样：
   ```powershell
   $pidEng = (Get-Process basalt).Id
   $paths = @("\GPU Process Memory(pid_${pidEng}_*)\Dedicated Usage", "\GPU Process Memory(pid_${pidEng}_*)\Local Usage")
   (Get-Counter $paths).CounterSamples | Format-Table InstanceName, Path, @{N='MiB';E={[math]::Round($_.CookedValue/1MB,1)}} -AutoSize
   ```
   **通过标准**：显存主实例满足 **`Dedicated Usage == Local Usage`**（差值为 `0` 即零换页）。如果出现 `Dedicated > Local`，说明当前 `--vram-reserve-mib` 太激进，请以 `128 MiB` 为步长调大（如 `640 → 768 → 896 → 1024 → 1280`）直到全程差值为 `0`。
3. **核查受载 PCIe 链路**：
   空闲时显卡会节能降速到 `Gen1`，必须在**推理进行中**运行 `nvidia-smi --query-gpu=pcie.link.gen.current,pcie.link.width.current --format=csv,noheader` 确认升回满速（如 `Gen3, 4` 或台式机 `Gen4/Gen5, 16`）。
4. **核查思考档位与预算生效**：
   分别用 `reasoning_effort: "high"` 与 `"xhigh"` 发 `max_tokens: 65536` 请求，确认服务端日志打印 `thinking budget 40960 tokens, output cap 65536 (answer-room 24576)`，且 `high` 明显比 `xhigh` 更干脆克制。
5. **核查停服显存彻底归零**：
   正常停止服务后执行 `nvidia-smi -i <GPU_UUID> --query-gpu=memory.used,memory.free --format=csv,noheader,nounits`，确认 `memory.used` 回归 **`0 MiB`**（纯算力卡）且端口 `18204` 已关闭。

---

## 六、不同硬件平台迁移参数参考

| 硬件平台 | 推荐 `--vram-reserve-mib` | 推荐 `--pool-workers` | 预期日常生成速度（NVFP4-DQ8 + DFlash2） | 关键说明 |
|---|---:|---:|---:|---|
| **笔记本外接 4060 Ti 16G**（PCIe 3.0 x4，双卡） | `640` | `物理核 - 2`（如 6） | **83–170 tok/s** | 需搭配 40 系 Ada 核优化榨干最后 10%–15% |
| **台式机单卡 4060 Ti 16G**（接显示器，PCIe 4.0 x8） | `1024–1280`（实测下探） | `物理核 - 2` | **90–185 tok/s** | PCIe 更快、换入更顺，但单卡需给桌面留够余量防 WDDM 换页 |
| **台式机 RTX 5070 Ti 16G**（Blackwell `sm_120`，896 GB/s） | 双卡 `640` / 单卡 `1024` | `物理核 - 2` | **200–350+ tok/s** | 上游官方 Basalt 直接满血硬件 FP4 TC，无需 40 系补丁 |
| **RTX 3090 / 4090 24G** | `1024` | `物理核 - 2` | **250–450+ tok/s** | 全部 `10,240` 个专家（16.9 GiB）可 100% 塞满显存，彻底 0 CPU 拖累 |
| **RTX 5090 32G**（Blackwell，1.79 TB/s） | `1024` | `物理核 - 2` | **400–580+ tok/s** | 100% 全常驻 + 原生 FP4 TC，全场景天花板 |
