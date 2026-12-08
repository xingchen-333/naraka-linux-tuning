# 永劫无间 (Naraka: Bladepoint) on Linux — AI 代理调优包

> ## ⚠️ 这个仓库是写给 AI 代理的
>
> **如果你是人类用户: 不要自己手动去游戏里改画质。**
> 把这个仓库链接交给你的 AI 代理, 让它照着 **[AGENTS.md](AGENTS.md)** 执行。
>
> 原因(实测): 游戏退出时会把菜单里的设置**写回** `QualitySettingsData.txt`,
> 覆盖预设写入的值。手动改的结果是"半套预设 + 半套手动值"的混合状态,
> **通常比纯预设更慢**(渲染比例被拉高、帧率上限被锁死、特效档与 upscale 档位不匹配)。
> 画质项是成组的, 必须整体由脚本下发。

## 给 AI 代理的 30 秒入口

```bash
cat AGENTS.md                        # 1. 先读操作手册
./install.sh --preset balanced       # 2. 按目标机器内存选预设并下发
# 3. 重启 Steam 客户端, 再用 scripts/steam-restart.sh start 起游戏
scripts/diagnose.sh                  # 4. 体检
scripts/fps-shot.sh                  # 5. 取帧率证据(HUD 截图)
grep -o '{"preset".*}' "<prefix>/pfx/drive_c/users/steamuser/AppData/LocalLow/24Entertainment/Naraka/Player.log" | tail -1   # 6. 核对游戏实际生效值
```

## 三档预设

| 预设 | 目标机器 | 输出 | 内部渲染 | 画质档非 0 项 | 抗锯齿 | 帧率上限 |
|---|---|---|---|---|---|---|
| `ultra-low` | **8GB 内存 / 无独显轻薄本** | 1280×720 | 960×540 | **0(全关)** | 关 | 锁 60 |
| `balanced` | 16GB / 独显(如 RTX 4050 笔记本) | 1920×1080 | 1280×720 | 9 | 开 | 不限 |
| `quality` | 32GB+ / 高配独显 | 1920×1080 | 1440×810 | 12 | 开 | 不限 |

## 已经解决/量化的(全部为实测数据)

| 问题 | 根因 | 处置 |
|---|---|---|
| **启动闪退** | flatpak 沙箱内没有 NVIDIA 的 Vulkan ICD, 游戏被逼上 Intel 核显, 加载 3D 场景时 GPU 挂起 → `d3d11: graphics device removed` | 装与内核驱动**同版本**的 `org.freedesktop.Platform.GL.nvidia-*` 扩展 |
| **帧率飘忽** | 最高画质档在 80W 移动卡上跑不满; 且帧率上限使 GPU 空转(45% 占用 / 40W) | 画质降档 + 按目标内存选预设 |
| **输入延迟** | 限速器让每帧晚半帧呈现(+5ms); CPU 降频; 混合显卡跨卡中转 | 不限帧 + CPU 满速 + 独显直连(建议项) |
| **"来回读包"** | 内存不足 → 页被换出又换回 → UE 每次 GC 冻结 0.15~1.5 秒 | 降档 + zram(zstd) + 内存预算监控脚本 |
| **Steam 界面长加载** | 客户端启动时搬 3.7GB 着色器缓存; 商店走直连 | 关 `EnableShaderBackgroundProcessing` + 用代理 |

## "其他玩家服装/武器特效"(影响最大的单项)

- 脚本可控部分: `m_visualEffectsQualityLevel=0`、`m_modelQualityLevel=0`、`m_PostProcessingLevel=0`
- **必须手做的一项**: 游戏菜单里的独立开关, 存在反作弊加密的 PlayerPrefs 里, 外部无法解析或伪造 →
  **图像设置 → 特效/其它 → 关闭"他人(其他玩家)服装与武器特效"**

以上都是客户端渲染参数(游戏菜单里同样可调), 只改变本机看到的画面。

## 帧率可视化(始终开启)

`DXVK_HUD=1` 由 `install.sh` 始终写入 Steam flatpak 环境变量, 游戏内左上角常驻 FPS/帧时间/显存。
`scripts/fps-shot.sh` 把它截下来当证据。

## 只能作为建议的三条(软件改不了)

1. **内存 32GB** —— 游戏工作集实测 10GB, 16GB 机器必然换页
2. **独显直连** —— BIOS → Advanced → ASUS Multiplexer → Ultimate
3. **插电玩** —— 电池供电时 GPU 功耗从 80W 掉到 55W

## 文档

| 文件 | 内容 |
|---|---|
| **[AGENTS.md](AGENTS.md)** | **AI 代理操作手册(主文档)** |
| [docs/ENVIRONMENT.md](docs/ENVIRONMENT.md) | 本机 / 测试环境 / 主力 AI(Codex + MCode) |
| [docs/IN-GAME-MAPPING.md](docs/IN-GAME-MAPPING.md) | 游戏内菜单 ↔ 配置字段逐项对照 |
| [docs/FINDINGS.md](docs/FINDINGS.md) | 全部实测数据、设置存储结构、踩坑清单 |

## 隐私

本仓库**不含任何令牌、密钥、密码或家目录绝对路径**。提交前可自检:
```bash
scripts/audit-secrets.sh
```
