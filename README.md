# 低配置永劫 AI 优化方案

> **把这个仓库丢给你的 AI, 让 AI 直接把你的老电脑救活。**
>
> 众所周知永劫的优化很差; 本项目致力于**哪怕是 8GB 的轻薄本, 也能稳定跑起来**。
> 代价是有画质损失 —— 但那总比打不了强。
>
> **"稳定运行"的定义**(不是帧率截图好看就算):
> - **不卡顿**: 帧时间不忽长忽长, 没有每几秒一次的顿挫
> - **不抽帧**: 不会周期性掉一帧
> - **长时间一致**: 连开几小时, 手感和帧率与刚启动时一样
>
> 这不是"改几个选项"的手工活, 所以**请让 AI 来做**: 把仓库链接交给你的 AI 代理,
> 它照着 [AGENTS.md](AGENTS.md) 执行即可。人类手动进游戏改画质, **反而会把优化覆盖掉**。

---

## 最重要的三件事 (如果只读三行, 读这个)

1. **[docs/REASONING.md](docs/REASONING.md) 是核心** —— 里面是**思路**: 怎么诊断、
   怎么定位、为什么这么改、以及踩过的坑。**只读命令不看思路, 后人会重新绕一遍弯路。**
2. **分清场景再谈帧率** —— 同一个游戏进程里, 大厅能跑 272 FPS, 对局只有 43.7 FPS。
   早期版本把大厅数字当对局帧率宣传, 是**明确的错误**。
3. **收益最大的一处改动不是画质, 是线程数** —— 游戏自带的
   `StreamingAssets/IntelCPU.cfg` 里没有你的 CPU 型号, Unity 就只用 3 个工作线程,
   对局时把渲染线程饿死。补上你的 CPU 型号后, 本机实测 **43.7 -> 127.8 FPS**。

---

## 本机实测 (i5-13500H + RTX 4050 Laptop 80W + 16GB, map_id 4900006 对局)

| 指标 | 调优前 | 调优后 |
|---|---|---|
| **对局帧率 (HUD 直读)** | **43.7** | **127.8 平均** (最低 100.8 / 最高 135.8) |
| 帧时间 | 22.9 ms | **7.8 ms** |
| GPU 占用 | 33% ~ 41% | 46% ~ 64% |
| 渲染线程 `UnityGfxDeviceW` | 93.7% (被饿死) | **53.0%** |
| Unity GC 冻结 | 9 次共 7.52 s | 1 次 0.86 s |
| Unity Job Worker 数 | 3 | **6** |

**归因说明(重要, 别过度解读)**: 43.7 -> 127.8 是**三处改动同时生效**的结果,
本轮**没有做严格的单变量对照**。已知:

- **Job Worker 3 -> 6 是主因**: 渲染线程 UnityGfxDeviceW 从 93.7% 降到 53.0%,
  Job Worker 从 3x68% 变成 6x30.7% -- 渲染线程不再被饿死。
- **频率上限 3.6GHz 单独做过 A/B**(同一局、同一场景、连续采样):
  开启 = 平均 **127.8** (100.8~135.8), 关闭 = 平均 **111.0** (108.1~116.5)。
  **锁频反而更快**, 因为避免了 core 级降频造成的帧时间抖动。
- **移除 MALLOC_ARENA_MAX** 的单独收益**未测量**。
- 改前/改后的进程运行时长不同(约 30 分钟 vs 约 20 分钟),
  GC 冻结次数"9 次 -> 1 次"的对比窗口不等长, **只能当趋势看, 不能当精确倍数**。

> **想自己验证归因?** 见 docs/REASONING.md 第 5 节: 每次只改一个字段 -> 重启 ->
> 同一场景采样。这是本项目最需要的补充实测。

12 次连续采样: 116.4 / 133.7 / 128.6 / 118.2 / 132.1 / 133.2 / 133.1 / 133.2 / 135.8 / 122.3 / 131.4 / 100.8

> **测量场景的核实程度(重要)**:
> - 已确认: 采样时 `map_id 4900006` 已加载(日志有 battle_load 事件), GPU 46~64%
> - **同屏玩家数未核实** —— 游戏日志不记录, 目前只能引用用户口述的"30 人"。
>   **注意: 这不等于排除 30 人压力线。** 用户明确要求「就算 30 人同时混战的, 那也必须高于在 github 上说明的稳定的帧率以上」,
>   该要求**仍然有效**, 只是当前缺少可验证的人数判定方法。
>   待补的判定方法(任选其一并留证): ① 采样时截图, 由人工/AI 读画面数同屏角色;
>   ② 对局内同时抓 HUD 与整屏画面, 记录出生点/队伍信息; ③ 在蓬莱岛固定时段复测, 若日志可解析房间人数则一并记录。
>   **在补上之前, 本仓库的帧率声明不得表述为"30 人混战基准"。**
> - **无法复核: 采样瞬间的确切场景** —— 那次会话的 Player.log 已被后续启动覆盖
> - 因此这两个数字应理解为"某次对局中的 HUD 读数", **不构成 30 人压力线的验证**
> 测量方法与工具见 [docs/FINDINGS.md](docs/FINDINGS.md) 第 0 / 2.3 节。

