# 优化思路: 蠕虫式降算 —— 给后续 AI / 贡献者

> 这份文件回答的是**"为什么这么改"**, 不是"敲哪条命令"。
> 命令清单在 [`AGENTS.md`](../AGENTS.md), 实测数据在 [`FINDINGS.md`](FINDINGS.md)。
> 用户原话出处见 `AGENTS.md` §0b。

---

## 0. 一条判据(所有优化都必须满足)

> **同样的画面效果 + 更少的计算量/加载量。**

用户给的例子(原话):

> 「有的百条蠕虫计算从一条蠕虫的多个小球碰撞计算(数百计的小球紊乱碰撞的大规模计算,
> 只不过是个小场景而已, 却占用这么多资源甚至能导致死机卡顿),
> 变成一条蠕虫体内有几个点(球变成了点)只计算附近点以及空间点,
> 从而达到计算量大大缩减, **同样的画面效果**, 但是却能够流畅运行
> (这就是性能优化, 还有的比如说是常见的**近远景渲染**也是)。」

**反过来说**: 如果一个改动只是"把画面变丑", 那不叫优化, 叫降画质;
如果它让画面看起来一样、但引擎少算/少载, 那才是本项目要的东西。

---

## 1. 蠕虫式降算的三种形态

| 形态 | 降的是什么 | 本项目里的对应物 |
|---|---|---|
| **降算**(计算量) | 每帧要算的个体数 / 碰撞对数 / 迭代次数 | 布料与附加物理、粒子数、阴影与光照采样、LOD 距离 |
| **降载**(加载量) | 载入并常驻的资产数量与规格 | 贴图/网格规格、资源包范围、对象数(42 万) |
| **降呈现**(像素量) | 需要画出来的像素与后处理 | `renderScale`、抗锯齿、SSR/AO/体积光 |

三者对本机瓶颈的作用不同: **大厅实测 GPU 仅 ~50% 占用**, 说明当前是 CPU 侧(降算/降载)更值得动。

---

## 2. 本游戏里已经降到底的部分(游戏菜单能给的)

实读 `NarakaBladepoint_Data/QualitySettingsData.txt`(只有 3 个顶层键):

- `l22GraphicQualityLevel` 的 12 项**全部已是 0**:
  `m_modelQualityLevel` / `m_tessellationQualityLevel` / `m_visualEffectsQualityLevel` /
  `m_textureQualityLevel` / `m_shadowQualityLevel` / `m_volumetricLightLevel` /
  `m_cloudQualityLevel` / `m_aoLevel` / `m_SSRLevel` / `m_AALevel` /
  `m_PostProcessingLevel` / `m_LightingQualityLevel`
- `l22SystemQualitySetting`: `characterAdditionalPhysics1 = False`(**布料/附加物理已关** —— 这是最接近"蠕虫"的杠杆: 30 个角色 × 每人上百个碰撞体),
  `renderScale = 0.75`, `raytracing* = False`, `motionBlurEnabled = False`, `frameRateLimit = -1`, `vSyncCount = 0`

**结论**: 游戏自己提供的降算/降载开关已经用尽。剩下的都属于"游戏不提供开关"的部分。

---

## 3. 已被实测排除的(不要再走一遍)

| 手段 | 实测结果 | 为什么无效 |
|---|---|---|
| 降分辨率 | 渲染目标总共才 38 MB, 只省 17~27 MB | 降的是**像素量**, 而本机瓶颈不在像素 |
| 删非中文语音(1.8 GB) | 游戏**根本不读**(atime 停在安装时) | 删的是磁盘, 不是内存 |
| 改 `performance.json` 的 score | 游戏**根本不读** | 文件名最像性能配置, 却是唯一没用的 |
| `boot.config` 里日志不打印的键 | 无法验证是否被读 | 盲改; 且已证实读取的 3 个键收益仅几十 MB |
| `gc-max-time-slice` 3 → 15 | 当时判"空转"(`MarkObjects` 531 ms ≫ 时间片) | **该结论可能不成立**: 那次是在 logo 空场景测的, 没有回收压力 |

> **一条方法论**: 否定一个方案, 必须在**该现象会发生的场景**里测。
> 在空场景里测出"没效果", 只能说明那个场景没效果。

---

## 4. 内存侧: 只分析"哪里还够"(用户 2026-12-09 指示)

内存不再追"削减旋钮", 只做预算与余量分析。已知事实:

| 项 | 实测 | 出处 |
|---|---|---|
| 匿名内存 | **8152 MB = 96.6%**, 对应 42 万存活对象 | FINDINGS 13.12 |
| 画质 12 项全 0 之后 | **仍要 8.2 GB 匿名内存**(与画质档无关) | FINDINGS 13.15 |
| 工作集随时间 | **开局 4.3 GB → 20 分钟 10.4 GB** | AGENTS §8 |
| 紧档 | RSS 6302 → 4270 MB, VmSwap 3771 → **0**(大厅 9066 MB) | FINDINGS 13.x |
| 桌面端后台 | 2.3 GB(有效但**不属于游戏**) | FINDINGS |
| 硬限制 | **8GB 无解, 16GB 勉强, 32GB 才稳** | AGENTS §8 |

**待回答的问题**: 20 分钟涨 6 GB 是谁在涨 —— GC 堆 / 资源流式缓存 / 泄漏?
判据: 涨在少数持续增大的匿名映射 → GC/分配器; 与 `Loaded Objects` 同步 → 资源加载; 都不吻合 → 如实写"未能细分"。

