# 游戏内菜单 ↔ 配置字段 逐项对照

游戏菜单截图对应的实测值(本机 balanced 档, 1920×1080, DirectX11):

| 游戏内菜单 | 截图中的值 | 配置字段 | balanced | ultra-low |
|---|---|---|---|---|
| 图形API | DirectX11 | — (DX11 → DXVK) | DirectX11 | DirectX11 |
| 渲染比例 | 67 | `renderScale` | 0.6667 | 0.75 |
| 画面模式 | 全屏 | `fullScreenMode` | 0 | 0 |
| 分辨率 | 1920*1080 | `resolutionWidth/Height` | 1920×1080 | 1280×720 |
| 帧率上限 | 无限制 | `frameRateLimit` | -1 | 60 |
| 画面风格 | 默认 | `styleMode` | 0 | 0 |
| HDR Display | 关闭 | `mHDRMode` | 0 | 0 |
| 垂直同步 | 关闭 | `vSyncCount` | 0 | 0 |
| 抗锯齿算法 | 关闭 | `aaMode` / `m_AALevel` | 2 / 1 | 0 / 0 |
| 运动模糊 | 关闭 | `motionBlurEnabled` | false | false |
| 图像增强 | NVIDIA DLSS | `upSamplingType` | 1 | 1 |
| NVIDIA DLSS | 自动 | `dlssMode` | -2 | -2 |
| NVIDIA Reflex | 关闭 | `reflexMode` | 0 | 0 |
| 画面质量 → 整体质量 | 自定义 | `preset` | -1 | -1 |

## 画质子项(12 项, 脚本可写的那一层)

| 子项 | 字段 | balanced | ultra-low |
|---|---|---|---|
| 模型质量 | `m_modelQualityLevel` | 1 | 0 |
| 细分 | `m_tessellationQualityLevel` | 1 | 0 |
| 特效质量 | `m_visualEffectsQualityLevel` | 0 | 0 |
| 贴图质量 | `m_textureQualityLevel` | 1 | 0 |
| 阴影质量 | `m_shadowQualityLevel` | 1 | 0 |
| 体积光 | `m_volumetricLightLevel` | 0 | 0 |
| 云 | `m_cloudQualityLevel` | 1 | 0 |
| AO | `m_aoLevel` | 1 | 0 |
| SSR | `m_SSRLevel` | 1 | 0 |
| 抗锯齿 | `m_AALevel` | 1 | 0 |
| 后处理 | `m_PostProcessingLevel` | 1 | 0 |
| 光照 | `m_LightingQualityLevel` | 0 | 0 |

## 为什么"必须用脚本改"

游戏在退出时会把内存里的设置**写回** `QualitySettingsData.txt`, 并对部分字段做归一化
(实测: 把 `preset` 写成 -1 时, 它会把 `renderScale`/`upSamplingType`/`frameRateLimit` 一起重算)。
所以:

- 在游戏菜单里手改 → 退出游戏时覆盖预设 → 调优失效, 甚至变成混合状态更卡
- 用 `install.sh` 写预设 → 游戏读入后**实测不会被改写**(见 docs/FINDINGS.md 第 9 节)

**权威判据是游戏日志里打印的生效值**:

```bash
grep -o '{"preset".*}' "<prefix>/pfx/drive_c/users/steamuser/AppData/LocalLow/24Entertainment/Naraka/Player.log" | tail -1
```

代理在改完配置后**必须**跑这条命令核对, 与预设不符时以日志为准。

---

## 可脚本关闭的"纯开销"项(游戏内不一定有单独菜单)

这几项在 `l22SystemQualitySetting` 里, 关闭它们没有任何画质损失, 只是关掉纯开销:

| 字段 | 作用 | 关闭效果 |
|---|---|---|
| `characterAdditionalPhysics1/2` | **角色附加物理(布料/挂件模拟)** | 别人衣服的布料不再逐帧模拟 → CPU 明显下降 |
| `lxFsr3Mode` / `lxFsr2Mode` | FSR3 / FSR2 放大器 | 核显上 FSR3 极贵, 关掉(用 DLSS 或原生) |
| `enableDlssNR` | DLSS 锐化(神经渲染) | 核显无 DLSS, 直接关 |
| `enableDlssRR` | DLSS 光追重建 | 关 |
| `enableFMLD` | FidelityFX 相关后处理 | 关 |
| `antiLag2Enabled` | NVIDIA Anti-Lag 2 | 关(它本身会加延迟) |
| `xellMode` | AMD FidelityFX 低延迟 | 关 |
| `raytracingEnabled/AO/GI/Reflection/Shadow` | 光追各开关 | 全关 |
| `motionBlurEnabled` | 运动模糊 | 关 |
| `nisQuality` | NVIDIA Image Scaling | 关 |
| `vrsMode` | NVIDIA VRS | 保持 0 |

> **"场景建模"** 在游戏里对应 `m_modelQualityLevel`(模型)与 `m_tessellationQualityLevel`(细分),
> ultra-low 档都是 0。场景里植被/摆件的密度如果游戏内有独立开关, 属于加密 PlayerPrefs 里的部分, 需手动关。
