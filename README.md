# 低配置永劫 AI 优化方案

> **把这个仓库丢给你的 AI, 让 AI 直接把你的老电脑救活。**
>
> 众所周知永劫的优化很差; 本项目致力于**哪怕是 8GB 的轻薄本, 也能稳定跑起来**。
> 代价是有画质损失 —— 但那总比打不了强。
>
> **"稳定运行"的定义**(不是帧率截图好看就算):
> - **不卡顿**: 帧时间不忽长忽短, 没有每几秒一次的顿挫
> - **不抽帧**: 不会周期性掉一帧、不会画面撕裂式跳动
> - **长时间一致**: 连开几小时, 手感和帧率与刚启动时一样(不掉帧、不越跑越卡)
> - 目标帧率: 16GB+独显 **200+**, 8GB+独显 **120+**, 8GB+纯核显 **70+**
>
> 这不是"改几个选项"的手工活, 所以**请让 AI 来做**: 把仓库链接交给你的 AI 代理,
> 它照着 [AGENTS.md](AGENTS.md) 执行即可。人类手动进游戏改画质, **反而会把优化覆盖掉**。

## 目标档位与实测预期

| 预设 | 目标配置 | 目标帧率 | 输出 | 内部渲染 | 画质档非 0 项 |
|---|---|---|---|---|---|
| `dgpu-16g` | 16GB + 独显 | **稳定 200+** | 1920×1080 | 1440×810 | 9 |
| `dgpu-8g` | 8GB + 独显 | **稳定 120+** | 1920×1080 | 1280×720 | 6 |
| `igpu-8g` | 8GB + 纯核显 | **稳定 70+** | 1280×720 | 960×540 | **0** |

帧率是**目标**, 不是保证: 取决于你的具体显卡与散热, 以及游戏里"其他玩家特效"是否已关闭(见下)。

## 覆盖的环境

| 环境 | 使用方式 | 生效的手段 |
|---|---|---|
| **Linux + Steam(Proton)** | `./install.sh` | 游戏画质配置 + `dxvk.conf` + ananicy 调度 + GameMode + DXVK 帧率 HUD |
| **Linux + 官网版(Proton 跑 Windows 版)** | `./install.sh --path "<proton前缀>/drive_c/..."` | 同上(dxvk.conf 依然生效, DXVK 负责 DX11) |
| **Windows + Steam** | `windows\apply-preset.ps1` | 游戏画质配置(原生 D3D11, 无 dxvk.conf); 独显侧用 NVIDIA 控制面板 |
| **Windows + 官网版** | `windows\apply-preset.ps1` | 同上(脚本自动搜 Steam 注册表与 Netease/WeGame 目录) |

## 给 AI 代理的 30 秒入口

```bash
cat AGENTS.md                          # 1. 先读操作手册
./install.sh                           # 2. 自动按(内存 x 有无独显)选预设并下发
# 3. 重启 Steam 客户端, 再用 scripts/steam-restart.sh start 起游戏
scripts/diagnose.sh                    # 4. 体检
scripts/fps-shot.sh                    # 5. 取帧率证据(HUD 截图)
grep -o '{"preset".*}' "<游戏目录>/NarakaBladepoint_Data/QualitySettingsData.txt" | tail -1   # 6. 核对生效值
```

Windows: 双击 `windows\apply-preset.cmd`, 或
`powershell -ExecutionPolicy Bypass -File windows\apply-preset.ps1`。

## 已经解决/量化的(全部为实测数据)

| 问题 | 根因 | 处置 |
|---|---|---|
| **启动闪退** | flatpak 沙箱内没有 NVIDIA 的 Vulkan ICD, 游戏被逼上 Intel 核显, 加载 3D 场景时 GPU 挂起 → `d3d11: graphics device removed` | 装与内核驱动**同版本**的 `org.freedesktop.Platform.GL.nvidia-*` 扩展 |
| **帧率飘忽** | 最高画质档在 80W 移动卡上跑不满; 帧率上限让 GPU 空转(45% 占用 / 40W) | 画质降档 + 按"内存 × 有无独显"选预设 |
| **输入延迟** | 限速器让每帧晚半帧呈现(+5ms); CPU 降频; 混合显卡跨卡中转 | 延迟优先就不限帧(需恒定帧时间才锁) + CPU 满速 + 独显直连(建议项) |
| **"来回读包"** | 内存不足 → 页被换出又换回 → UE 每次 GC 冻结 0.15~1.5 秒 | 降档 + zram(zstd) + `scripts/memwatch.sh` 盯预算 |
| **Steam 界面长加载** | 客户端启动时搬 3.7GB 着色器缓存; 商店走直连 | 关 `EnableShaderBackgroundProcessing` + 用代理 |

## "其他玩家服装/武器特效"(影响最大的单项)

- 脚本可控: `m_visualEffectsQualityLevel=0`、`m_modelQualityLevel=0`、`m_PostProcessingLevel=0`、
  `characterAdditionalPhysics1/2=False`(**角色布料物理**, 别人衣服的 CPU 开销直击点)
- **必须手做的一项**: 游戏菜单里的独立开关, 存在反作弊加密的 PlayerPrefs 里, 外部无法解析或伪造 →
  **图像设置 → 特效/其它 → 关闭"他人(其他玩家)服装与武器特效"**

以上都是客户端渲染参数(游戏菜单里同样可调), 只改变本机看到的画面。

## 帧率可视化(始终开启)

`DXVK_HUD=1` 由 `install.sh` 始终写入 Steam flatpak 环境变量, 游戏内左上角常驻 FPS/帧时间/显存。
`scripts/fps-shot.sh` 把它截下来当证据。flatpak 里 MangoHud 的库不可见, 所以用 DXVK 自带 HUD。

## 只能作为建议的三条(软件改不了)

1. **内存 32GB** —— 游戏工作集实测 10GB(开局 4.3 → 20 分钟 10.4), 8GB 机器靠预设 + 关他人特效才可能够
2. **独显直连** —— BIOS → Advanced → ASUS Multiplexer → Ultimate; Linux 下是
   `/sys/devices/platform/asus-nb-wmi/gpu_mux_mode`, **切换必须重启**
3. **插电玩** —— 电池供电时 NVIDIA 功耗上限从 80W 掉到 55W, 帧率明显下滑

## 文档

| 文件 | 内容 |
|---|---|
| **[AGENTS.md](AGENTS.md)** | **AI 代理操作手册(主文档)** |
| [docs/ENVIRONMENT.md](docs/ENVIRONMENT.md) | 本机 / 测试环境 / 工具与 AI 的关系 |
| [docs/IN-GAME-MAPPING.md](docs/IN-GAME-MAPPING.md) | 游戏内菜单 ↔ 配置字段逐项对照 + 72 字段全清单 |
| [docs/AI-CHECKLIST.md](docs/AI-CHECKLIST.md) | 12 条"看起来生效但实际无效"的坑 + 交付前三件事 |
| [docs/FINDINGS.md](docs/FINDINGS.md) | 全部实测数据、设置存储结构、踩坑清单 |

## 隐私

本仓库**不含任何令牌、密钥、密码或家目录绝对路径**。提交前可自检:
```bash
scripts/audit-secrets.sh
```
