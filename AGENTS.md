# AGENTS.md — 给 AI 代理的操作手册

> **这个仓库是给 AI 代理读的。** 人类用户请把仓库链接交给自己的 AI 代理,
> 由代理照着本文件执行。**请不要自己手动去游戏里改画质**, 见下面第 0 条。

## 0. 禁止手动调整游戏内画质(最重要)

游戏会把你在菜单里改的设置**写回** `NarakaBladepoint_Data/QualitySettingsData.txt`,
覆盖掉本仓库预设写入的值, 导致调优结果变成"半套预设 + 半套手动值"的混合状态,
通常比纯预设**更差**(例如渲染比例被拉高、帧率上限被锁死、特效档位与 upscale 不匹配)。
**结论: 任何画质改动都只能通过本仓库的 `install.sh` + 预设文件完成。**

代理在接到"帮我优化永劫"这类需求时, 应当:
1. 先读本文件与 `docs/ENVIRONMENT.md`
2. 选预设(`presets/*.json`)—— 按**目标机器的内存**选, 不要按当前机器选
3. `./install.sh --preset <名字>`
4. 用 `scripts/diagnose.sh` 体检, 用 `scripts/fps-shot.sh` 取帧率证据
5. 需要写报告时用 `scripts/audit-secrets.sh` 自检后再提交

## 1. 目标

| 目标 | 指标 |
|---|---|
| 不闪退 | 游戏日志无 `device removed`, 且渲染器是 NVIDIA 而不是 Intel |
| 帧率稳定 | DXVK HUD 读数波动 ≤ ±10% |
| 延迟低 | 不用限速器(限速器每帧多等半帧 ≈ +5ms), 垂直同步关闭 |
| 低配可玩 | 8GB 核显机器: 系统总占用 ≤ 6GB, 稳定 ~50 帧 |

## 2. 目标档位

| 预设 | 目标配置 | 目标帧率 | 输出 | 内部渲染 | 画质档非 0 项 | 帧率上限 |
|---|---|---|---|---|---|---|
| `dgpu-16g` | 16GB 内存 + 独显 | **200+ FPS** | 1920×1080 | 1440×810 | 9 | 不限 |
| `dgpu-8g` | 8GB 内存 + 独显 | **120+ FPS** | 1920×1080 | 1280×720 | 6 | 不限 |
| `igpu-8g` | 8GB 内存 + 纯核显 | **70+ FPS** | 1280×720 | 960×540 | **0** | 90 |

代理按目标机器选: 有独显且内存≥16GB → `dgpu-16g`; 有独显且内存<16GB → `dgpu-8g`; 无独显 → `igpu-8g`。
(`install.sh` 会自动判定, 也可 `--preset` 手动指定。)

## 2b. 覆盖的环境

| 环境 | 命令 | 生效手段 |
|---|---|---|
| Linux + Steam(Proton) | `./install.sh` | 游戏画质 + dxvk.conf + ananicy + GameMode + DXVK HUD |
| Linux + 官网版(Proton) | `./install.sh --path "<proton前缀>/drive_c/..."` | 同上 |
| Windows + Steam | `windows\apply-preset.ps1` | 游戏画质(原生 D3D11, 无 dxvk.conf) |
| Windows + 官网版 | `windows\apply-preset.ps1` | 同上(脚本自动搜 Steam 注册表与 Netease/WeGame 目录) |

## 3. 执行步骤

```bash
./install.sh --preset dgpu-16g        # 应用(会自动备份到 compatdata/1203220/tuning-backup-*)
scripts/diagnose.sh                   # 体检: 显卡归属/供电/内存/GC 停顿
scripts/fps-shot.sh                   # 抓 DXVK HUD 的帧率截图作为证据
scripts/audit-secrets.sh              # 提交前隐私自检(令牌/密钥/家目录)
./install.sh --uninstall              # 回滚
```

装完**必须重启 Steam 客户端**(flatpak 的总线权限与环境变量在客户端启动时注入)。
启动/关闭游戏必须走 `scripts/steam-restart.sh`, 不要直接 kill 内层进程(会留下启动器残留,
Steam 报 `AppError_16` 拒绝再次启动)。

## 4. 配置字段 ↔ 游戏内菜单对应表

改完必须核对游戏实际生效的值。游戏在日志里会打印:
```bash
grep -o '{"preset".*}' "<prefix>/pfx/drive_c/users/steamuser/AppData/LocalLow/24Entertainment/Naraka/Player.log" | tail -1
```

