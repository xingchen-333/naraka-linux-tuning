# AGENTS.md — 给 AI 代理的操作手册

> **这个仓库是给 AI 代理读的。** 人类用户请把仓库链接交给自己的 AI 代理,
> 由代理照着本文件执行。**请不要自己手动去游戏里改画质**, 见下面第 0 条。

> **开工前必读**: [`docs/REASONING.md`](docs/REASONING.md)。
> 那里是**思路**(怎么诊断、为什么这么改、踩过什么坑), 本文件只是**命令清单**。
> 只看命令不看思路, 你会重新走一遍本项目已经走过的弯路。

---

## 0. 禁止手动调整游戏内画质(最重要)

游戏会把你在菜单里改的设置**写回** `NarakaBladepoint_Data/QualitySettingsData.txt`,
覆盖掉本仓库预设写入的值, 导致调优结果变成"半套预设 + 半套手动值"的混合状态,
通常比纯预设**更差**。
**结论: 任何画质改动都只能通过本仓库的 `install.sh` + 预设文件完成。**

代理在接到"帮我优化永劫"这类需求时, 应当:
1. 先读 `docs/REASONING.md` 与 `docs/FINDINGS.md`
2. 选预设(`presets/*.json`)—— 按**目标机器的内存**选, 不要按当前机器选
3. `./install.sh --preset <名字>`
4. **重启 Steam 客户端**, 再用 `scripts/steam-restart.sh start` 起游戏
5. 用 `python3 scripts/scenes.py timeline` 确认场景, 用
   `python3 scripts/hudfps.py sample 12` 取真实帧率证据
6. 需要写报告时用 `scripts/audit-secrets.sh` 自检后再提交

---

## 1. 目标

| 目标 | 指标 |
|---|---|
| 不闪退 | 游戏日志无 `device removed`, 且渲染器是 NVIDIA 而不是 Intel |
| 帧率稳定 | **对局场景内** HUD 读数波动 <= ±10% |
| 不顿挫 | Unity GC 冻结次数少, 单次冻结 < 200ms |
| 延迟低 | 不用限速器(每帧多等半帧 ~5ms), 垂直同步关闭 |
| 线程用满 | `Player.log` 里 `numJobWorkerThreads` >= 性能核数 + 2 |

---

## 2. 目标档位

| 预设 | 目标配置 | 目标帧率 | 输出 | 内部渲染 | 画质档非 0 项 | 帧率上限 |
|---|---|---|---|---|---|---|
| `dgpu-16g` | 16GB 内存 + 独显 | **200+ FPS** (目标) | 1920x1080 | 1440x810 | 9 | 不限 |
| `dgpu-8g` | 8GB 内存 + 独显 | **120+ FPS** (目标) | 1920x1080 | 1280x720 | 6 | 不限 |
| `igpu-8g` | 8GB 内存 + 纯核显 | **70+ FPS** (目标) | 1280x720 | 960x540 | **0** | 90 |

代理按目标机器选: 有独显且内存>=16GB -> `dgpu-16g`; 有独显且内存<16GB -> `dgpu-8g`; 无独显 -> `igpu-8g`。
(`install.sh` 会自动判定, 也可 `--preset` 手动指定。)

> **目标 != 实测**。目前只有 `dgpu-16g` 在map_id 4900006 对局有实机数据(127.8 FPS)。
> 其余全部是推演。见 `docs/FINDINGS.md` 第 0 / 11 节。

---

## 2b. 覆盖的环境

| 环境 | 命令 | 生效手段 |
|---|---|---|
| Linux + Steam(Proton) | `./install.sh` | 画质 + dxvk.conf + ananicy + GameMode + DXVK HUD + IntelCPU.cfg |
| Linux + 官网版(Proton) | `./install.sh --path "<proton前缀>/drive_c/..."` | 同上 |
| Windows + Steam | `windows\apply-preset.ps1` | 画质(原生 D3D11) + 手改 IntelCPU.cfg |
| Windows + 官网版 | `windows\apply-preset.ps1` | 同上 |

---

## 3. 执行步骤

```bash
./install.sh --preset dgpu-16g        # 应用(自动备份到 compatdata/1203220/tuning-backup-*)
scripts/diagnose.sh                   # 体检: 显卡归属/供电/内存/GC 停顿
python3 scripts/scenes.py timeline    # 当前场景
python3 scripts/hudfps.py sample 12   # HUD 帧率证据(游戏窗口必须前台)
python3 scripts/scenes.py gc          # 顿挫统计
scripts/audit-secrets.sh              # 提交前隐私自检
./install.sh --uninstall              # 回滚
```

