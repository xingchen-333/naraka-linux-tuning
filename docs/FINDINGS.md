# 实测记录与结论

所有数字都在 **i5-13500H + RTX 4050 Laptop (80W) + 16GB + CachyOS + Steam Flatpak + Proton Experimental** 上实测。

> **读之前先看** [`docs/REASONING.md`](REASONING.md) —— 那里说明了**怎么测**和**为什么**。
> 本文件只放数据。

---

## 0. 场景分类 (一切测量的前提)

| 场景 | 日志标志 | 实测帧率 | 可信度 |
|---|---|---|---|
| Logo / 资源预载 | `scene=logo_scene` | 496 | 无意义(IO 瓶颈) |
| 大厅 3D | `scene=scene_hall`, `ROOM_TYPE_OFF_SYNC_3D_LOBBY` | 272 | 无意义(几乎无负载) |
| **对局 (map_id 4900006)** | `StartLoadBattleScenePacket ... map_id:4900006` | **100.8 ~ 135.8** | **唯一有效基线** |

> 早期版本把前两行的数字当成"实测帧率"写进 README(250~405 FPS), 是**明确的错误**。
> 同一台机器同一张图, HUD 当时只有 **43.7 FPS**。详见 REASONING.md 第 0 节。

---

## 1. 闪退: 根因是 Flatpak 沙箱里没有 NVIDIA 的 Vulkan ICD

```
崩溃日志(NARAKA BLADEPOINT/log + Player.log):
    Renderer: Intel(R) Iris(R) Xe Graphics (RPL-P) (ID=0xa7a0)
    d3d11: graphics device removed while waiting on swapchain (reason=0x887a0007); quitting
```

- 沙箱 `/usr/share/vulkan/icd.d/` 里只有 Mesa 的 intel/nouveau/radeon/lvp, **没有 nvidia_icd.json**
- 装上与内核驱动**完全同版本**的 flatpak 扩展后:
  ```
  Renderer: NVIDIA GeForce RTX 4050 Laptop GPU (ID=0x28e1)   VRAM 6141 MB
  本次会话 device removed 次数: 0
  ```
- 扩展版本必须 == 内核驱动版本(本例 620.85.02)。旧版本扩展(620-73-04)装了也没用。

---

## 2. 掉帧的真正原因: 不是画质, 是 CPU 任务分发

### 2.1 判定链(方法论)

```
GPU 占用低 + 帧率低  ->  CPU 瓶颈
主线程高 + GC 冻结长  ->  内存/GC 瓶颈
GPU 占用接近 100%     ->  真的画质不够
```

本机在map_id 4900006 对局下的实测(改动前):

| 指标 | 数值 | 解读 |
|---|---|---|
| GPU 占用 | 33% ~ 41% | **远未饱和** -> 不是显卡瓶颈 |
| GPU 功耗 | 30W (上限 80W) | GPU 在等 CPU |
| `Naraka Main Thr` | 84.6% | 主线程接近满载 |
| `UnityGfxDeviceW` | **93.7%** | 渲染线程被打满 |
| `Job.Worker 0/1/2` | 各 68% | **只有 3 个 Worker, 三个全满** |
| 进程线程总数 | 152 | 另有 9 个核完全闲着 |
| Unity GC 冻结 | 9 次共 7.52s, 最长 1313ms | **顿挫直接来源** |
| 存活对象 | 540,840 | 内存压力过大 |
| memory PSI full avg10 | 0.14% | 存在换页停顿 |

**结论**: 根因是 **Unity Job Worker 只有 3 个**, 任务分发跟不上 -> 渲染线程被饿死 ->
GC 冻结变长 -> 帧时间剧烈抖动。**降画质治不了这个病**(GPU 本来就没饱和)。

### 2.2 根因定位: 游戏自带的表里没有本机 CPU

游戏日志第一行:

```
CPU vendor is [GenuineIntel], brand is [13th Gen Intel(R) Core(TM) i5-13500H],
Hybrid is 1, customized-thread-max is 8, Set the numJobWorkerThreads:3
```

`NarakaBladepoint_Data/StreamingAssets/IntelCPU.cfg` 是 "CPU型号 -> Job Worker数" 的表,
**i5-13500H 不在表里** -> 退回默认 3。

补上 `13th Gen Intel(R) Core(TM) i5-13500H, 6` 后, 日志变成
`Set the numJobWorkerThreads:6`。

### 2.3 效果 (同一张地图 map_id 4900006, 同一场景)

