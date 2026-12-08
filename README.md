# 永劫无间 (Naraka: Bladepoint) on Linux — 一键调优

在 **Arch / CachyOS + Steam Flatpak + Proton** 上实测出来的调优方案。目标:
**不闪退、帧率稳、延迟低**, 并把配置压到 **8GB 轻薄本**也能跑的程度。

## 快速开始

```bash
git clone https://github.com/xingchen-333/naraka-linux-tuning.git
cd naraka-linux-tuning

./install.sh                    # 自动按内存选预设(推荐)
./install.sh --preset ultra-low # 8GB 轻薄本 / 集显
./install.sh --preset balanced  # 16GB 主流独显
./install.sh --preset quality   # 32GB+ 高配

scripts/diagnose.sh             # 体检报告: 显卡/供电/内存/GC 停顿
./install.sh --uninstall        # 还原所有备份
```

安装完 **重启 Steam 客户端** 全部生效。

## 三档预设

| 预设 | 目标内存 | 内部渲染分辨率 | 画质档 | 帧率上限 | 说明 |
|---|---|---|---|---|---|
| `ultra-low` | ≤8GB | 50% (960×540) | 全 0, AA 关 | 锁 60 | 轻薄本/集显, 最低显存与内存占用 |
| `balanced` | 16GB | 66.7% (1280×720, DLSS 质量) | 特效 0, 模型/纹理/阴影 1 | 不限帧 | 默认档, 延迟优先 |
| `quality` | 32GB+ | 75% | 多数 1 | 不限帧 | 画质优先 |

> **锁帧 vs 不限帧**: DXVK 的限速器用 sleep 对齐帧时点, 每帧平均晚半帧呈现 → **锁帧会增加约 5ms 延迟**。
> 想帧时间恒定(观感更稳)就锁 90; 想输入最灵敏就不锁。脚本默认不限帧。

## 它做了什么

| # | 项目 | 解决什么问题 |
|---|---|---|
| 1 | **NVIDIA Vulkan 驱动进沙箱** (flatpak 扩展 `org.freedesktop.Platform.GL.nvidia-<版本>`) | **闪退**: 沙箱里没有 NVIDIA 的 Vulkan ICD, 游戏被逼到 Intel 核显, 加载 3D 场景时 GPU 挂起 → `d3d11: graphics device removed` 直接退出 |
| 2 | **画质预设** | GPU 瓶颈: 阴影/SSR/云/后处理在最高档时, 80W 的移动版卡扛不住 |
| 3 | **dxvk.conf** | `hideIntegratedGraphics` 强制独显; `numCompilerThreads` 把着色器编译锁在性能核(混合 CPU 上能效核会造成顿挫); 可选 `maxFrameRate` 锁帧 |
| 4 | **ananicy 规则** | 游戏进程 `nice -20` 最高优先级; 反作弊 `NeacClient.exe` 降到 `nice +5` / IO idle(它常驻吃 40~48% CPU) |
| 5 | **GameMode** | `gamemoded` 启用 + 给 flatpak Steam 补 `com.feralinteractive.GameMode` 总线权限(默认 flatpak 根本连不上, GameMode 等于没装) |
| 6 | **Steam 客户端加速** | 关掉 `EnableShaderBackgroundProcessing`: 否则每次开客户端都要搬 3.7GB 着色器缓存, 界面长时间加载 |
| 7 | **DXVK HUD** | `DXVK_HUD=1` 实时帧率/帧时间(flatpak 里 MangoHud 的库不可见, 用 DXVK 自带的这个) |

## 硬件/固件建议(软件改不了的部分)

1. **内存 32GB** — 最重要。游戏工作集实测约 **10GB**, 16GB 机器会持续换页,
   UE 每次垃圾回收要 **0.15~1.5 秒**主线程冻结, 这是"卡顿"的头号原因。
2. **独显直连** — 内屏挂在核显上时, 每帧都要经 CPU 中转, 延迟多 1~3ms。
   ASUS TUF F15: BIOS → Advanced → **ASUS Multiplexer** → `Ultimate`, 或 Armory Crate 里切显示模式。
   (Linux 下这个开关由 `/sys/devices/platform/asus-nb-wmi/gpu_mux_mode` 控制, 但**切换必须重启**。)
3. **插电玩** — 电池供电时 NVIDIA 功耗上限会从 **80W 掉到 55W**, 实测帧率明显下滑。这是最容易忽略的坑。

## 故障排除

**闪退 / 画面里 GPU 名字是 Intel**
```bash
scripts/diagnose.sh
```
确认渲染器是 NVIDIA。如果是核显, 说明 flatpak 里没有 NVIDIA 的 Vulkan 扩展:
```bash
flatpak install --user flathub org.freedesktop.Platform.GL.nvidia-$(cat /proc/driver/nvidia/version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
```
(扩展版本号必须与内核驱动完全一致, 否则用不了)