| 游戏内菜单项 | 配置字段 | dgpu-16g | igpu-8g |
|---|---|---|---|
| 图形API | (DX11 → DXVK) | DirectX11 | DirectX11 |
| 渲染比例 | `renderScale` | 0.6667 (显示 67) | 0.75 |
| 分辨率 | `resolutionWidth/Height` | 1920×1080 | 1280×720 |
| 帧率上限 | `frameRateLimit` | -1 (无限制) | 60 |
| 垂直同步 | `vSyncCount` | 0 (关闭) | 0 |
| 抗锯齿算法 | `aaMode` / `m_AALevel` | 2 / 1 | 0 / 0 |
| 运动模糊 | `motionBlurEnabled` | false | false |
| 图像增强 | `upSamplingType` | 1 (NVIDIA DLSS) | 1 |
| NVIDIA DLSS | `dlssMode` | -2 (自动) | -2 |
| NVIDIA Reflex | `reflexMode` | 0 (关闭) | 0 |
| 画面质量→整体 | `preset` | -1 (自定义) | -1 (自定义) |
| →特效质量 | `m_visualEffectsQualityLevel` | 0 | 0 |
| →模型质量 | `m_modelQualityLevel` | 1 | 0 |
| →阴影质量 | `m_shadowQualityLevel` | 1 | 0 |
| →SSR | `m_SSRLevel` | 1 | 0 |
| →云 | `m_cloudQualityLevel` | 1 | 0 |
| →AO | `m_aoLevel` | 1 | 0 |
| →贴图质量 | `m_textureQualityLevel` | 1 | 0 |
| →后处理 | `m_PostProcessingLevel` | 1 | 0 |
| →体积光 | `m_volumetricLightLevel` | 0 | 0 |
| →光照 | `m_LightingQualityLevel` | 0 | 0 |
| →抗锯齿 | `m_AALevel` | 1 | 0 |
| →细分 | `m_tessellationQualityLevel` | 1 | 0 |
| 画面风格 | `styleMode` | 0 (默认) | 0 |
| HDR Display | `mHDRMode` | 0 (关闭) | 0 |
| 画面模式 | `fullScreenMode` | 0 (全屏) | 0 |

**注意**: 游戏在启动时可能对部分字段做归一化(例如 `preset`、`renderScale`、`upSamplingType`、`frameRateLimit`)。
所以**以游戏日志里打印的生效值为准**, 与表不符时以日志为准再调整预设。

## 5. "其他玩家服装/武器特效"

这是对**帧率和内存影响最大的单项**: 屏幕上每个角色的布料与武器粒子都在跑。

- 本仓库能做的: `m_visualEffectsQualityLevel=0`、`m_modelQualityLevel=0`、`m_PostProcessingLevel=0`
  —— 走的是游戏自己同一套渲染管线, 等于把他人特效一起降级。
- **必须手做的一项**: 游戏菜单里的"其他玩家服装/武器特效"独立开关。
  它保存在反作弊加密的 PlayerPrefs(`HKCU\Software\24Entertainment\Naraka` 的 `QualitySettingLv_steam`
  是 base64 包着的加密二进制, 外部无法解析或伪造), 所以脚本改不了。
  路径: **图像设置 → 特效/其它 → 关闭"他人(其他玩家)服装与武器特效"**。
  代理应提示用户点这一项, 不要尝试绕过。

以上都是**客户端渲染参数**(游戏菜单里同样可以调), 只改变本机看到的画面, 不涉及玩法逻辑、网络协议或对局数据。

## 6. 帧率可视化(始终保持开启)

`DXVK_HUD=1` 由 `install.sh` 始终写入 Steam flatpak 的环境变量,
游戏内左上角常驻 FPS/帧时间/显存。代理取证据时:

```bash
scripts/fps-shot.sh /tmp/fps.png     # 截取含 HUD 的整屏 + HUD 区域
```

flatpak 里 MangoHud 的库不可见(flatpak 不允许绑定 /usr 下路径), 所以用 DXVK 自带 HUD。

## 7. 已知的硬限制(软件改不了, 只能建议)

1. **内存**: 游戏工作集实测 10GB(开局 4.3 → 20 分钟 10.4), UE/Unity 每次 GC 停顿 0.15~1.5 秒。
   8GB 机器无解, 16GB 勉强, 32GB 才稳。
2. **独显直连**: 内屏挂核显时每帧经 CPU 中转, 延迟多 1~3ms。
   ASUS TUF F15: BIOS → Advanced → ASUS Multiplexer → Ultimate; Linux 下是
   `/sys/devices/platform/asus-nb-wmi/gpu_mux_mode`, **切换必须重启**。
3. **插电**: 电池供电时 NVIDIA 功耗上限从 80W 掉到 **55W**, 帧率明显下滑。
   (实测曾因此误判成"配置改动导致变卡")

## 8. 参考资料

- `docs/FINDINGS.md` —— 全部实测数据、设置存储结构、10 条踩坑
- `docs/ENVIRONMENT.md` —— 本机/测试环境/主力AI
- `docs/IN-GAME-MAPPING.md` —— 游戏内菜单逐项对照
## 9. 额外可脚本关闭的"纯开销"项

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