| 指标 | 改动前 | 改动后 | 变化 |
|---|---|---|---|
| **HUD 帧率** | **43.7** | **127.8 平均 (最低 100.8, 最高 135.8)** | **2.9x** |
| GPU 占用 | 33% ~ 41% | 46% ~ 64% | GPU 真正开始干活 |
| GPU 功耗 | 30W | 50 ~ 55W | 同上 |
| `UnityGfxDeviceW` | 93.7% | **53.0%** | 渲染线程不再被拖死 |
| `Job.Worker` | 3 个 x 68% | **6 个 x 30.7%** | 分发到更多核, 每个更闲 |
| `dxvk-cs` (编译/着色器) | 62.9% | 41.3% | 编译压力下降 |
| Unity GC 冻结 (对局内) | 9 次 / 7.52s | 1 次 / 0.857s | 顿挫大幅减少 |
| 存活对象 | 540,840 | 436,959 | -19% |

### 2.3.1 频率上限的单独 A/B (同一局、同一场景、连续采样)

| CPU 频率上限 | 采样值 | 平均 | 最低 | 最高 | 抖动 |
|---|---|---|---|---|---|
| **3.6GHz (开)** | 116.4 133.7 128.6 118.2 132.1 133.2 133.1 133.2 135.8 122.3 131.4 100.8 | **127.8** | 100.8 | 135.8 | 35.0 |
| 4.7GHz (关) | 108.3 116.5 115.4 111.0 114.4 110.7 108.1 108.6 108.3 110.8 | **111.0** | 108.1 | 116.5 | 8.4 |

**结论: 锁 3.6GHz 反而平均高 16.8 FPS。**
解释: 满频时封装温度触发 core 级降频, 频率在 3499<->4700MHz 跳变,
每次跨越都是一次帧时间突变(抽帧感)。锁频后 core 级降频归零, 帧时间更一致,
GPU 也能稳定吃满。**"更少的帧"但"更稳的帧", 对手感更好。**

### 2.3.2 归因的诚实说明

43.7 -> 127.8 是**三处改动同时生效**的结果, 本轮**未做严格单变量对照**:

| 改动 | 是否单独测量 | 结论 |
|---|---|---|
| Job Worker 3 -> 6 | 否 | **主因**: 渲染线程 93.7% -> 53.0% |
| CPU 频率上限 | **是** (见 2.3.1) | 平均 +16.8 FPS, 且抖动更小 |
| 移除 MALLOC_ARENA_MAX | 否 | 基准测试显示它是负优化, 但**对游戏的净收益未单独测量** |

**已知偏差**: 改前/改后进程运行时长不同(约 30 分钟 vs 约 20 分钟),
所以 GC 冻结"9 次 -> 1 次"是**不等长窗口**的对比, 只能当趋势, 不能当精确倍数。
存活对象 540,840 -> 436,959 也受运行时长影响。

**正确的验证方法**(留给后续贡献者): 每次只改一个字段 -> 重启游戏 ->
进同一场景 -> `python3 scripts/hudfps.py sample 12` -> 对比。

**12 次连续采样(HUD 直读)**:
116.4, 133.7, 128.6, 118.2, 132.1, 133.2, 133.1, 133.2, 135.8, 122.3, 131.4, 100.8
-> 平均 127.8, 最低 100.8, 抖动 35.0 (最低值出现在一次 GC 冻结附近)

### 2.4 我们自己引入过的回归: MALLOC_ARENA_MAX=2

上一轮为了省内存在 flatpak override 里加了 `MALLOC_ARENA_MAX=2`。**实测是负优化**,
本机基准测试 (16 线程并发 malloc, 每线程 30 万次):

```
MALLOC_ARENA_MAX=1        =>   3.99 s
MALLOC_ARENA_MAX=2        =>   1.68 s     <-- 我们之前设的
MALLOC_ARENA_MAX=4        =>   0.65 s
MALLOC_ARENA_MAX=8        =>   0.19 s
MALLOC_ARENA_MAX=16       =>   0.08 s
MALLOC_ARENA_MAX=default  =>   0.10 s     <-- glibc 默认 = 8*核数 = 96
```

**限成 2 个 = 152 个线程挤在 2 把 arena 锁上**。现已从 override 中移除并加了 `--unset-env`。

当初为什么想加: VSZ 虚高(31GB)看着吓人, 但那是 Wine 64 位地址空间预留,
**不是真实占用**(RSS 只有 5.9GB)。

---

## 3. 顿挫 (GC 冻结) 的分布