**卡顿 / 帧率忽高忽低**
- 看 `scripts/diagnose.sh` 里 `major=` 的缺页计数, 持续增长 = 在从 swap 换页 → 加内存
- 看 GC 停顿那一段, 400ms 级别的停顿就是内存不够导致 UE 频繁回收
- 检查是不是**电池供电**(见上面第 3 条)

**Steam 客户端界面长时间加载**
```bash
grep -a EnableShaderBackgroundProcessing "$STEAM_ROOT/config/config.vdf"
```
应为 `0`。另外国内网络下 Steam 商店/新闻走直连会很慢, 开着代理客户端即可。

**Steam 报 `AppError_16` / 游戏启动了但旧进程还在**
必须通过 Steam 关闭再启动。直接 kill 内层进程会让启动器 `StartGame.exe` 残留,
Steam 认为应用仍在运行而拒绝再次启动。仓库里的 `scripts/steam-restart.sh` 处理了正确的顺序。

## 已验证环境

- CachyOS (Linux 6.18.66-cachyos-lts) / Steam Flatpak / Proton Experimental (DXVK 3.x)
- i5-13500H + RTX 4050 Laptop (80W) + 16GB 内存 + ASUS TUF F15 FX507VU
- 全部数据见 [docs/FINDINGS.md](docs/FINDINGS.md)

---

## 8GB 内存 + 无独显轻薄本(目标: 稳定 50 帧, 系统总占用 ≤ 6GB)

```bash
./install.sh --preset ultra-low
```

### 这一档和普通档的差别

| 项 | balanced (16GB 独显) | **ultra-low (8GB 核显)** |
|---|---|---|
| 输出分辨率 | 1920×1080 | **1280×720** |
| 内部渲染分辨率 | 1280×720 (DLSS 质量) | **960×540** (renderScale 0.75) |
| 画质档 | 特效 0 / 模型·纹理·阴影 1 | **全部 0, 连抗锯齿都关** |
| 特效·阴影·SSR·云·AO·后处理 | 部分关 | **全关** |
| 帧率上限 | 不限帧 | **锁 60** (省电、降温、减少热降频) |
| DLSS 帧生成 / 锐化 | 关 / 开 | **关 / 关** (核显上 DLSS 本就不可用) |
| malloc arena | 默认 | **限制为 2** (16 线程进程在 8GB 机器上的碎片控制) |

### 内存预算怎么守住 6GB

实测(16GB 机器, 独显):
```
游戏工作集(RSS + swap): 开局 4.3GB → 4分钟 9.3GB → 20分钟 10.4GB
每次 GC: Unloading 55213 unused Assets, Total: 799.5 ms (MarkObjects 510ms)
对象总数: 451353
```

**核显没有独立显存, 贴图和模型全部吃系统内存**, 所以这 10GB 在 8GB 机器上会直接压垮系统。
要守住 6GB:

1. **游戏内必须关闭"其他玩家服装/武器特效"** —— 这是每个角色身上最高开销的部分,
   人物越多特效越多, 帧率和内存同时被吃。见下面"必须手做的一步"。
2. **桌面尽量空**: 浏览器/IDE/桌面插件全关, 只留游戏。桌面吃掉的每一 MB 都是从游戏那里抢的。
3. **swap 必须落在 zram(zstd) 上**, 不要用磁盘 swap: 磁盘 swap 一次缺页几十毫秒, 直接造成顿挫。
   CachyOS 默认就是 zram(zstd), 保持默认即可; 若你手动换过, 换回来。
4. **用 `scripts/memwatch.sh` 盯预算**: 每 3 秒打印 游戏RSS / 游戏Swap / 工作集 / 系统可用 / 总Swap。
   目标是"工作集"列不超过 6000MB。

### 必须手做的一步(外部改不了)

"其他玩家服装/武器特效"这个开关存在**反作弊加密的 PlayerPrefs** 里
(`HKCU\Software\24Entertainment\Naraka` 下的 `QualitySettingLv_steam` 是 base64 包着的加密二进制,
解出来不是明文), 所以脚本无法代劳, 只能你在游戏里点:

> 图像设置 → 特效 / 其它 → 关闭 **他人(其他玩家)服装与武器特效**
> (不同版本文案略有差异, 找带"其他玩家/他人"的开关即可)

顺便把 **动态分辨率** 关掉、**动态模糊** 关掉, 避免分辨率在负载变化时反复抖动。

### 核显机器注意

- **别装 NVIDIA 扩展**: 核显机器用不到, 装了反而可能抢走 Vulkan 设备。
  本脚本只在你检测到 NVIDIA 显卡时提示安装。
- **DXVK 需要 Vulkan 驱动**: Intel 核显用 Mesa 的 ANV(iXe), AMD 用 RADV, 都自带 DXVK 需要的 Vulkan。
- 核显上 **DXSS/FSR3 等放大器**可用性有限, 预设里 `upSamplingType` 已按 DX11 原生路径走,
  靠 `renderScale` 直接降内部分辨率, 这是核显最有效的手段。