### 24 人帮派战 / 12v12(2026-12-09 17:37~17:40 实测)

上面的 127.8 来自 **map_id 4900006** 那次采样(场景不同, 人数不同)。
下面把**帮派战(24 人, 12v12)**当压力场景重测 —— 这是本仓库最该盯的场景:

| 指标 | 平静期(20 次采样) | **激战期(12 次采样)** |
|---|---|---|
| 帧率 | 平均 142.3 / 中位 143.8 | **平均 93.4 / 中位 99.7 / 最低 66.9** |
| 帧时间 | 7.0 ms | 10.7 ms(最差 15.0 ms) |
| 网络延迟(HUD 右上角) | — | **160 ms** |
| GC 冻结 | Total 中位 259 ms / 最大 872 ms | Total 中位 686 ms / **最大 806 ms** |
| swap | 4.45 GB | **4.87 GB** |
| GPU | 38~64% / 2598 MiB | 44% / 2174 MiB |

**诚实结论**: 目标写的是"稳定 200+", 24 人激战期实测 **93.4**, **没达到**。
靶子已定位(docs/FINDINGS.md 13.23.3): GC 冻结 806 ms、swap 4.87 GB、敌方特效。
下一步实测见 13.26(Job Worker 上调 / 增量 GC 时间片 / 线程上限)。

### 目标档位 (注意区分"目标"与"实测")

| 预设 | 目标配置 | 目标帧率 | 实测状态 |
|---|---|---|---|
| `dgpu-16g` | 16GB + 独显 | 稳定 200+ | **实测 127.8**(map 4900006); **24 人帮派战激战期 93.4** —— 200+ 未达到 |
| `dgpu-16g-tight` | 16GB + 独显(**内存紧张**, 默认自动选它) | 稳定 100+ | 工作集 10.1GB -> 4.3GB, **换页风暴归零** |
| `dgpu-8g` | 8GB + 独显 | 稳定 120+ | **无实机数据**(推演) |
| `igpu-8g` | 8GB + 纯核显 | 稳定 70+ | **无实机数据**(推演) |

> **诚实标注**: 只有 `dgpu-16g` 有对局实测帧率, 且只有**一个场景**。
>
> **`dgpu-16g-tight` 是新加的内存紧张档**:
> 16GB 机器跑对局时, 游戏工作集实测 **10.1 GB**, 而系统 MemAvailable 只有 4.4 GB,
> 缺口靠 zram 补 -> 每秒换入 0.5~26 MB -> **每秒卡一次**(内核 OOM 通知也确认了内存不足)。
> 这一档把 12 项画质全压到 0 来换内存, 实测工作集降到 **4.3 GB**, 换页归零。
> 详见 [docs/FINDINGS.md](docs/FINDINGS.md) 第 13 节与 [docs/REASONING.md](docs/REASONING.md) 第 2b 节。
> 200+ / 120+ / 70+ 是**目标值**, 请勿当作实测。贡献实测数据是本仓库最需要的。

---

## 覆盖的环境

| 环境 | 使用方式 | 生效的手段 |
|---|---|---|
| **Linux + Steam(Proton)** | `./install.sh` | 画质预设 + dxvk.conf + ananicy + GameMode + DXVK HUD + **IntelCPU.cfg 线程数** |
| **Linux + 官网版(Proton)** | `./install.sh --path "<proton前缀>/drive_c/..."` | 同上 |
| **Windows + Steam** | `windows\apply-preset.ps1` | 画质配置(原生 D3D11); 线程数需手改 IntelCPU.cfg |
| **Windows + 官网版** | `windows\apply-preset.ps1` | 同上 |

---

## 给 AI 代理的入口

```bash
# 0. 先读思路(必读, 不要跳过)
cat docs/REASONING.md

# 1. 应用
./install.sh                    # 自动按(内存 x 有无独显)选预设

# 2. 重启 Steam 客户端(flatpak 的环境变量在客户端启动时注入)
# 3. 用 scripts/steam-restart.sh start 起游戏(不要直接 kill 内层进程)
scripts/steam-restart.sh start

# 4. 证据
python3 scripts/scenes.py timeline   # 当前处于哪个场景
python3 scripts/hudfps.py sample 12 # 抓 HUD 帧率(游戏窗口要前台)
python3 scripts/scenes.py gc         # 顿挫来源
python3 scripts/diagnose.sh          # 体检
scripts/audit-secrets.sh             # 提交前隐私自检
```

### 用 Craft Anything 做二进制取证(可选)

本项目的"他人特效为什么脚本改不了"等结论, 由 Craft Anything 生成**带证据链的报告**
(每条结论都有 evidence id, 可复核): `docs/CA-REPORT.md`.

Craft Anything 是个**工具**, 不绑定任何 AI。把 MiniMax 接进去:

    scripts/setup-craft-anything.sh start    # 起代理 + 注册后端 + 验证
    scripts/setup-craft-anything.sh status   # 看状态