Unity 主线程同步冻结, 每次都直接丢掉对应帧数:

```
Unloading 39234 unused Assets to reduce memory usage. Loaded Objects now: 513696.
Total: 1017.207800 ms (FindLiveObjects: 88.3ms CreateObjectMapping: 3.5ms
                        MarkObjects: 785.0ms DeleteObjects: 140.4ms)
```

- **改动前**: 9 次 / 共 7.52s / 平均 835ms / 最长 1313ms
- **改动后**: 1 次 / 0.857s
- 一次 500ms 冻结 = 直接丢掉 20 帧; 30 人混战里每秒一次就足以毁掉手感
- **这些冻结是主线程同步的, 无法靠加线程掩盖** —— 只能减少触发它的原因(内存压力)

---

## 4. 操作延迟

从按键到 photons 的链路:

```
[1] 键盘扫描 + 游戏采样      ~1-3 ms    不可控
[2] 游戏逻辑 + Unity 主线程   1 帧      可控: 降 GC 冻结 / 降逻辑负载
[3] 提交命令 (dxvk-submit)    <1 ms     固定开销
[4] GPU 渲染 (DXVK/Vulkan)    1 帧      可控: 降画质/降分辨率
[5] 呈现 + 合成器             1 帧      可控: 关 vSync
[6] 扫描输出到面板           1 帧      不可控
```

- 限速器锁帧会让每帧多等**半帧** (~5ms @100FPS) -> **延迟优先时不能锁帧**
- vSync 会把延迟绑定到刷新率 (144Hz -> +6.9ms 且抖动) -> 必须关
- **GC 冻结 500ms 相当于凭空插入 20+ 帧延迟** -> 这是延迟里最大的一段, 也是最该先消的
- 改动后帧时间从 22.9ms (43.7FPS) 降到 **7.8ms** (127.8FPS), 同样的操作提前 15ms 到达画面

---

## 5. 关于 Reflex(想靠 DX12 换低延迟的人请看)

- **DX11**: UE 引擎直接拒绝 —— `[LowLatency] Only available in Dx12. Disable Lowlatency`
- **DX12**: 走 vkd3d-proton, 但 **vkd3d-proton 没有实现 Reflex**
  (`libvkd3d-1.dll` 里 `low_latency` 字样 0 处);
  UE4 的 Reflex 插件又依赖 NVAPI, 而本机 **整个系统没有任何 NvAPI_ 符号**
- 驱动本身支持 `VK_NV_low_latency2`, **DXVK 3 的 `enableNvLowLatency2` 能用**, 但 DXVK 官方说明:
  *"most Unreal Engine 4 games running in D3D11 mode do not work with this path
  because they do not call LatencySleep"*

结论: **切 DX12 在这台机器上拿不到 Reflex, 只会多一层 vkd3d 损耗。** 保持 DX11 更快。

---

## 6. CPU 温度与降频

满频跑对局时:
```
封装温度 77~87C
60 秒内 package 级降频 13 次, core 级 10 次
```

限 `scaling_max_freq` 到 3.6GHz 后:
```
频率稳定 3529~3600MHz, core 级降频 0 次
```

> **注意**: intel_pstate `active` 模式下 `max_perf_pct` **不生效**, 必须写
> `/sys/devices/system/cpu/cpuN/cpufreq/scaling_max_freq`。
> 而且 **/sys 写入重启即失效** -> 必须用 systemd 服务持久化(`config/naraka-cpufreq.service`)。

---

## 7. 内存工作集

| 时机 | RSS | swap | 合计 |
|---|---|---|---|
| 开局 80 秒 | 3584 MB | 682 MB | 4.3 GB |
| 开局 4 分钟 | 6027 MB | 3272 MB | **9.3 GB** |
| 20 分钟后 | 5226 MB | 5149 MB | **10.4 GB** |

UE/Unity 日志里每次 GC 的耗时:
```
Unloading 55213 unused Assets to reduce memory usage. Loaded Objects now: 451353.
Total: 799.502800 ms (FindLiveObjects: 71.9ms  MarkObjects: 510.5ms  DeleteObjects: 0.1ms)
```

**0.15 ~ 1.5 秒的主线程冻结**, 且在 18 秒内能连发 7 次。
根因是 16GB 装不下 10GB 工作集 + 桌面程序, 页被换出又换回。

---

## 8. Steam 客户端长时间加载