**必须重启 Steam 客户端**(flatpak 的总线权限与环境变量在客户端启动时注入)。
启动/关闭游戏必须走 `scripts/steam-restart.sh`, 不要直接 kill 内层进程(会留下启动器残留,
Steam 报 `AppError_16` 拒绝再次启动)。

**`NARAKA_CPU_CAP=1 ./install.sh`** 可选: 锁 CPU 3.6GHz 消除 core 级降频抖动(单核 -14%)。

---

## 3b. 收到"很卡"的反馈时: 按分诊表查, 不要凭直觉调画质

完整分诊表在 [`docs/REASONING.md`](docs/REASONING.md) 第 2b 节, 核心速查:

| 观测 | 指向 | 处置 |
|---|---|---|
| 用户态低 + 系统态高 | 在等 IO / 等解压 | 查内存缺口, 压工作集 |
| si/so 高 + bi 高 | 换页风暴 | 压内存 / zram 换 lz4 |
| GPU 占用 < 60% | 不是显卡瓶颈 | 查 CPU 主线程 / 内存 |
| GPU 占用 ~100% | 真是画面 | 降分辨率 / 降画质 |
| 事件间隔规整(如恰好 1 秒) | 周期性系统行为 | 先证伪已知嫌疑 |

**已实测的真实案例**(用户反馈"每秒卡一次"): 根因是**内存不足导致换页风暴**,
不是画质。判定依据是 `vmstat` 的 si/bi 高 + `/proc/stat` 的 system% 低
(=在等解压), 最后内核 OOM 通知确认。
处置: 新增 `dgpu-16g-tight` 预设(压画质换内存) + zram 换 lz4。

---

## 3c. 内存削减: 已到边界, **不要重新调查**

> 这一节是给后续 AI 代理的**止损点**。内存削减已经被系统调查过一遍,
> 结论是**外部可写配置已压到极限**。请不要重复这些弯路。
> 完整证据链: [docs/FINDINGS.md](docs/FINDINGS.md) 第 13.11~13.18 节。

### 内存构成(实测, 解剖进程得到)

```
进程 RSS 8.4 GB
├── 匿名内存 8152 MB (96.6%)  <- Unity 运行时对象(42 万个), 外部配置动不了
├── 文件映射  219 MB (2.5%)
└── 共享内存   47 MB (0.5%)
GPU 显存 2716 MB (独立, 不占系统内存)
```

**96.6% 是 Unity 运行时对象**(纹理/网格/材质/动画/预制体),
由**关卡/角色/资源本身**决定, 不是配置项能控制的。

### 已实测排除的手段(不要再试)

| 手段 | 实测结果 | 判定 |
|---|---|---|
| 画质 12 项全 0 | 内存仍 8.2 GB | **已到极限** |
| 降分辨率 | 渲染目标总共才 38 MB, 只省 17~27 MB | 无效 |
| 删非中文语音(1.8 GB) | 游戏根本不读(atime 停在安装时) | 无效 |
| 改 `performance.json` 的 score | 游戏根本不读 | 无效 |
| `gc-max-time-slice` 3->15 | 增量 GC 未生效(MarkObjects 531ms >> 3ms) | **空转** |
| `disableDefragmentation` / `enableMemAlloc` | 日志不打印其值 | 盲改 |

### `boot.config`: 唯一还没被充分利用的配置点

`<游戏目录>/NarakaBladepoint_Data/boot.config` 是**明文可改**的引擎配置,
此前所有内存分析都漏了它。但 31 个键里**只有 3 个被证实读取**
(判定方法: 游戏日志是否打印其值):

| 键 | 收益 |
|---|---|
| `customized-thread-max=8` | Job Worker 上限(已用) |
| `compresscachesize=10485760` | 极小(本来就 10 MB) |
| `FileCacherPrefetch=1` | 几十 MB |

**其余 28 个键日志不打印 -> 改了无法验证, 不要动。**

### 结论与真正有效的方向

在**不改游戏二进制**的前提下, 外部可写配置已压到极限。剩余差距只能靠:

1. **加内存**(硬件)
2. **关桌面端后台**(electron 1.1 GB + plasmashell 0.5 GB + kwin 0.3 GB = 约 2.3 GB)
   —— 有效, 但**不属于游戏优化**
3. **接受换页**(配合 zram lz4, 把抖动降到最低)

> **判定方法(给后续代理)**: 判断一个配置文件是否生效, 看
> **游戏日志是否打印它的值** / **atime 是否更新**, 不能凭文件名猜。
> `performance.json` 名字最像性能配置, 却是唯一完全没被读的。

---