细节与其它 AI 的接法见 `docs/AI-BACKENDS.md`.

Windows: 双击 `windows\apply-preset.cmd`, 或
`powershell -ExecutionPolicy Bypass -File windows\apply-preset.ps1`。

---

## 已解决/量化的

| 问题 | 根因 | 处置 |
|---|---|---|
| **启动闪退** | flatpak 沙箱内没有 NVIDIA 的 Vulkan ICD, 游戏被逼上 Intel 核显 -> `d3d11: graphics device removed` | 装与内核驱动**同版本**的 `org.freedesktop.Platform.GL.nvidia-*` 扩展 |
| **对局掉到 40 帧** | 游戏自带 `IntelCPU.cfg` 没有本机 CPU 型号 -> Unity 只开 3 个 Job Worker -> 渲染线程饿死 + GC 冻结变长 | **补上本机 CPU 型号**, Job Worker 3 -> 6, 实测 **43.7 -> 127.8 FPS** |
| **"来回读包"/顿挫** | 内存不足 -> 页被换出又换回 -> Unity 每次 GC 冻结 0.15~1.5 秒 | 降档 + zram(lz4) + `scripts/scenes.py gc` 盯预算 |
| **输入延迟** | 限速器让每帧晚半帧呈现(+5ms); CPU 降频; 混合显卡跨卡中转 | 延迟优先就不限帧 + CPU 满速 + 独显直连(建议项) |
| **Steam 界面长加载** | 客户端启动时搬 3.7GB 着色器缓存; 商店走直连 | 关 `EnableShaderBackgroundProcessing` + 用代理 |

---

## "其他玩家服装/武器特效"(影响最大的单项)

- 脚本可控: `m_visualEffectsQualityLevel=0`、`m_modelQualityLevel=0`、`m_PostProcessingLevel=0`、
  `characterAdditionalPhysics1/2=False`(**角色布料物理** —— 别人衣服的 CPU 开销直击点)
- **必须手做的一项**: 游戏菜单里的独立开关, 存在反作弊加密的 PlayerPrefs 里, 外部无法解析或伪造 ->
  **图像设置 -> 特效/其它 -> 关闭"他人(其他玩家)服装与武器特效"**

以上都是客户端渲染参数(游戏菜单里同样可调), 只改变本机看到的画面。

---

## 帧率可视化(始终开启)

`DXVK_HUD=1` 由 `install.sh` 写入 Steam flatpak 环境变量, 游戏内左上角常驻 FPS/帧时间/显存。
`scripts/hudfps.py` 抓它当证据。

> **注意**: DXVK HUD 用的是带描边的点阵字体, **tesseract OCR 实测 100% 失败**。
> `hudfps.py` 因此改为自动截图 + 切出 FPS 行 + **拼成一张对照图**, 由 AI 代理直接读图。

---

## 只能作为建议的三条(软件改不了)

1. **内存 32GB** —— 游戏工作集实测 10GB, 8GB 机器靠预设 + 关他人特效才可能够
2. **独显直连** —— BIOS -> Advanced -> ASUS Multiplexer -> Ultimate; Linux 下是
   `/sys/devices/platform/asus-nb-wmi/gpu_mux_mode`, **切换必须重启**
3. **插电玩** —— 电池供电时 NVIDIA 功耗上限从 80W 掉到 55W

---

## 文档

| 文件 | 内容 |
|---|---|
| **[docs/REASONING.md](docs/REASONING.md)** | **核心: 诊断思路 / 优化思路 / 踩坑 / 下一步** |
| **[docs/AI-BACKENDS.md](docs/AI-BACKENDS.md)** | **把 MiniMax(或任意 AI) 接入 Craft Anything 做二进制取证** |
| **[AGENTS.md](AGENTS.md)** | AI 代理操作手册(主文档) |
| [docs/FINDINGS.md](docs/FINDINGS.md) | 全部实测数据(按场景分类) |
| [docs/AI-CHECKLIST.md](docs/AI-CHECKLIST.md) | "看起来生效但实际无效"的坑 + 交付前三件事 |
| [docs/IN-GAME-MAPPING.md](docs/IN-GAME-MAPPING.md) | 游戏内菜单 <-> 配置字段逐项对照 + 72 字段全清单 |
| [docs/ENVIRONMENT.md](docs/ENVIRONMENT.md) | 本机 / 测试环境 / 工具与 AI 的关系 |

## 参与贡献

**PR 前请先读 [docs/REASONING.md](docs/REASONING.md)**, 它列出了:
- 已知的坑(避免重复踩)
- 明确的下一步方向(挑一个做)
- 提交前必须满足的检查项(尤其是: 帧率数字必须标注场景/人数/测量方式)

**最需要的是实测数据** —— 尤其 8GB 机器、排位/娱乐模式、长时间(数小时)一致性。

## 隐私

本仓库**不含任何令牌、密钥、密码或家目录绝对路径**。提交前可自检:
```bash
scripts/audit-secrets.sh
```