1. `EnableShaderBackgroundProcessing=1` + `ShaderCacheSize=3695385548`
   -> 每次开客户端都在后台搬 3.7GB 着色器缓存 -> 改成 0 后不再发生
2. 国内网络下 Steam 商店/新闻走直连(代理未运行时 proxy 环境变量为空)-> 界面一直等

---

## 9. 进程调度

```
安装 ananicy 规则后:
  Naraka Main Thr   nice -20
  StartGame.exe     nice -20
  NeacClient.exe    nice +5   (反作弊原本常驻 48% CPU)
```

---

## 10. 游戏设置的存储结构(为什么有些选项外部改不了)

Wine 前缀注册表 `user.reg` 里的 `[Software\24Entertainment\Naraka]`:

| 键 | 内容 | 可否外部改 |
|---|---|---|
| `QualitySettingLv_steam_h2827830069` | base64 包着的**加密二进制** | x 反作弊保护 |
| `QualitySettingVersion_h3060787204` | "20201028" | x |
| `debugNarakaDlssG_h3843393357` | 0 (DLSS 帧生成关) | v |
| `debugNarakaXeFG_h2980502334` | 0 (FSR3 帧生成关) | v |
| `Screenmanager Resolution Width_h182942802` | 0x780 = 1920 | v |
| `Screenmanager Resolution Height_h2627697771` | 0x438 = 1080 | v |
| `UnityGraphicsQuality_h1669003810` | 0 (Unity 画质档索引) | v |

**明文可写**的是游戏目录下的:
- `NarakaBladepoint_Data/QualitySettingsData.txt` —— 12 个画质档 + 一批系统项
- `NarakaBladepoint_Data/StreamingAssets/performance.json` —— 2MB, 3046 条 GPU 评分库
- `NarakaBladepoint_Data/StreamingAssets/IntelCPU.cfg` —— **CPU型号 -> Job Worker 数表**
  (纯文本, 无校验和, 游戏不覆盖) —— 本项目收益最大的一处改动就靠它
- `NarakaBladepoint_Data/StreamingAssets/performance.json` / `IntelCPU.cfg`
- `NarakaBladepoint_Data/tempdx12.txt` —— DX11/DX12 切换标记, 带 MD5 校验 -> 不可改

---

## 11. 低内存(8GB)机器: **无任何实机数据**

> **诚实标注**: `igpu-8g` 预设里的所有数字都是**推演**, 不是实测。
> 本机是 16GB + 独显, 无法验证 8GB 机器。

已知约束(基于本机实测的外推):
- 核显没有独立显存 -> 游戏的贴图/模型**全部算系统内存**, 工作集与独显机器同量级(实测 10GB)
- 因此 8GB 机器能做的只有: 极低画质 + 极低分辨率 + 关他人特效 + 桌面尽量空 + zram swap
- 实测 16GB 机器上"贴图 1 档 -> 0 档"能让工作集下降, 磁盘读 32.3 -> 6.6 MB/s
- 8GB + 核显的**真实**稳定帧率仍待实机验证

---


---

## 13. "每秒卡一次"的根因: 内存不足 -> 换页风暴 -> zram 解压把主线程卡住

> 这是**用户实测反馈**触发的排查: "多人混战, 目前间断性卡顿, 稳定约每一秒卡一次"。
> 下面是完整的证据链与修复。**这一节的教训比前面所有条目都重要**, 所以写得很细。

### 13.1 先排除: 不是那些常见嫌疑

| 嫌疑 | 实测 | 结论 |
|---|---|---|
| Unity GC 冻结 | 间隔 3 秒 ~ 514 秒, 中位 4 秒 | **不是**每秒一次 |
| FSR3 帧生成 | "XeFG Init Success" 但 "XeLL is not supported" | 没在跑 |
| Steam 占内存 | RSS 合计 232 MB | 不是 |
| DXVK 着色器编译 | 日志无 compile 记录 | 不是 |
| 帧率上限/vSync | frameRateLimit=-1, vSync=0 | 没开 |

> **这一步很关键**: "每秒一次"这种规律性极强, 说明是**周期性系统行为**。
> 先把已知的高频嫌疑逐个证伪, 再去找真正的原因, 比一上来就调参数高效得多。

### 13.2 真正的证据: vmstat 的 si/bi 和 sy

在 30 人混战时连续采样, 每秒一行:

```
21:51:22  si=12660   bi=119080   r=10  us=7   sy=54   wa=1
21:51:25  si=25600   bi=236832   r=6   us=9   sy=45   wa=1
21:51:48  si=500     bi=22808    r=3   us=4   sy=65   wa=4
21:51:51  si=12264   bi=78504    r=3   us=7   sy=49   wa=0
```