---

## 5. 真正剩下的蠕虫式候选(游戏不提供开关)

按风险从低到高, **每项都必须先有可回滚方案**:

1. **敌方特效包**(用户原话: 「敌方特效包是最复杂的, 最影响帧率的包」) —— 先量化它占多少计算/加载量, 再决定是否削减。
2. **资产级削减**: 贴图/网格/资源包的规格(替换或删除高规格包)。**这是修改游戏内容, 不是配置** —— 需全量备份 + 一键还原 + 画面差异对照, 并先确认游戏是否校验资源完整性、是否会被更新覆盖。
3. **场景建模削弱到极限**(用户原话: 「场景建模等还是太精美了, 能不能再削弱到极限」)。
4. **进程级减负**: 反作弊 `NeacClient`、Steam overlay `xalia.exe` 的 CPU/内存占用 —— **只测量与建议, 不默认关闭**(关闭反作弊可能违规)。

---

## 6. 验证协议(缺一不可)

1. **同场景**: 加载期 / 大厅 / 蓬莱岛 / 娱乐 / 排位 必须分清, 数字不可跨场景相减。
2. **同协议**: 同样的等待逻辑、同样的采样次数与时机。
3. **三方对照**: 画面差异 + 计算/加载量差异 + 帧率/内存曲线。
4. **四件套**: 顿挫、实际帧率、测出来的帧率、操作延迟。
5. **兜底恢复**: 任何会改配置或重启进程的自动化, 必须带 EXIT trap 恢复 + 恢复后自校验。
   (本项目已经因为缺这一条, 把机器留在"Job Worker 修复被关掉"的降级状态。)
6. **证据留档**: Unity 的 `Player.log` **每次启动会截断重写**, 采完样立刻备份。
## 5.5 真正的战场: 408 个引擎内部开关(2026-12-09 取自进程内存)

完整清单: [`docs/evidence/rea/unity-memory-knobs.md`](../docs/evidence/rea/unity-memory-knobs.md),
提取脚本: `scripts/unity_keys.py`。

**为什么这才是"把大游戏修成小游戏"的战场**:

- 游戏的引擎模块被 **VMProtect** 加固, 磁盘字符串加密 -> **静态检索全部落空**;
- 但引擎内部有 **408 个内存/渲染相关的隐藏开关**(公开 Unity API 里看不到),
  它们**大多没有对应的 boot.config 键** -> 外部改不了 -> 只能改游戏代码路径或二进制;
- 换句话说: **配置文件层面已经到底了, 再往下就是改二进制。**

**蠕虫思路在这里的对应物**(同构, 只是量级不同):

| 蠕虫例子 | 本游戏的对应物 | 为什么同构 |
|---|---|---|
| 数百个小球做紊乱碰撞 | 布料/约束求解: 每个角色身上成百上千个碰撞体 + 求解迭代 | 都是"按个体数平方级放大"的计算; 关掉/降频即得同样画面 |
| 只算附近点与空间邻域 | `clothAdditionalSolverFrequencyScale` / `additionalSolverWorkerThreadsRemain` / `clothMultithreadedToggle` | 空间邻域裁剪 |
| 球变成点 | `EnableMeshAnimCompressionOpt`(网格/动画压缩), `compressionEnabled`(缓存压缩) | 同样的画面, 更少的字节 |
| 远处不细分 | 纹理流式: `TextureStreamingJobJobEnable` / `TextureStreamingFrequencyValue` / `enableTextureStreamingFrequency` | LOD 同构 |
| 分批而不是一次全算 | 纹理上传队列: `asyncUploadTimeSlice` / `asyncUploadBufferSize` / `asyncUploadPersistentBuffer` | 削峰值同构 |

**但外部能碰的只有这些**(有对应 boot.config 键, 证据见 FINDINGS 13.22.5):
`enablerenderingcommandbuffertempalloc` / `enableskipdisabledparticlesystemmodules` /
`enableAsyncDeleteParsedForm` / `enableAsyncSDFFont` / `EnableAsyncRTSO` /
`enablePersistentManagerOptimize` / `enableconcurrentio` / `enableFastPhysxInteractionOptim` /
`hdr-display-enabled` / `shaderDebugInfoMemoryThreshold`。

**运行时资产驻留(另一个战场)**:

```
磁盘 94 GB  ->  进程实际打开 34 个文件, 合计 12.23 GB
  common_scenetga_2_res 1442MB / common_character_res 1441MB / common_res2 1406MB
  common_effect_res 1233MB(特效) / common_item_res 1174MB / item2 988MB / item4 746MB
  音频 pck 8 个 2156MB
```

- 删掉**没进内存**的包(94 GB 的大部分)不影响运行, 只省磁盘;
- 真正吃内存的 common_* 包**没法拆**, 改它们等于改游戏内容
  -> 必须: 全量备份 + 一键还原 + 画面差异对照 + 标注这是改游戏内容而不是配置。


---

## 7. 已知的归因缺口(别当结论用)

- **43.7 → 127.8 FPS** 是**三处改动同时生效**的结果, **未做严格单变量对照**;
  已知 Job Worker 3→6 是主因(渲染线程 93.7% → 53.0%), 锁频 3.6GHz 贡献 127.8 vs 111.0。
- **"卡 logo 的根因是网络" 未定**; "熄屏导致自动前进停摆" 只有 n=2 且同时变了屏幕/焦点/网络三个变量。
- **"代理是进入大厅的必要条件" 已被证伪**(代理未运行时同一进程自己进了大厅)。