## 4. 配置字段 <-> 游戏内菜单对应表

改完必须核对游戏实际生效的值。游戏在日志里会打印:
```bash
grep -o '{"preset".*}' "<prefix>/pfx/drive_c/users/steamuser/AppData/LocalLow/24Entertainment/Naraka/Player.log" | tail -1
grep -o 'numJobWorkerThreads:[0-9]*' "<同上路径>" | head -1
```

| 游戏内菜单项 | 配置字段 | dgpu-16g | igpu-8g |
|---|---|---|---|
| 图形API | (DX11 -> DXVK) | DirectX11 | DirectX11 |
| 渲染比例 | `renderScale` | 0.75 | 0.75 |
| 分辨率 | `resolutionWidth/Height` | 1920x1080 | 1280x720 |
| 帧率上限 | `frameRateLimit` | -1 (无限制) | 90 |
| 垂直同步 | `vSyncCount` | 0 (关闭) | 0 |
| 抗锯齿算法 | `aaMode` / `m_AALevel` | 2 / 1 | 0 / 0 |
| 运动模糊 | `motionBlurEnabled` | false | false |
| 图像增强 | `upSamplingType` | 1 (NVIDIA DLSS) | 1 |
| NVIDIA DLSS | `dlssMode` | -2 (自动) | -2 |
| NVIDIA Reflex | `reflexMode` | 0 (关闭) | 0 |
| 画面质量->整体 | `preset` | -1 (自定义) | -1 (自定义) |
| ->特效质量 | `m_visualEffectsQualityLevel` | 0 | 0 |
| ->模型质量 | `m_modelQualityLevel` | 1 | 0 |
| ->阴影质量 | `m_shadowQualityLevel` | 1 | 0 |
| ->SSR | `m_SSRLevel` | 1 | 0 |
| ->云 | `m_cloudQualityLevel` | 1 | 0 |
| ->AO | `m_aoLevel` | 1 | 0 |
| ->贴图质量 | `m_textureQualityLevel` | 1 | 0 |
| ->后处理 | `m_PostProcessingLevel` | 1 | 0 |
| ->体积光 | `m_volumetricLightLevel` | 0 | 0 |
| ->光照 | `m_LightingQualityLevel` | 0 | 0 |
| ->抗锯齿 | `m_AALevel` | 1 | 0 |
| ->细分 | `m_tessellationQualityLevel` | 1 | 0 |
| 画面风格 | `styleMode` | 0 (默认) | 0 |
| HDR Display | `mHDRMode` | 0 (关闭) | 0 |
| 画面模式 | `fullScreenMode` | 0 (全屏) | 0 |

**注意**: 游戏在启动时可能对部分字段做归一化(例如 `preset`、`renderScale`、`upSamplingType`、`frameRateLimit`)。
所以**以游戏日志里打印的生效值为准**, 与表不符时以日志为准再调整预设。

---

## 5. "其他玩家服装/武器特效"

这是对**帧率和内存影响最大的单项**: 屏幕上每个角色的布料与武器粒子都在跑。

- 本仓库能做的: `m_visualEffectsQualityLevel=0`、`m_modelQualityLevel=0`、`m_PostProcessingLevel=0`
  —— 走的是游戏自己同一套渲染管线, 等于把他人特效一起降级。
- **必须手做的一项**: 游戏菜单里的"其他玩家服装/武器特效"独立开关。
  它保存在反作弊加密的 PlayerPrefs(`HKCU\Software\24Entertainment\Naraka` 的 `QualitySettingLv_steam`
  是 base64 包着的加密二进制, 外部无法解析或伪造), 所以脚本改不了。
  路径: **图像设置 -> 特效/其它 -> 关闭"他人(其他玩家)服装与武器特效"**。
  代理应提示用户点这一项, 不要尝试绕过。

以上都是**客户端渲染参数**(游戏菜单里同样可调), 只改变本机看到的画面, 不涉及玩法逻辑、网络协议或对局数据。

---

## 6. Unity Job Worker 线程数(收益最大的一处改动)

游戏日志第一行会告诉你它用了几个工作线程:

```
CPU vendor is [GenuineIntel], brand is [13th Gen Intel(R) Core(TM) i5-13500H],
Hybrid is 1, customized-thread-max is 8, Set the numJobWorkerThreads:3
```

**如果这个数字 <= 4, 你的机器一定在浪费 CPU。** 原因是游戏自带的
`NarakaBladepoint_Data/StreamingAssets/IntelCPU.cfg` 是"CPU型号 -> 推荐线程数"的表,
**表里没有你的 CPU 型号**。