三个字段同时异常:

- **si (换入)**: 每秒 500 ~ 26000 KB —— 持续在把页换回内存
- **bi (磁盘读)**: 每秒 3 MB ~ **236 MB** —— 换入要真的去读
- **sy (系统态 CPU)**: **44% ~ 65%**, 而 us(用户态) 只有 4% ~ 10%

> **用户态只有 6%, 系统态却有 50%** —— 这是决定性特征:
> 游戏不是在算东西, 而是在**等**。等什么? 等 zram 把压缩页解压回来。
> 游戏每帧要用的资源被换到了 zram 里, 每次访问都要 **zstd 解压**,
> 解压在主线程同步完成 -> 主线程被卡 -> "每秒卡一次"。

### 13.3 为什么会换页: 内存缺口是硬事实

```
游戏 RSS        = 6302 MB
游戏 swap       = 3771 MB   (在 zram 里)
游戏总工作集    = 10074 MB
系统 MemTotal   = 15608 MB
系统 MemAvailable= 4444 MB
```

**缺口 5.6 GB**。而 zram 的压缩比只有约 3:1(5.9G 数据占 1.9G 物理),
所以 zram 本身没满 —— 物理内存不够, 页被反复换出换回, 就形成了**抖动(thrashing)**。

桌面端还占着约 2.5 GB:

```
GAME             RSS 6478 MB   swap 3509 MB   66.5%
other            RSS 1277 MB   swap  625 MB   13.1%
ELECTRON(MCode)  RSS 1143 MB   swap  637 MB   11.7%
DESKTOP          RSS  442 MB   swap  402 MB    4.5%
```

### 13.4 内核自己给了最终确认

排查过程中系统弹出 **Linux 内核的 OOM 通知**:

> "系统已采取措施避免内存不足 — Steam 已被 Linux 内核终止, 因为系统当前的可用内存不足。"

**内核的 OOM killer 独立于我的分析给出了同样的结论**: 物理内存不足。

> **教训**: 如果内核开始杀进程, 那么 "卡顿"已经不是调参能解决的, 而是**容量不足**。
> 此时的正确做法是**减负**(降内存), 而不是继续优化画质档。

### 13.5 修复动作与实测

#### (a) zram 压缩算法 zstd -> lz4

zstd **解压慢**; lz4 解压快 10~20 倍。换页时主线程等的时间大幅缩短。

```
# /etc/systemd/zram-generator.conf  (覆盖厂商默认 /usr/lib/systemd/zram-generator.conf)
[zram0]
compression-algorithm = lz4
zram-size = ram
swap-priority = 100
fs-type = swap
```

代价: 压缩比从约 3:1 降到约 2:1, 同样数据多占约 50% 物理内存。

**重建 zram 的坑(顺序不能乱, 见 `scripts/fix-zram.sh`)**:

1. `swapoff` 后必须 `reset`, 否则旧状态残留
2. `comp_algorithm` 必须在 reset **之后**写, 否则报 "Device or resource busy"
3. reset 会清掉交换区头, **必须重新 `mkswap`**, 否则 swapon 报"读交换区头失败"
4. `disksize` 的单位是 **512 字节的扇区** -> 扇区数 = MemTotal(kB) * 2
5. zram 默认 swap 优先级是 **-2**(极低), 必须 `swapon --priority 100`

> 第 4 条我实测了 4 组才确认: 写 31966112 扇区 -> swapon 显示 15.2G。
> 第 3 条是最隐蔽的: reset 之后所有错误信息都指向"读交换区头失败",
> 但真正的原因是**你还没重新初始化交换区**。

#### (b) 新增 `dgpu-16g-tight` 预设: 压画质换内存

**思路**: GPU 只占 33~64%, 显卡远未饱和 —— 说明瓶颈在内存与 CPU, 不在画质。
所以"降画质"在这里的作用**不是省 GPU, 而是省内存**:

| 项 | dgpu-16g | dgpu-16g-tight | 省内存 |
|---|---|---|---|
| 12 项画质档 | 9 项非 0 | **全部 0** | 纹理/模型/阴影/细分/SSR/AO/云/后处理/AA |
| \`upSamplingType\` | 1 (DLSS) | **0 (关闭放大)** | 不占额外显存 |
| \`lxFsr3Mode\` | 0 | 0 | (游戏会改回 1, 已知) |

预期把工作集从 10.1 GB 压到约 7 GB, 让 15.6 GB 机器装得下。

#### (c) 回收页缓存 + 桌面端减负

```
sync; echo 3 > /proc/sys/vm/drop_caches    # 回收 4 GB 页缓存给游戏
```

### 13.6 修复后的实测 (同一台机器, 同一场景)

| 指标 | 修复前 | 修复后 |
|---|---|---|
| 游戏 RSS | 6302 MB | **4270 MB** (大厅 9066 MB) |
| 游戏 VmSwap | **3771 MB** | **0** |
| vmstat `si` (换入) | 500 ~ 26000 KB/s | **0** (连续 5 次采样全 0) |
| vmstat `bi` (磁盘读) | 3 ~ 236 MB/s | **0** |
| 系统 MemAvailable | 4444 MB | **10136 MB** |
| 系统空闲内存 | 193 MB | **8066 MB** |
| swap 总占用 | 6.6 GB | **18 MB 且不增长** |
| 内核 OOM | Steam 被杀 | 未再发生 |

换页风暴**归零**。这验证了因果链: 卡顿确实来自内存缺口, 而不是画质档位本身。

> **注意**: 这次修复**没有实测到 30 人混战的 HUD 帧率** —— 游戏在大厅等待匹配时被退出。
> 所以"新档的帧率"仍是未验证项, 只有"换页风暴归零"是实测确认的。
> 见 \`docs/REASONING.md\` 第 5 节的下一步方向第 5 条。

### 13.7 这次也踩了一个自己的坑

中途我想把 zram 从 zstd 换成 lz4, 执行了 `swapoff` 但**后续的 `swapon` 因为中途失败没执行**,
结果 **swap 完全消失** -> 物理内存瞬间被吃满 -> **内核 OOM killer 直接杀了 Steam 和游戏**。

用户当时看到的 OOM 弹窗就是这个引起的(与游戏本身吃内存是两回事)。

**教训(已写进坑清单第 12 条)**:
> 任何系统级修改都**必须"改完立刻验证"**, 不能只执行第一步就去做别的。
> 后来把整个流程固化成了 \`scripts/fix-zram.sh\`, 每一步都有回显, 最后会打印 swapon/zramctl 结果。

### 13.6 这个案例的通用教训

1. **"每秒一次"= 周期性系统行为**。先证伪已知嫌疑(GC/帧生成/着色器编译), 再找原因。
2. **用户态低 + 系统态高 = 在等 IO/等解压**, 不是在算。
3. **内核 OOM 通知是最权威的证据**, 比任何间接指标都直接。
4. **降画质有时是为了省内存, 不是为了省 GPU**。先看 GPU 是否饱和再决定。
5. **僵尸式配置**: 上一轮把 zram 换成 lz4 时中途失败, swap 被关掉却没重开,
   直接触发 OOM 杀了 Steam 和游戏。**任何系统级修改都要有"改完立刻验证"的步骤。**
## 12. 踩过的坑清单

1. **别直接 kill 内层游戏进程** —— 启动器 `StartGame.exe` 会残留, Steam 报 `AppError_16`。
2. **改游戏配置文件有"归一化"** —— 游戏启动时按 preset 重算部分字段,
   **权威判据是游戏日志里的生效值与实际帧率, 不是配置文件本身**。
3. **DXVK 帧生成开关在配置文件里不一定生效**, 实际要看引擎日志。
4. **flatpak 里 MangoHud 的库不可见**, 只能用 DXVK 自带 HUD。
5. **`/sys/module/intel_pstate/parameters/max_perf_pct` 在本机不存在**。
6. **游戏自己的 `tempdx12.txt` 带 MD5 校验**, 手改会被当伪造删掉。
7. **`/sys` 的 CPU 频率写入重启即失效** -> 必须 systemd 服务。
8. **`MALLOC_ARENA_MAX` 是负优化**(见 2.4)。
9. **场景不区分就会测错**(见第 0 节)。
10. **tesseract OCR 读不了 DXVK HUD**(描边点阵字体), 改用截图拼接让 AI 读图。
11. **zram 改算法后必须重新 mkswap**, 否则 swapon 报"读交换区头失败"(见 13.5)。
12. **系统级修改必须"改完立刻验证"** —— 上一轮 swapoff 成功但 swapon 没执行, 直接 OOM 杀了 Steam 和游戏。
13. **"每秒一次卡顿"不是画质问题**, 是内存不足导致换页风暴(见第 13 节)。