```bash
# 查自己的 CPU 型号(必须与游戏表里的字符串完全一致)
sed -n 's/^model name[[:space:]]*:[[:space:]]*//p' /proc/cpuinfo | head -1

# 加进表里(值 = 性能核数 + 2)
echo '13th Gen Intel(R) Core(TM) i5-13500H, 6' >>   "<游戏目录>/NarakaBladepoint_Data/StreamingAssets/IntelCPU.cfg"

# 重启游戏后核对
grep -o 'numJobWorkerThreads:[0-9]*' "<prefix>/pfx/.../Player.log" | head -1
```

`install.sh` 已自动完成这一步。实测: 3 -> 6, 对局帧率 43.7 -> 127.8。

> **不要给太多**: E 核算这类任务比 P 核慢, 给太多反而抢性能核的活。

---

## 7. 帧率可视化与取证

`DXVK_HUD=1` 由 `install.sh` 写入 Steam flatpak 的环境变量,
游戏内左上角常驻 FPS/帧时间/显存。

```bash
python3 scripts/hudfps.py sample 12     # 抓 12 张, 拼成一张对照图
# -> /tmp/naraka_hud_montage.png   请由 AI 代理直接读这张图
```

**不要用 tesseract OCR 读它** —— DXVK HUD 的描边点阵字体实测 100% 识别失败。

---

## 7b. 二进制取证(可选): Craft Anything + MiniMax

需要回答"某个开关能不能脚本化"这类问题时, 用 Craft Anything 做**带证据链**的分析,
不要只靠 grep 猜。

    scripts/setup-craft-anything.sh start              # 把 MiniMax 接进去
    craft-anything-cli --deep triage "<游戏目录>"
    craft-anything-cli --deep game-unity-code-names-show \\
      --path "<global-metadata.dat>" --view types
    craft-anything-cli --project p.cany report --output-format md

**已知结论**(`docs/CA-REPORT.md`, 6 条发现 / 8 条证据):
两份 IL2CPP 元数据都被加密(熵值 7.997, magic 0x57caecdb / 0x57f6faeb,
不是 Unity 的 0xfab11baf), 所以**任何"他人特效"键名都读不出来** ->
那一项只能手点。画质配置 `QualitySettingsData.txt` 是明文 JSON(72 字段), 可脚本化。

接法与坑: `docs/AI-BACKENDS.md`.

---

## 8. 已知的硬限制(软件改不了, 只能建议)

1. **内存**: 游戏工作集实测 10GB(开局 4.3 -> 20 分钟 10.4), Unity 每次 GC 停顿 0.15~1.5 秒。
   8GB 机器无解, 16GB 勉强, 32GB 才稳。
2. **独显直连**: 内屏挂核显时每帧经 CPU 中转, 延迟多 1~3ms。
   ASUS TUF F15: BIOS -> Advanced -> ASUS Multiplexer -> Ultimate; Linux 下是
   `/sys/devices/platform/asus-nb-wmi/gpu_mux_mode`, **切换必须重启**。
3. **插电**: 电池供电时 NVIDIA 功耗上限从 80W 掉到 **55W**, 帧率明显下滑。

---

## 9. 参考资料

- [`docs/REASONING.md`](docs/REASONING.md) —— **核心思路文档, 必读**
- `docs/FINDINGS.md` —— 全部实测数据(按场景分类)
- `docs/ENVIRONMENT.md` —— 本机/测试环境/主力AI
- `docs/IN-GAME-MAPPING.md` —— 游戏内菜单逐项对照
- `docs/AI-CHECKLIST.md` —— 坑列表 + 交付前三件事

## 10. 额外可脚本关闭的"纯开销"项

`l22SystemQualitySetting` 里还有一批**没有画质损失、只是纯开销**的开关, 三个预设都已关闭:

```
characterAdditionalPhysics1/2 = False   # 角色布料/挂件物理 -> 直接砍掉"别人衣服"的 CPU 开销
lxFsr3Mode = 0, lxFsr2Mode = 0          # FSR3/FSR2(核显上极贵)
enableDlssNR = False(igpu-8g)          # DLSS 锐化
enableDlssRR = False                     # DLSS 光追重建
enableFMLD = False
antiLag2Enabled = False                 # Anti-Lag 2 会加延迟
xellMode = 0, nisQuality = 0
raytracing* = False, motionBlurEnabled = False
```

代理在追求"极限削弱"时, 先确认这批项已经是 False/0, 再去动 12 项画质档。

游戏配置一共 **72 个字段**(12 个画质档 + 60 个系统设置), 完整清单见
`docs/IN-GAME-MAPPING.md`。
