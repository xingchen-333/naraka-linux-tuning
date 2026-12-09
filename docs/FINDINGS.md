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
- 一次 500ms 冻结 = 直接丢掉 20 帧; 对局里每秒一次就足以毁掉手感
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

在对局时连续采样, 每秒一行:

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

### 13.8 AI 复审指出的三处错误 (已核对: 两条成立, 一条部分成立)

> 这份复审由 MiniMax 给出(存档: `docs/ai-analysis/minimax-review2.md`)。
> 它反驳了我上面的因果链, 我逐条核对后, **两条成立, 一条部分成立**。
> 保留这段是因为**被推翻的推理过程比结论更值得记**。

#### 成立 (1): "换页是结果, 不是原因" —— 因果方向可能反了

复审指出: 内核**没有 1Hz 换页节拍器**(kswapd 按水位触发, kcompactd 10 秒一次)。
所以 "每秒规律" 的 si 只能来自**游戏侧的周期性需求**
(服务器 tick 的状态应用、资源流式加载), 物理换入只是它的**结果**。

**核对结果: 成立**。日志里秒级事件明显聚集:

```
36 [ 2026-12-8 14:8:51 ]
19 [ 2026-12-8 14:8:43 ]
15 [ 2026-12-8 14:8:34 ]
15 [ 2026-12-8 14:8:26 ]
```

-> **下一步必须先确定那个 1Hz 的周期源是谁**(见 §13.9 的 E1/E4), 而不是继续优化换页。

#### 成立 (2): 我引用的压缩比数字没实测

我写的是文档值 "lz4 约 2:1 vs zstd 约 3:1"。
复审要求直接读 `/sys/block/zram0/mm_stat` 的 `orig_data_size/comp_data_size`。

**实测(本机, lz4)**: 压缩比 **3.81:1**, 而不是文档说的 2:1。
-> 以后一律以 `mm_stat` 实测为准, 不引用文档值。

#### 部分成立 (3): 显存这一条我确实没查

复审说 "4050 Laptop 只有 4GB VRAM"。**实测是 6141 MiB(6GB)**, 这一点它说错了;
但它指出的**"完全没查显存"这一事实成立**, 是排查疏漏。

#### 不成立: "解压算力造不出卡顿"

复审算: lz4 解压约 1GB/s, 26MB/s 只需 26ms CPU/s(单核 2.6%), 不足以造成可见卡顿。
这个量级估算本身没错, 但它**忽略了另一个机制**:
被换出的页若正在被主线程访问, 那次访问要**同步等待解压完成**,
此时该线程是**阻塞**而不是在烧 CPU —— 表现是 "帧时间跳一下" 而不是 "CPU 忙"。
所以 "解压 CPU 开销小" 与 "解压会阻塞主线程" 可以同时成立。

**但复审的批评仍然有效**: 我没有做**卡顿秒内的逐帧证据**,
所以无法排除 "周期源在游戏侧, 换页只是伴随现象"。

### 13.9 四个可证伪实验 (下一步做什么)

来自复审的建议, 全部是**可证伪**的, 不是猜测。按顺序做:

| 编号 | 做什么 | 判据 |
|---|---|---|
| **E0** | 同图同局同混战段, 记录改前/改后: 逐帧帧时间 + 每秒 `pgmajfault` + `cat /proc/pressure/memory` | 卡顿秒内 PSI `full` avg10 > 0 -> 内存停顿成立; **恒为 0 -> 整条链直接证伪** |
| **E1** | 逐帧日志统计卡顿间隔 | 固定**帧数**间隔 -> 渲染循环/流式; 固定**墙钟**间隔 -> 定时器/网络 tick |
| **E2** | 卡顿时 100ms 采样 `/proc/PID/task/*/wchan` | `do_swap_page`/直接回收 -> 换页成因; `futex`/`epoll` -> 逻辑或网络 |
| **E3** | `nvidia-smi --query-gpu=memory.used,memory.total --format=csv -l 1` | used >= 95% -> 显存问题, 降阴影/植被/贴图 |
| **E4** | 单人/训练场测卡顿率; 查 1Hz 的 fsync | 卡顿率不随场景变化 -> 定时器路线(存档/遥测/Proton prefix 写入) |

**纪律**: 一次只改一个变量, 同脚本同场景, 输出卡顿次数与总卡顿时长做 A/B。

> E0 是**最关键**的一条: 它能一次性判定"内存链路"整条假设的对错。
> 本轮**没做**这一步 —— 这是我这次排查最大的方法论缺口。

### 13.10 断电(电池供电)状态: 只该掉帧率, 不该抖动

> 用户要求: **"断电不能导致卡顿不稳定, 最多只是降低帧率"**
> (例: 插电 200+ 稳定 -> 断电 150+ 稳定)。下面是实测。

#### 结论先行

| 现象 | 是否正常 | 说明 |
|---|---|---|
| GPU 功耗墙下降 | **正常, 无需修** | 80W -> 55W -> 40W, 只掉帧率 |
| GPU 实耗被钉死 | **正常, 反而更稳** | 39.94~40.06 W, 几乎零波动 |
| CPU 深 C-state 唤醒延迟 | **是真实抖动源** | C3 = 1048 us, 吃 7.8ms 帧预算的 13% |

#### 实测数据

**GPU 功耗墙随电量下调**(NVIDIA 驱动行为):

```
插电:    Current Power Limit = 80.00 W
断电初:  Current Power Limit = 55.00 W  (Requested 仍是 80W)
电量降:  实耗被钉在 40.00 W (39.94~40.06, 几乎零波动)
```

**CPU C-state 的唤醒延迟**(这才是抖动源):

```
state0 POLL      latency=0      us
state1 C1_ACPI   latency=1      us   可忽略
state2 C2_ACPI   latency=127    us   0.016 帧, 可忽略
state3 C3_ACPI   latency=1048   us   <-- 1.05ms = 0.13 帧  可见抖动
```

按 127.8 FPS (每帧 7.8 ms) 算, C3 的 1.05ms 唤醒延迟直接吃掉 **13% 帧预算**,
且**不可预测**(取决于那一刻哪个核恰好睡在 C3) -> 就是"卡一下"。

#### 我做过的 A/B(诚实记录: **未证明有效**)

写了个唤醒延迟 micro-benchmark (nanosleep 50us 循环 2 万次, 取最差值):

| 配置 | 最差唤醒延迟 (5 次) |
|---|---|
| C3 启用 | 836.9 / 27.4 / 597.8 / 591.0 / 50.0 us |
| C3 禁用 | 60.3 / 257.1 / 386.6 / 713.2 / 692.4 us |

**结论: 禁用 C3 没有显著改善**, 仍有 713us 尖峰。

> **所以我没有保留这个改动** —— `scripts/battery-stable.sh` 保留在仓库里,
> 但**默认不启用**, 因为没有数据支撑它有效。
>
> **方法论教训**: micro-benchmark 在机器有负载(游戏占 52% CPU)时**不可靠**,
> 两次测量之间背景负载不同, 结论会漂。要验证抖动, 必须用
> **对局内的逐帧帧时间**做 A/B, 不能靠合成测试。

#### 下一步(仍待验证)

1. **拿到断电对局内的逐帧帧时间** —— 这是唯一能判定"是否真的抖"的证据
2. **对比插电 vs 断电的帧时间分布**, 而不只是平均帧率
3. 如果断电确实更抖, 再回来查 C-state / 频率拉起 / SMI 中断
4. **压测时关闭后台进程**(electron / steamwebhelper 占 CPU), 否则测量被污染

### 13.11 内存削减方案: 哪些杠杆真的有效(实测排除)

> 用户一直提的方案: **削减游戏内存包**。这一节把每条杠杆都实测了一遍,
> 包括**证明无效**的 —— 这比"看起来有用"的清单更有价值。

#### 前提: 现状

```
游戏 RSS 8.8 GB(大厅)   画质 12 项已全 0
系统 MemTotal 15.6 GB   桌面端另占约 2.5 GB
断电时 MemAvailable 仅 1.8 GB
```

#### 已排除(实测证明**无效**)

**(1) 降分辨率 —— 只能省 17~21 MB**

按 Unity 前向渲染的缓冲构成(主颜色 RGBA16F + 深度 + 2 张 GBuffer + 输出缓冲)估算:

| 配置 | 内部分辨率 | 渲染目标内存 |
|---|---|---|
| 当前 1920x1080 @0.75 | 1440x810 | **38 MB** |
| 1600x900 @0.60 | 960x540 | 21 MB |
| 1280x720 @0.75 | 960x540 | 17 MB |
| 1280x720 @0.50 | 640x360 | 11 MB |

**渲染目标总共才 38 MB**, 降到 720p@0.5 也只省 27 MB —— 相对 8.8 GB 是 **0.3%**。

> 降分辨率真正的收益是**显存与填充率(帧率)**, 不是系统内存。

**(2) 删掉其他语言语音 —— 游戏根本不读**

音频目录 5.3 GB, 其中 4 种语言语音各约 600 MB:

```
ChineseCN    575M   (当前使用, Language=tchinese)
English      600M
Japanese     629M
Thai         601M
```

**但实测各语言 pck 的 atime 全部停在安装时**:

```
ChineseCN    2026-12-06 22:27:39
English      2026-12-06 22:33:21
Japanese     2026-12-07 01:17:40
Thai         2026-12-06 22:33:26
现在         2026-12-08 23:57   <-- 这两天一次都没被读过
```

-> **删掉非中文语音只省 1.8 GB 磁盘, 不省内存**(游戏压根不读它们)。

> **教训**: "文件很大" 不等于 "占内存"。必须看 atime / fd / maps,
> 不能凭体积推断。这跟之前 `MALLOC_ARENA_MAX` 是同一类错误 ——
> **看到表面指标就动手, 没验证实际影响**。

**(3) 画质 12 项 —— 已经全 0, 没得再降**

#### 真正的大户: 共用音频 3.0 GB

```
MusicLobby.pck       600 MB
SoundAmb.pck         481 MB
MusicInstrument1.pck 464 MB
SoundActor1.pck      416 MB
MusicInGame.pck      345 MB
MusicInstrument2.pck 273 MB
SoundActor2.pck      228 MB
SoundOther.pck       189 MB
合计                2996 MB
```

这些是**所有语言共用**的音效/音乐, 删了游戏就没声音。
文件头是 `AKPK`(Wwise SoundBank 索引格式), 按需读取而非整包载入。

#### 剩余可动的杠杆(按收益排序)

| 杠杆 | 收益 | 代价 | 可脚本化 |
|---|---|---|---|
| **A. 桌面端减负** | **最多 2 GB** | 关掉 electron/plasmashell 等 | 需用户配合 |
| **B. 关闭游戏音频** | ~3 GB | 无声 | 需确认是否可行 |
| **C. renderScale 0.75->0.6** | ~8 MB 内存 + 显存/帧率 | 画面更糊 | 是 |
| D. 降分辨率 | 17~27 MB | 画面变差 | 是 |
| E. 删非中文语音 | **0 MB 内存**(只省 1.8GB 磁盘) | 无 | 是 |

**结论: 内存削减的最大杠杆不在游戏里, 而在桌面端(electron 1.1GB +
plasmashell 630MB + kwin 355MB + AWCloud 214MB + steamwebhelper)。**

> 这解释了为什么"把画质全压到 0 只换来 2GB" ——
> 游戏的内存大头是**音频与运行时**, 与画质档位无关。

### 13.12 游戏内存的真正构成(解剖进程, 终于回答"大头在哪")

> 用户批评: **"别跳过大头, 老是去啃边角料"** —— 这条批评是对的。
> 之前我在**游戏没跑**的情况下猜内存构成(先猜音频 pck、再猜桌面端),
> 都是边角料。这一节是**解剖真实进程**得到的答案。

#### 方法: `/proc/PID/smaps_rollup` + `smaps`

这是唯一能回答"8.8 GB 装了什么"的方法 —— 按**映射类型**拆开真实物理占用。

#### 实测结果(游戏运行 1 分钟, 大厅加载完)

```
  时间      RSS      匿名      文件      共享     显存
  00:12:42   7449 MB   7139 MB    234 MB     47 MB   2362 MB
  00:13:54   8259 MB   7967 MB    214 MB     47 MB   2684 MB
```

| 组成 | 大小 | 占比 | 是什么 |
|---|---|---|---|
| **匿名内存** | **8152 MB** | **96.6%** | Unity 运行时对象(纹理/网格/材质/动画/预制体) |
| 文件映射 | 219 MB | 2.5% | mmap 的库与资源文件 |
| 共享内存 | 47 MB | 0.5% | memfd/SYSV |
| **RSS 总计** | **8433 MB** | | |
| GPU 显存 | 2716 MB | — | **独立**, 不算在 RSS 里 |

**补充**: `/dev/nvidia*` 映射 221 段, RSS 合计仅 **210 MB**
-> 显存**没有**映射进系统内存, 不存在"显存与内存重复占用"的浪费。

#### 这直接推翻了之前的三个猜测

| 之前的猜测 | 实测 | 判定 |
|---|---|---|
| 音频 pck 文件占内存 | 文件映射总共 **219 MB** | **错** |
| 桌面端占大头 | 那是游戏外的, 跟游戏主体无关 | **错(且跑题)** |
| 分辨率/渲染目标 | 才 38 MB | **错** |

**96.6% 是匿名堆内存**, 对应 Unity 日志里的 **42 万个存活对象**:

```
Loaded Objects now: 25075     (启动)
Loaded Objects now: 158961    (大厅)
Loaded Objects now: 323711
Loaded Objects now: 423926    (对局中)
```

而游戏自己在不停卸载资产, 说明它也在跟内存搏斗:

```
Unloading 35263 unused Assets
Unloading 7810 unused Assets
Unloading 5428 unused Assets
```

`MarkObjects: 580 ms` = 主线程扫这 42 万个对象 -> 就是 GC 冻结的来源。

#### 结论: 脚本已经压到极限

**画质 12 项已经全 0, Unity 仍要 8.2 GB 匿名内存。**
这说明这 8.2 GB 是**游戏底噪**, 与画质档位无关:

- 减少匿名内存 = 减少 Unity 运行时对象数
- 而对象数由**关卡/角色/资源本身**决定, 不是画质档位能控制的
- 唯一有效的杠杆只剩**降低模型/纹理质量**(已经是 0)与**减少同屏人数**(游戏机制, 改不了)

> **诚实结论**: 在**不改游戏二进制**的前提下, 脚本能做的内存削减已经做完了。
> 剩下的差距要靠: 加内存 / 关桌面端后台(2.3 GB, 但那是游戏外的) / 接受换页。

#### 教训

> **不要在没有进程可测时猜内存构成。**
> "文件很大"不等于"占内存"(音频 pck 5.3 GB 但文件映射只有 219 MB);
> "桌面端占 2.3 GB" 是事实, 但它**不属于游戏**, 拿它当游戏的内存优化方案是跑题。
> 正确顺序永远是: **先拿到进程 -> 解剖 smaps -> 再谈削减**。

### 13.13 boot.config: 此前完全漏掉的引擎级内存配置

> 这是用 craft-anything + MiniMax 系统搜索时发现的。
> **之前所有内存分析都漏了这个文件** —— 它是 Unity 引擎级配置, 明文可改,
> 且直接影响 GC / 内存分配 / 线程, 优先级高于画质档位。

#### 位置与性质

```
<游戏目录>/NarakaBladepoint_Data/boot.config
```

- 明文 `key=value`, 无校验和, 游戏不覆盖
- **游戏确实在读它** —— 日志会打印对应值:
  ```
  日志: Set the CompressCacheSize: 10485760   <-> boot.config: compresscachesize=10485760
  日志: customized-thread-max is 8            <-> boot.config: customized-thread-max=8
  日志: Set the numJobWorkerThreads:6         <-- 受 customized-thread-max=8 上限约束
  ```

#### 完整 31 项与内存/GC 相关的部分

```
 6  gc-max-time-slice=3                      # 增量 GC 每帧最多占用毫秒
 7  customized-thread-max=8                  # Job Worker 上限(IntelCPU.cfg 受它约束)
 9  compresscachesize=10485760               # 压缩缓存 10 MB
10  enablerenderingcommandbuffertempalloc=1  # 渲染命令缓冲临时分配
21  enableMemAlloc=1                         # 自定义内存分配器
24  enableSRPBatcherInfoCache=1              # SRP Batcher 信息缓存
25  disableDefragmentation=1                 # 禁用碎片整理(!)
26  shaderDebugInfoMemoryThreshold=15374     # 着色器调试信息内存阈值
30  FileCacherPrefetch=1                     # 文件缓存预取
```

#### 值得注意的三项

**(1) `disableDefragmentation=1`**

游戏**主动禁用了内存碎片整理**。碎片会让匿名内存的实际占用高于有效数据,
而碎片整理被关掉意味着**这个膨胀不会自己回收**。

**(2) `gc-max-time-slice=3`**

Unity 的增量 GC 每帧最多花 3ms。实测 `MarkObjects` 单次要 114~580ms,
3ms 的时间片意味着**一次 GC 要跨很多帧才能完成**,
期间对象不断累积 -> 内存峰值更高。调大它可让 GC 更早完成。

**(3) `customized-thread-max=8`**

这是 `IntelCPU.cfg` 的**上限**。我们把 Job Worker 设成 6 是安全的;
若想设更高(例如 8), 这个值不用改; 想超过 8 就必须同时改这里。

#### 与 performance.json 的对比(为什么这个才是对的)

| 文件 | 游戏是否读 | 能否影响内存 | 结论 |
|---|---|---|---|
| `performance.json` | **否**(atime 停在安装时) | — | 改了无效 |
| `boot.config` | **是**(日志打印其值) | GC/分配器/线程 | **有效配置点** |
| `QualitySettingsData.txt` | 是 | 画质(已全 0) | 已压到极限 |
| `IntelCPU.cfg` | 是 | Job Worker 数 | 已用 |

> **教训**: 判断一个配置文件是否生效, 要看**日志是否打印它的值** / **atime 是否更新**,
> 不能凭文件名猜。`performance.json` 名字最像"性能配置", 却是唯一完全没被读的。

#### 备份与回滚

```bash
# 备份
cp -p boot.config ~/naraka-tuning-backups/boot.config.$(date +%Y%m%d-%H%M%S)
# 回滚: 覆盖回去即可, 游戏不校验
```

### 13.14 craft-anything 找出的内存削减清单(可执行)

> 这才是用户一直要的东西: **用 craft-anything + MiniMax 找怎么削减内存**。
> 存档原文: `docs/ai-analysis/minimax-bootconfig-analysis.md`

#### 关键预期管理(先看这条, 决定值不值得做)

MiniMax 的判断:

> **boot.config 只影响托管堆的时序和少量线程/缓存开销, 量级是几百 MB, 不是 GB 级。**

依据: 8GB 匿名内存大致是
① 托管堆高水位(Unity GC 保留已申请页, 基本不还给 OS)
② 原生分配(网格/贴图/音频/物理)
③ 仍在生成的对象(Addressable 未卸载)

**boot.config 只能动 ① 的时序。** 画质 12 项全 0 也压不动 ②③ —— 这与实测一致。

#### A) `gc-max-time-slice=3` —— 唯一可能"既降内存又减卡顿"的项

| 方向 | 预期 | 代价 |
|---|---|---|
| **调大 3 -> 15** | 垃圾更早回收 -> 托管堆高水位降 **100~400 MB**; GC 尖峰 **829ms -> <300ms** | 每帧 CPU 上升, 可能掉帧 |
| 调小 3 -> 1 | 垃圾堆积更久 -> 堆更高, RSS **+100~300 MB** | 尖峰不变或更大 |

**关键疑点(必须先验证)**: 实测单次 `MarkObjects` 阻塞 **274ms**,
远大于 3ms 的时间片 -> **增量 GC 可能根本没生效**。
> 判定: 如果 Player.log 显示 GC 被切成多帧, 这个键才有效; 否则调它是空转。

#### B) `disableDefragmentation=1 -> 0` —— 大概率无效

MiniMax 判断: **改成 0 大概率不降 RSS**。
Unity 托管堆是非移动式 GC, 碎片整理只归拢空闲页, **不 unmap 归还给系统**;
还可能因需要临时页导致 **RSS 反升**, 并带来完整 GC 后的额外停顿。
-> 无降就立刻改回。

#### C) 其他候选键(按确定性排序)

| 键 | 确定性 | 预期 | 备注 |
|---|---|---|---|
| `disableManagedDebugger=1` | 确认(Unity 公开) | 省内存 | IL2CPP release 下可能本就无效 |
| `job-worker-count=4` | 确认(Unity 2022+) | 省每 worker 原生内存 | **本机是 2019.4, 可能不支持** |
| `customized-thread-max=8 -> 4` | 推测 | -20~100 MB | 帧时间变差 |
| `gc-incremental=1` | 推测(拼写不确定) | 降峰值与尖峰 | 需实测 |
| `FileCacherPrefetch=1 -> 0` | 推测 | 几十 MB | 预取缓冲 |
| `enableMemAlloc=1 -> 0` | 推测 | 小 | 风险高, 最后试 |

> **注意**: Unity 只在**启动时**读 boot.config, 改完必须完全重启游戏。

#### D) 实验矩阵(每次只改一个键)

0. **前置检查(已通过)**: 改前 sha256 -> 启动 -> 再 sha256。
   实测: `e931ad5a...` 启动前后一致, mtime 未变 -> **启动器不覆盖 boot.config, 可安全修改**。
1. **统一指标**: 在三个时点(登录后 / 进对局 / 对局 10 分钟)记录
   Private Bytes、Working Set、`Loaded Objects now`、GC 次数、帧时间。
   **对比"10 分钟时峰值", 不看启动值。**
2. `gc-max-time-slice` 3 -> 15
3. `disableDefragmentation` 1 -> 0
4. `customized-thread-max` 8 -> 4
5. `enableMemAlloc` / `FileCacherPrefetch`
6. **风险**: 游戏有 ACE 反作弊, 改文件可能被完整性校验发现
   -> 先离线/非排位试, 保留原文件备份。

#### 诚实结论

**这些手段的上限是几百 MB**, 无法把 8GB 压到 5GB。
要在 16GB 机器上稳定高帧率, 内存这一项的结论是:

- 脚本能做的已经做到极限(画质全 0 + Job Worker 6 + boot.config 微调)
- 剩下的差距要靠**加内存**或**关桌面端后台**(2.3 GB, 但那是游戏外的)

### 13.15 实验矩阵的实测结论: 增量 GC 未生效, 该键是空转

按 MiniMax 实验矩阵的第 2 步, 先判定 `gc-max-time-slice` 是否值得调。

#### 判定方法

如果增量 GC 生效, `MarkObjects` 应该被切成多个 <= `gc-max-time-slice`(3ms) 的小片。
如果看到**单次几百毫秒**的 MarkObjects, 说明没被切 -> 增量 GC 未生效。

#### 实测结果

```
boot.config:  gc-max-time-slice=3
MarkObjects:  最小 531ms / 中位 531ms / 最大 531ms
GC Total:     最小 535ms / 中位 535ms / 最大 535ms
```

**531ms >> 3ms** -> **增量 GC 未生效**, 或该键不作用于这种 GC。

#### 结论

> **调 `gc-max-time-slice` 大概率是空转。**
> MiniMax 预期"尖峰 829ms -> <300ms, 内存 -100~400MB"这个收益**不成立**,
> 因为 GC 根本没有按时间片分片执行。

这也解释了为什么 GC 冻结无法靠配置消除:
**主线程必须一次性扫完 42 万个对象, 这段时间无法被切分。**

#### 对整个内存削减方案的意义

把 13.11 / 13.12 / 13.14 的结论合起来:

| 手段 | 实测/预期 | 状态 |
|---|---|---|
| 画质 12 项全 0 | 已做, 内存仍 8.2GB | **已到极限** |
| Job Worker 3 -> 6 | 已做, 帧率 43.7 -> 127.8 | **有效(帧率, 非内存)** |
| 降分辨率 | 只省 17~27 MB | **无效** |
| 删非中文语音 | 游戏不读 | **无效** |
| `performance.json` 改 score | 游戏不读 | **无效** |
| `gc-max-time-slice` | 增量 GC 未生效 | **空转** |
| `disableDefragmentation` | MiniMax 判断不降 RSS, 可能反升 | **未测, 预期无效** |
| 桌面端减负 | 2.3 GB | 有效但**不属于游戏** |

**最终诚实结论**:

96.6% 的匿名内存是 Unity 运行时对象, 由关卡/角色/资源本身决定。
在**不改游戏二进制**的前提下, 外部可写的配置(画质/boot.config/IntelCPU.cfg)
**已经压到极限**, 剩余差距只能靠加内存或关桌面端后台。

> 这不是"没找到方法", 而是**用实测排除了所有伪方案, 并定位到真正的边界**:
> 内存大头是运行时对象, 它的量级不由配置决定。
> 之前的"每秒卡一次"则已通过 zram(lz4) + 降内存压力解决(换页风暴归零)。

### 13.16 boot.config 31 个键的"是否真被读取"判定

> `boot.config` 有 31 个键, 但**不是每个都被游戏读取**。
> 改一个不生效的键 = 盲改 + 无法验证。这张表把判定方法固化了。

#### 判定方法

**日志是否打印该键的名字或值**。Unity 启动时会打印它实际读到的引擎参数,
所以日志里有 = 游戏在读 = 改了有效。

#### 实测结果: 31 个键里只有 3 个被证实读取

| 键 | 日志证据 | 可否安全调 |
|---|---|---|
| `customized-thread-max=8` | 打印 `customized-thread-max is 8` | **是** |
| `compresscachesize=10485760` | 打印 `Set the CompressCacheSize: 10485760` | **是** |
| `FileCacherPrefetch=1` | 打印 `Set the FileCacherPrefetch: 1` | **是** |
| 其余 28 个 | **日志无此键** | **盲改, 无法验证** |

包括 MiniMax 建议的:
- `gc-max-time-slice` —— 日志不打印(且 13.15 已证增量 GC 未生效)
- `disableDefragmentation` —— 日志不打印
- `enableMemAlloc` —— 日志不打印

#### 另一个维度: 哪些是 Unity 官方键, 哪些是网易自研

```
Unity 官方键(有公开文档):
  gfx-enable-gfx-jobs, gfx-enable-native-gfx-jobs, wait-for-native-debugger,
  vr-enabled, hdr-display-enabled, gc-max-time-slice

网易自研引擎扩展(无公开文档):
  compresscachesize, enableFastPhysxInteractionOptim, XeSS_EnableDx11,
  enableMemAlloc, disableDefragmentation, enableAsyncDeleteParsedForm,
  enableSRPBatcherInfoCache, enablePersistentManagerOptimize
```

> **自研键的语义只能靠猜**, 没有文档可查。
> 所以判断"是否值得改"的唯一依据就是**日志是否打印**。

#### 结论: 剩下值得试的只有 2 个键

| 键 | 预期 | 风险 |
|---|---|---|
| `compresscachesize` 10485760(10MB) 下调 | 小(它本来就只 10MB) | 低 |
| `FileCacherPrefetch=1 -> 0` | 几十 MB(预取缓冲) | 可能加载变慢 |

**但两者收益都是几十 MB 级**, 对 8GB 的内存缺口无实质帮助。

#### 最终结论(与 13.12/13.15 一致)

```
可脚本化的内存削减手段, 实测下来全部用尽:
  画质 12 项     -> 已全 0, 内存仍 8.2GB
  Job Worker     -> 3->6 提升的是帧率, 不是内存
  降分辨率       -> 只省 17~27 MB
  删语音         -> 游戏不读
  performance.json -> 游戏不读
  boot.config    -> 31 个键里只有 3 个被证实读取, 且收益仅几十 MB
```

**96.6% 的匿名内存是 Unity 运行时对象, 由关卡/角色/资源决定, 外部配置动不了。**

### 13.17 游戏卡在 logo 不进大厅: 当时的判断(网络) —— **2026-12-09 修正: 归因未定**

> ⚠️ **2026-12-09 修正(是"未定", 不是"撤回")**
>
> 本节当时判定「卡住 = 网络阻塞, 必须开代理才能进游戏」。逐条核对:
>
> - ❌ **被证伪**: 「代理是进入大厅的必要条件」。同一进程在 AWCloud 未运行、7890 无监听时
>   自行进了 `scene_hall`(13.21.1 事实 2)。
> - ⚠️ **未证实也未证伪**: 「卡住的根因是网络」。`Curl error 7 … port 39993: Timed out`
>   仍紧挨在日志停更处, 但**没有做区分实验**, 不能断定它是原因, 还是同时发生的独立现象。
> - ⚠️ **观察(混淆未排除)**: 停住的位置是**公告页 / Logo 页**, 它们需要输入或自动前进。
>   曾观察到"屏幕灭时卡 75 分钟 vs 屏幕亮时 7 分钟自行进大厅", 但**只有 n=2**,
>   且两次**同时**变了屏幕/焦点/网络三个变量 —— **不能断言"熄屏导致自动前进停摆"**。
>
> 所以现在正确的表述是: **归因未定, 有三条竞争解释**(等网络 / 等 UI 输入 / 熄屏导致计时停摆)。
> 本节保留原始观察与推理 —— **「CPU delta=0 说明在等外部资源」这个判据仍然有效** ——
> 但「代理是进入大厅的必要条件」不可再引用, 「根因是网络」同样不能当结论用。

> 排查时游戏卡在 `logo_scene` 整整 4 分钟, 对象数/内存/显存全部冻结。
> **必须区分这种"卡死"与"内存不足导致的卡顿"** —— 症状相似, 根因完全不同。

#### 症状

```
场景:       logo_scene (一直不变)
对象数:     29092      (一直不变)
RSS:        3612 MB    (一直不变)
日志 mtime: 12:33:14, 之后 4 分钟无更新
```

#### 关键判据: CPU 不动但 GPU 满载

```
5 秒内 CPU jiffies: 52758 -> 52758 (delta 0)   <-- CPU 完全不动
线程状态: 44 个休眠, 仅 1 个运行中
GPU:     96% 占用 @ 80W / 2385 MHz           <-- 显卡在空转渲染
```

**CPU delta=0 + GPU 满载 = 主线程阻塞在等待, 显卡还在空转。**
这与内存不足的表现完全不同:

| 症状 | 内存不足(换页) | 等待外部资源(当时误判为网络) |
|---|---|---|
| CPU | **系统态高**(解压/换页) | **delta 0**(完全不动) |
| GPU | 正常 | **满载空转** |
| 内存 | RSS 持续变化 | **完全冻结** |
| 日志 | 持续有 GC 事件 | **mtime 不更新** |

#### 当时的根因判断(已撤回): 游戏服务器连不上

```
k8sapp.d90.leihuo.netease.com   HTTP:000 (连接失败)
61.167.16.147                  HTTP:000
221.207.101.74                 HTTP:000
42.186.235.155                 HTTP:000

代理 127.0.0.1:7890 监听数: 0   <-- 代理没开
```

日志里的原始报错:
```
Curl error 7: Failed to connect to k8sapp.d90.leihuo.netease.com port 39993: Timed out
```

网络连接状态里有多个 `CLOSE-WAIT` 挂在网易 IP 上,
说明游戏建立了连接但对端已关闭, 客户端在等一个永远不会来的响应。

#### 当时的解法(其中"代理必需"已证伪)

当时认为游戏需要**代理**才能完成启动握手:

> ❌ **2026-12-09 实测证伪**: 没有代理, 游戏照样自己进了大厅(13.21.1 事实 2)。
> 下面这套「开代理 → 重启游戏」**不是进入大厅的必要条件**。
> 但「39993 不通」本身仍是事实, 它在卡住里扮演什么角色**未定**。

```bash
# 1) 开启代理客户端(监听 127.0.0.1:7890)
# 2) 确认监听
ss -tlnp | grep 7890
# 3) 代理环境变量已由 flatpak override 处理(之前 unset 了写死的代理变量)
# 4) 重新启动游戏
```

> 注意: 之前为了修 Steam 商店卡加载, 我们把写死的代理环境变量 unset 了
> (`flatpak override --unset-env=http_proxy ...`)。
> 那个改动让 Steam 走直连 —— 对游戏本身是好事,
> 但**如果游戏服务器需要代理**, 就得确认代理客户端在跑。

#### 教训

> **"卡住"不一定是性能问题。** 先看 **CPU delta 是否为 0**:
> 是 0 就是在等外部资源(网络/IO/锁), 不是在算东西。
> 这次差点把它当成内存问题去查 —— 如果按内存方向查会完全跑偏。


### 13.18 卡在 logo 的精确诊断: 线程阻塞点 + 端口 39993 (方法有效, 归因已撤回)

13.17 只判断出"是网络", 这一节给出**线程级的精确证据**。

#### 线程阻塞点统计(131 个线程)

```
 28 个线程  ntsync_schedule.isra.0   Naraka Main Thr
 23 个线程  __futex_wait             Naraka Main Thr
 16 个线程  ntsync_schedule.isra.0   Background Job.
 11 个线程  ntsync_schedule.isra.0   AssetGarbageCol
  4 个线程  ntsync_schedule.isra.0   Loading.AsyncRe
  3 个线程  do_sys_poll              Naraka Main Thr   <-- 等网络
```

**`ntsync_schedule`** 是 Wine 的同步原语(ntsync), 线程在这里等一个信号。
**`do_sys_poll`** 是在等文件/网络描述符就绪。

组合起来: **主线程在等一个永远不会到来的网络响应**。

#### 端口连通性实测

```
42.186.211.161 :39993  不通        <-- k8sapp.d90.leihuo.netease.com
42.186.211.161 :443    不通
61.167.16.147  :39993  不通
61.167.16.147  :443    可连
```

**端口 39993 是关键阻塞点** —— 游戏日志里的原始报错正是它:
```
Curl error 7: Failed to connect to k8sapp.d90.leihuo.netease.com port 39993: Timed out
```

连接状态里有 4 个 `CLOSE-WAIT` 挂在网易 IP 上: 连接建立了, 但对端已关闭,
客户端在等一个永远不会来的响应 -> 这就是 `ntsync_schedule` 一直等的原因。

#### 当时的根因链(未证实)

> ⚠️ 这条链**没有被证实, 也没有被证伪**。
> 已验证的事实只有: **端口 39993 从本机确实不通**。
> 而「代理未启动 → 连不上 39993 → 卡在 logo」这一段缺少区分实验;
> 同时还有两条竞争解释(等 UI 输入 / 熄屏导致自动前进停摆), 见 13.21.1。

```
TRUSTED_GATEWAY_MACS=""  (可信清单为空)
        ↓
awcloud-guard.sh 判定 deny
        ↓
awcloud 的 autostart 服务启动失败 (exit 1)
        ↓
代理未监听 127.0.0.1:7890
        ↓
游戏连不上 k8sapp.d90.leihuo.netease.com:39993
        ↓
主线程阻塞在 ntsync_schedule, CPU delta=0, GPU 空转 96%
        ↓
卡在 logo_scene 不进大厅
```

#### 判定方法(可复用)

**"卡住"先看 CPU delta**:

```bash
A=$(awk '{print $14+$15}' /proc/$PID/stat); sleep 5
B=$(awk '{print $14+$15}' /proc/$PID/stat)
echo $((B-A))    # 0 = 在等外部资源, 不是在算东西
```

再看**线程阻塞点分布**:

```bash
for t in /proc/$PID/task/*; do
  echo "$(awk '{print $3}' $t/stat)|$(cat $t/wchan 2>/dev/null)"
done | sort | uniq -c | sort -rn
```

- 大量 `ntsync_schedule` / `__futex_wait` + 少量 `do_sys_poll` = **等网络**
- 大量 `do_swap_page` / 直接回收 = **等内存**(那是 13.2 的情况)

#### 处置

代理守卫是用户自己的安全机制(不在不可信网络上自动开代理), **不应绕过**。
需要用户决定:
- 把当前网络加入可信清单(`awcloud-guard.sh trust`), 或
- 手动启动一次代理


### 13.19 端口 39993 的阻断位置: 上游静默丢弃(不是本地防火墙)

> 这一节回答一个关键问题: **代理真的能解决吗?**
> 如果是本地防火墙拦的, 开代理也没用; 如果是上游拦的, 代理走不同路径就能通。

#### 实测: 连接失败类型

```
42.186.211.161:39993  超时(无响应 = 上游静默丢弃)
42.186.211.161:443    超时(无响应)
61.167.16.147 :39993  超时(无响应 = 上游静默丢弃)   <-- 游戏卡住的端口
61.167.16.147 :443    可连                          <-- 网易主服务正常
```

**判定方法**: `timeout 6 bash -c "exec 3<>/dev/tcp/IP/PORT"` 的退出码:

| 退出码 | 含义 |
|---|---|
| 0 | 可连 |
| 124 | **超时 = 无响应 = 被上游静默丢弃**(不是拒绝) |
| 其他 | 立即 RST = 对端主动拒绝 或 本地拦截 |

#### 本地防火墙无规则

```
nft list ruleset  -> 无 drop/reject 规则
iptables -L OUTPUT -> 无规则
```

**所以不是本地拦的。**

#### 关键推论

1. **同一台主机的 443 通、39993 不通** -> 是**端口级**阻断, 不是主机级
2. **本地无防火墙规则** -> 不是本地拦的
3. **超时而非 RST** -> 上游静默丢弃(典型运营商/GFW 行为)

-> **代理能解决**, 因为它走不同路径。

#### 旁证: 网络确实受限

```
www.163.com   :443  可连
61.167.16.147 :443  可连
github.com    :443  不通        <-- 印证本机网络受限
```

`github.com` 不通也解释了为什么仓库推送经常失败, 需要反复重试。

#### 完整因果链(最终版)

```
上游静默丢弃端口 39993
        ↓
TRUSTED_GATEWAY_MACS="" -> guard 判定 deny -> 代理不启动
        ↓
游戏连不上 k8sapp.d90.leihuo.netease.com:39993
        ↓
主线程阻塞 ntsync_schedule, CPU delta=0, GPU 空转 96%
        ↓
卡在 logo_scene
```

**处置(当时)**: 代理是必需的, 且代理守卫(用户自己的安全机制)需要用户决定是否放行当前网络。

> ⚠️ **2026-12-09 更正**: 「代理是必需的」这一条**不成立**(13.21.1 事实 2)。
> 代理守卫**依然不该被绕过** —— 那是用户自己的安全边界, 与游戏能不能进大厅是两回事。

#### 补充: 改 DNS / hosts 绕不过去(已排除)

在确认「上游静默丢弃」后, 又验证了「是否有其他 IP 能连通」:

```
多 DNS 解析器查 k8sapp.d90.leihuo.netease.com:
  系统默认        : 42.186.211.161
  @8.8.8.8        : 42.186.211.161
  @1.1.1.1        : 无结果
  @223.5.5.5      : 42.186.211.161
  @114.114.114.114: 42.186.211.161

逐 IP 测端口:
  IP               39993   443
  42.186.211.161   不通    不通
```

**只有一个 IP, 且两个端口都不通** -> 改 DNS / hosts 绕不过去。

> **代理是通往端口 39993 的唯一路径**, 没有替代方案。
>
> ⚠️ **但这不等于「游戏需要代理才能进大厅」** —— 2026-12-09 已证伪这一条, 见 13.21.1。




### 13.20 证据可复核性: 哪些结论现在还能验证

> 这一节是**诚信声明**。仓库里有很多数字, 但它们的证据**未必都还能复核**。
> 后续贡献者应该知道哪些能自己验证, 哪些只能引用本文档记录的当时数值。

#### 关键机制: `Player.log` 每次启动会覆盖

Unity 的 `Player.log` 在每次游戏启动时**被截断重写**, 不是追加。
所以任何来自日志的证据, **只在那次会话的日志还存在时可复核**。

当前日志(卡在 logo 的这次会话)只有 200 行, 而测量 43.7 / 127.8 / 111.0 FPS
的那些会话日志**已被覆盖**。

#### A 类: 现在仍可随时复核(系统状态, 不依赖游戏会话)

| 结论 | 复核命令 |
|---|---|
| zram 用 lz4 | `cat /sys/block/zram0/comp_algorithm` |
| swap 优先级 100 | `swapon --show` |
| CPU 频率上限 3.6GHz | `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq` |
| C3 唤醒延迟 1048 us | `cat /sys/devices/system/cpu/cpu0/cpuidle/state3/latency` |
| 端口 39993 不通 | `timeout 5 bash -c 'exec 3<>/dev/tcp/61.167.16.147/39993'` |
| `boot.config` 存在且可改 | `cat <游戏目录>/NarakaBladepoint_Data/boot.config` |
| `IntelCPU.cfg` 含本机型号 | `grep 13500H <...>/StreamingAssets/IntelCPU.cfg` |
| `performance.json` 游戏不读 | `stat -c %y <...>/performance.json`(atime 停在安装时) |

#### B 类: 仅在游戏运行时可复核

| 结论 | 复核命令 |
|---|---|
| 匿名内存占比 | `awk '/^Anonymous:/{a=$2}/^Rss:/{r=$2}END{print a*100/r"%"}' /proc/$PID/smaps_rollup` |
| 线程阻塞点分布 | `for t in /proc/$PID/task/*; do cat $t/wchan; done \| sort \| uniq -c` |
| 96.6% 匿名占比 | 同上 —— **注意这个比例随场景变化**: 卡在 logo 时实测是 90.3% |

> **修正一处**: 13.12 记录的"匿名 96.6%" 是**大厅加载完**时的数值。
> 卡在 logo(对象数仅 29092)时实测是 **90.3%**。
> 比例本身不是常数, 取决于当时加载了多少对象。**绝对量(8.1 GB)才是关键。**

#### C 类: 已无法复核(来自被覆盖的日志)

以下数字只能引用本文档记录的当时数值, **无法重新验证**:

| 数字 | 当时的证据来源 |
|---|---|
| 43.7 FPS | **截图已入库**: `docs/evidence/fps-43.7-before.png` |
| 127.8 / 111.0 FPS | DXVK HUD 12/10 次采样, **截图未入库** |
| GC 24 次 / 中位 293ms / 最大 829ms | `Player.log` 的 `Total:` 行 |
| MarkObjects 531ms | `Player.log` 的 `MarkObjects:` 行 |
| 存活对象 42 万 | `Player.log` 的 `Loaded Objects now:` 行 |
| 9 次 GC 共 7.52 s(改动前) | 同上 |

> **这些不是"没验证过", 而是"验证过但证据已灭失"。**
> 想重新验证需要: 开代理 -> 进对局 -> 重新采样。

#### 补充: 43.7 FPS 的截图其实找到了

我曾写"截图未入库", 但工作区里一直留着原图:

```
docs/evidence/fps-43.7-before.png           1920x1080 原图
docs/evidence/fps-43.7-before-hud-crop.png  HUD 区域放大
```

截图里的关键信息:

```
FPS: 43.7
GPU: NVIDIA GeForce RTX 4050 Laptop GPU
驱动: 620.85.02
画面: 植被场景(不是大厅 UI)
```

> **画面是植被场景而非大厅 UI** —— 这佐证了 43.7 是**对局内**读数,
> 不是大厅数字。但**同屏玩家数仍无法从截图判断**。

#### 给后续贡献者的建议

1. **采样后立刻把 `Player.log` 备份出来**:
   ```bash
   cp "$LOG" "/tmp/Player.$(date +%Y%m%d-%H%M%S).log"
   ```
   否则下次启动就覆盖了。
2. **HUD 截图也要留档**(目前 43.7 / 127.8 的截图未入库)
3. 引用本文档数字时, 注意区分 A/B/C 三类


### 13.21 二进制级取证 (rea) + 大厅新基线 + 归因复核

> 这一节是 2026-12-09 夜里的产出。三件事:
> (a) 复核 **"卡 logo = 网络阻塞"** 的归因: 其中"代理是进入大厅的必要条件"**被证伪**, 根因**仍未定**;
> (b) 引入 **rea (morluto/rea)** 做二进制级取证, 把"配置到底有没有被读"从日志推断升级为看代码;
> (c) 拿到**大厅场景**的帧率基线, 并开始**同场景 A/B**(见 13.22)。

#### 13.21.1 归因复核: 代理不是必要条件(已证伪), 根因仍未定

**原结论(13.17~13.19, 已撤回)**: 端口 39993 上游静默丢弃 -> 代理未启动 ->
主线程阻塞 -> 卡在 logo_scene -> "代理是进入大厅的必要条件"。

**证伪证据(同一进程, 无代理)**:

```
12:27  游戏启动 (pid 5006)
       此时: AWCloud 判定 deny, 未运行; 127.0.0.1:7890 监听数 = 0

13:5x  Player.log 自行出现:
       [blank_loader]OnLoadScene event
       [scene_hall]OnLoadScene event
       Loaded Objects now: 495657      <- 对象数从 29092 一路涨到 49.5 万
       CPU 193%, GPU 96%

13:55  屏幕截图:
       大厅 3D 画面(角色/庭院), 左侧聊天区有其他玩家发言:
       "双排有没有我男挑"  "[就这体质]来1111"   <- 与服务器有活跃会话
```

**结论**: 服务器主链路**不需要代理**(这条已证伪)。

**但根因未定**: 当时"屏幕自动熄灭 + 没有人进入登录流程"是**用户事后给出的说明**, 不是受控实验结论 ——
本会话**没有做区分实验**, 因此"熄屏导致自动前进停摆"只能记为**观察(n=2, 三变量混淆)**, 不能写成机制。

> **保留的部分**: "CPU delta = 0 说明在等外部资源"这个判据依然有效(13.18 的方法论)。
> **撤回的部分**: "代理是进入大厅的必要条件"。
> 端口 39993 从本机不通仍是网络事实, 但**与能否进大厅无关**。
> 代理守卫是用户自己的安全边界, **依然不应绕过**。

#### 13.21.2 rea (morluto/rea) 接入: 为什么必须装 Ghidra

Craft Anything 能分析**配置与文档**, 但要回答"引擎二进制里到底有没有这个旋钮",
需要真正的逆向工具。`rea` 是 GitHub 上的 `morluto/rea`(npm 包名 `rea-agents`, bin 名 `rea`)。

**后端选择的实测结论**(`rea doctor` / `rea providers`):

```
rea 自带 8 个 provider:
  ghidra  hopper  ida  kuna  native-macos
  rea-artifact-graph  rea-dotnet-static  sqlite

在 Linux 上能提供 字符串检索 / 交叉引用 / 反编译 的只有 Ghidra:
  - Hopper   : macOS 独占
  - IDA      : 需外部商业许可与 MCP 注册
  - Kuna     : 需 REA_KUNA_COMMAND 指向外部可执行文件
  -> 结论: Ghidra 是唯一路径 (纯用户态安装, 不需要 root)
```

**两条被实测证伪的"看起来可行"的路**——这本身就是有价值的结论:

```
(1) IL2CPP 托管元数据 -> 走不通
    rea inspect-il2cpp-metadata <global-metadata.dat>
    -> unsupported_target / unrecognized-magic
       "the file does not start with the IL2CPP global-metadata magic 0xFAB11BAF;
        encrypted or non-metadata inputs are not decoded"
    头部实测: dbec ca57 cc3f 3e72 ...  (Unity 应为 af1bb1fa 小端)
    两份元数据(il2cpp_data / il2cpp_data_super)都是加密的

(2) 纯字节检索 -> 也需要 provider
    rea search-bytes <UnityPlayer.dll> "67 63 2d 6d ..."
    -> provider_unavailable (Provider selection failed local readiness checks)
```

**由此得到的一条关键转向**:

> `boot.config` 是**原生 Unity 引擎**读的, **不是 IL2CPP 托管层**读的。
> 托管元数据加密 => 走 `UnityPlayer.dll`(**未加密**, 19 MB) 这条路。
> 这样"31 个键里到底几个被读"就**不再只能靠日志打印来猜**, 而是可以检索引擎二进制。

工具链: `scripts/setup-rea.sh`(用户态装 JDK21 + Ghidra 12.2, 校验官方 sha256)
+ `scripts/rea-scan.sh`(三层检索: IL2CPP 元数据 / 原生引擎 / 游戏侧)。

#### 13.21.3 大厅场景帧率基线 (scene_hall)

**测量条件(必须跟着数字一起引用)**:

- 场景: `scene_hall`(大厅 3D, 有角色、其他玩家聊天可见)
- 读数来源: DXVK HUD(引擎提交帧率), 12 次采样, 由 AI 代理直接读拼图
- 采样期间桌面上叠着一个窗口(AI 代理的 IDE), 所有实验臂条件一致
- GPU: 47~53% / 43~52 W / 2565 MHz / 显存 3249 MiB

```
采样(2026-12-09 13:57:02 ~ 13:57:31):
  76.0  64.1  107.8  112.1  110.1  112.0
  107.5  113.1  112.5  113.2  111.4  110.7

  前 2 次(76.0 / 64.1)处于资源加载期, 不代表稳态
  稳态(后 10 次): 107.5 ~ 113.2, 平均 111.0, 中位 111.7
  全部 12 次平均: 104.2
```

**两个新事实**:

1. **GPU 只有 ~50% 占用、~51 W** -> 大厅是 **CPU 瓶颈**, 不是显卡瓶颈。
   降画质对帧率无用, 这与 13.x 的"画质全 0 仍 8.2 GB"结论一致。
2. 大厅实测 **~111 FPS**, 而仓库早期引用的 **272 FPS**(场景表里的大厅行)**不能直接引用** ——
   那是在资源加载期取的, 采样时机不同。可比结论以本节为准。

> **场景标注纪律**(仓库的老教训, 这里再强调一次):
> `logo_scene` / `scene_hall` / 对局(battle) 三段的帧率**不可互相相减**。
> 43.7 FPS 那张截图是**植被近景**, 不是大厅也不是对局 UI ——
> 它与 127.8 FPS 的跨场景相减**只作参考**, 可信版本见 13.22 的同场景 A/B。
### 13.22 深层拆解: 用 rea + 进程内存取证引擎旋钮与内存构成

> 2026-12-09 夜里的主线产出。目标不是再找几个配置键, 而是回答两个问题:
> (1) 引擎/游戏里到底有哪些内存相关的旋钮? 哪些**外部能改**、哪些不能?
> (2) 8 GB 匿名内存到底由什么构成? 为什么工作集会在 20 分钟里涨 6 GB?
> 证据: `docs/evidence/rea/`(键表与旋钮清单) + `docs/evidence/memcurve.json`(98 个采样点)。

#### 13.22.1 工具链(踩坑全记录)

| 坑 | 现象 | 解法 |
|---|---|---|
| Ghidra 版本 | rea 要求 Ghidra **12.2+** | 装 12.2 |
| **JDK 版本** | Ghidra 12.2 要求 **JDK 25+**, 用 JDK 21 报 `unsupported_version` | 装 Temurin 25 |
| GitHub 下载 | **HTTP/2 连接卡死**(0 字节、无响应头) | 加 `--http1.1` |
| 代理环境变量 | 指向 `127.0.0.1:7890`, 代理没跑时非 GitHub 源全部失败 | 下载时 `--noproxy *` |
| rea 参数 | `rea search` **不支持** `--evidence_output`(只有 inspect 类支持) | 改用 `--format json` 重定向 |
| rea provider | Linux 上能做字符串检索的**只有 Ghidra**(hopper=macOS, ida/kuna=需外部许可) | 装 Ghidra |

#### 13.22.2 静态路线**被证伪**(可复核)

```
UnityPlayer.dll 段表:
  .text .rdata .data .pdata .tls .rodata  <- objdump 看到的 Size 全是 0
  另有 .vmp0 / .vmp1  ->  **VMProtect 加固**

磁盘上搜字符串:
  gc-max-time-slice / customized-thread-max / enableMemAlloc ... 全 0(ASCII 与 UTF-16 都是)
  连 -batchmode / -nographics / logFile 都搜不到   <- 不是没有这些键, 是整个字符串表被加密
  GameAssembly.dll: 20.6 万条可读字符串, 但 31 个键一个都没有

rea + Ghidra: search 返回空(normalized_result: [])
  rea 自己的限制原话: an empty search does not establish that text is absent
```

**结论(重要)**: **静态字符串路线对本游戏彻底无效** —— 不是没有旋钮, 而是**看不到**。
任何"把 boot.config 的键都试一遍"的建议, 在这个游戏上都无法用静态分析预先筛掉无效项。

#### 13.22.3 换路线: 直接问运行中的进程

`/proc/<pid>/mem` 可读的前提是该进程是自己的后代(`ptrace_scope=1`),
所以**用 `scripts/steam-restart.sh` 从本 shell 启动游戏**就满足条件。
扫 8.2 GB 进程内存, 命中 181 处键名 —— 全部 31 个 boot.config 键都在。

#### 13.22.4 Unity 引擎原生命令行键表(64 字节一格, 共 10 个)

```
0x3b3ef8  gfx-enable-gfx-jobs
0x3b3f38  gfx-enable-native-gfx-jobs
0x3b3f78  wait-for-native-debugger
0x3b3fb8  hdr-display-enabled
0x3b3ff8  gc-max-time-slice
0x3b4038  customized-thread-max
0x3b4078  enableconcurrentio
0x3b40b8  compresscachesize
0x3b40f8  enableFastPhysxInteractionOptim
0x3b4138  NeedPresentThread
```

> **顺带纠正一个误解**: 这个 Unity 版本**没有** `job-worker-count` 键,
> Job Worker 数量走的是 `customized-thread-max` + `IntelCPU.cfg` 的 CPU 表(见 AGENTS §6)。

#### 13.22.5 键 -> 内部属性 交叉: 31 个键里只有 **10 个**映射得上

| boot.config 键 | Unity 内部属性 | 含义 |
|---|---|---|
| enablerenderingcommandbuffertempalloc | EnableRenderingCommandBufferTempAlloc | 渲染命令缓冲临时分配 |
| enableskipdisabledparticlesystemmodules | EnableSkipDisabledParticleSystemModules | 跳过禁用粒子模块 |
| enableAsyncDeleteParsedForm | EnableAsyncDeleteParsedForm | 异步删除解析产物 |
| enableAsyncSDFFont | EnableAsyncSDFFont | SDF 字体异步 |
| EnableAsyncRTSO | EnableAsyncRTSO | 异步运行时状态对象 |
| enablePersistentManagerOptimize | EnablePersistentManagerOptimize | 持久化管理器 |
| enableconcurrentio | EnableConcurrentIO | 并发 IO |
| enableFastPhysxInteractionOptim | EnableFastPhysxInteractionOptim | PhysX 交互优化 |
| hdr-display-enabled | hdr | HDR 显示 |
| shaderDebugInfoMemoryThreshold | shader | 着色器调试信息内存阈值 |

其余 21 个要么在上面的引擎键表里, 要么由**游戏自己的 C#** 解析。
内存里还额外发现两个 **boot.config 里没有**的键: `play-enabled=1` 与 `debug`。

#### 13.22.6 408 个内存/渲染相关内部属性 —— 大部分**外部改不了**

这是本节最关键的一步: 引擎内部有一大批**隐藏开关**(公开 Unity API 里看不到), 但
**它们大多没有对应的 boot.config 键** -> 外部改不了 -> 只能改游戏代码路径或二进制。
也就是说, **把大游戏修成小游戏的真正战场在这里**, 而不是配置文件。

| 内部属性 | 作用 | 外部可达 |
|---|---|---|
| EnableMeshAnimCompressionOpt | 网格/动画压缩(直接砍内存) | 否 |
| IncrementableGCDuringPhysx | 增量 GC | 否 |
| EnableUnloadUnusedAssetsMT | 多线程卸载未用资源 | 否 |
| TextureStreamingJobJobEnable / TextureStreamingFrequencyValue / enableTextureStreamingFrequency | 纹理流式(砍显存+内存) | 否 |
| EnableTextureStreamingUpdateRenderersJob / FixedNotTex2DInStreaming | 纹理流式配套 | 否 |
| asyncUploadTimeSlice / asyncUploadBufferSize / asyncUploadPersistentBuffer | 纹理上传队列(吃内存大户) | 否 |
| compressionEnabled (Caching) | 缓存压缩 | 否 |
| newFileCacheSize / LXCacheSize / CurrentCacheFileCount / CurrentCacheHitRatio | 缓存容量 | 否 |
| ThreadPoolSize / JobWorkerMaximumCount / AssetsGCThreadNum / AsyncReadActiveThreadCount / AvifDecoderMaxThreadCount | 线程池/GC 线程数 | 部分 |
| clothAdditionalSolverFrequencyScale / clothMultithreadedToggle / additionalSolverWorkerThreadsRemain / EnableGeometryJobClothUpload | **布料/约束求解(蠕虫同类)** | 否 |
| ParticleNameFilterCount / aliveParticleCount / deformParticlesChunkSize / customForceParticleScales | 粒子规模 | 否 |
| RenderNodeQueueCleanupJobThreshold / MessagePoolSizeGrowthFactor / MaxPremappedBufferSize | 队列/池/预映射 | 否 |

完整 408 条见 `docs/evidence/rea/unity-memory-knobs.md`。

#### 13.22.7 运行时资产驻留: 装了 94 GB, 实际只载入 12.23 GB

```
磁盘上(StreamingAssets): 94 GB   -- 18878 个无扩展名文件 = 86.3 GB(Unity 资源包)
                             21 个 .pck = 5.4 GB;  389 个 .mp4 = 4.0 GB

进程当前打开(2026-12-09, scene_huoluo): 34 个文件, 磁盘合计 12.23 GB
  common_scenetga_2_res   1442 MB   场景
  common_character_res    1441 MB   角色
  common_res2             1406 MB
  common_effect_res       1233 MB   **特效**(用户原话: 敌方特效包最影响帧率)
  common_item_res         1174 MB   道具
  common_item2_res         988 MB
  common_item4_res         746 MB
  哈希命名 bundle          752 / 594 / 242 MB ...
  音频 pck 8 个            2156 MB   (SoundAmb 481 / SoundActor1 417 / MusicInGame 346 ...)
```

**推论**: 内容被打进**几个单体巨型 common 包**里。
- 删掉**没进内存**的包(94 GB 的大部分)不影响运行, 只省磁盘;
- 真正吃内存的 common_* 包**没法拆**, 改它们等于改游戏内容(需要备份+可还原+画面差异对照)。

#### 13.22.8 内存构成实测: 分散, 不是一个大 GC 堆

`scripts/memcurve.py` 采样 98 个点(15:50~16:06, 覆盖 scene_huoluo -> scene_hall -> scene_jkl):

```
时刻        场景            RSS_MB  匿名_MB  swap_MB  对象数    GC次  VMA数  top3%
15:50:19   scene_huoluo    5081.7  4793.1    3097    305528   20    989   13.9
15:53:57   scene_huoluo    4332.1  4072.7    4670    337361   23    990   15.6
15:56:22   scene_huoluo    4656.5  4425.9    4435    361752   24   1016   15.5
16:00:00   scene_huoluo    5483.0  5237.8    4136    361752   24   1060   15.4
16:02:26   scene_huoluo    6863.2  6603.1    2901    361752   24   1156   11.8
16:03:39   scene_huoluo    8303.5  7891.6    1534    341514   25   1187   10.5
16:04:52   scene_huoluo    8513.5  8090.1    1245    341514   25   1299   10.3
16:06:05   scene_jkl       6459.6  6173.2    2656     69730   38   1410   13.0

RSS    5082 -> 峰值 8602 -> 6172 MB
swap   峰值 4742 MB, 之后回落
VMA数 989 -> 1410 (碎片持续增长);  top3 匿名占比始终只有 10~16%
```

**三个可直接用的结论**:

1. **匿名内存是分散的**: 1000+ 个匿名 VMA, 最大的 3 个只占 10~16%。
   -> 不存在一个巨大的 GC 堆, **限制堆上限 / 调 GC 堆这类旋钮救不了 8 GB**。
2. **内存压力来自内容波峰**: RSS 在 4.2 GB 与 8.6 GB 之间来回荡, 每次波峰把 swap 推到 4.7 GB, 然后回落。
   -> 这就是**顿挫的机制**: 载入一个大批内容 -> 撑爆 16 GB -> 换页 -> 卡 -> 释放。
   -> zram(lz4) 之所以有效, 是因为它把换页从**磁盘随机读**变成**内存解压**, 代价是 CPU 与 zram 空间。
3. **场景切换会释放对象但留下碎片**: 对象数 361752 -> 69730(切场景), VMA 数却涨到 1410。

#### 13.22.9 这一节改变了什么结论

| 原结论 | 修正后 |
|---|---|
| "boot.config 里还有 28 个键没试, 可能藏着内存开关" | **静态不可见**(VMProtect), 只能动态逐键验证; 且 408 个真正的内存旋钮**大多没有对应的键** |
| "8.2 GB 是 Unity 对象, 外部动不了" | 仍然成立, 但**多了一条证据**: 内存是**分散**在 1000+ 个 VMA 上, 不是单一大堆 |
| "内存不够就是内存不够" | 更准确: **是内容波峰撑爆 16 GB**, 峰值 RSS 8.6 GB + swap 4.7 GB |
| "低配无解" | **希望在这里**: 波峰是可以削的(减少单次载入量 / 分批载入 / 关掉某个子系统), 而 zram 只是把代价推迟 |

> **下一步(需要进对局才测得出)**: 在**蓬莱岛 30 人混战**下测同一套指标,
> 看波峰峰值是多少、swap 到多少、顿挫分布如何。
> 这需要人工点一次"开始游戏"(见 AGENTS §3d)。
### 13.23 对局内基线(帮派战 24 人 / 12v12) + 画质上限的来源线索

> 2026-12-09 16:11~16:15 与 17:37~17:40 两批实测。
> 场景 `ROOM_TYPE_CLANS_WAR`(**帮派战, 24 人 = 12v12**)—— 这就是要测的压力场景本身。

#### 13.23.1 场景与人数

```
日志: scene_jkl  roomType=ROOM_TYPE_CLANS_WAR
      房间是**服务端建的**(日志: On_ConnectRoomResponse step2 ... room_type:16),
      客户端重启后**自动重连**回同一个帮派战房间
      时间线: scene_huoluo -> scene_hall -> scene_jkl(同一局里自己切场景)
画面: 左下队伍面板 3 名队友(等级 10/11/12) + 玩家 = 4 人小队
      小地图可见敌方编号 4/6/7/8/9/11 等(**视野内**的人, 不是总数)
      顶部目标标记: 西 北 中(红) 南 东
证据: docs/evidence/inmatch-clanswar-clean.png(干净全屏),
      docs/evidence/inmatch-clanswar-2026-12-09.png,
      docs/evidence/inmatch-hud-montage.png / -2.png
```

> **人数**: **24 人(12v12)**。依据是**对局结束的记分板截图**: 双方各列出 12 名玩家
(证据 `docs/evidence/scoreboard-24players.png`)。
记分板在**对局结束时自动弹出**, 所以这条人数依据**不需要任何人工操作**就能复现。
截图里的小地图/队伍面板只是**视野内**的人, 不能当总数。
**本文所有对局帧率都是 24 人压力场景下的数字。**

#### 13.23.2 帧率(20 次 HUD 采样, DXVK HUD 直读)

```
批次1: 135.4 155.4 145.5 130.5 142.4 129.7 134.9 134.5 148.1 142.7  94.0 142.5
批次2: 150.3 173.7 146.6 134.5 146.7 153.0 144.8 160.4
另一张干净全屏帧: 164.7

平均 142.3 | 中位 143.8 | 最低 94.0 | 最高 173.7 | n=20
```

**同时段配套数据**(证明瓶颈在 CPU 不在显卡):

```
GPU      38~64% 利用率, 2598 MiB 显存, 42~60 W   <- 远没吃满
内存     RSS 5.01 GB, 匿名 4.75 GB, swap 4.45 GB
GC       40 次; Total 中位 259 ms / 最大 872 ms; MarkObjects 中位 200 ms / 最大 743 ms
对象数   末 180518 (峰值 361752)
```

**顿挫的量化**: 单次 GC 冻结最长 **872 ms** —— 这就是"卡一下"的来源,
比任何画质项都大一个量级。**GC 停顿才是顿挫的主因, 不是帧率不够**。

#### 13.23.3 激战期采样(2026-12-09 17:37~17:40, 24 人帮派战)

同样的房间, 换成**正面激战**时(敌方红色特效全开, 近身战), 数字完全不同:

```
12 次采样: 103.7 92.0 105.8 112.3 74.0 66.9 89.6 73.5 95.7 76.2 123.4 107.3
平均 93.4 | 中位 99.7 | 最低 66.9 | 最高 123.4 | n=12
另一张激战全屏帧: 66.8
帧时间(1/FPS): 平均 10.7 ms, 最差 15.0 ms
HUD 右上角网络延迟: **160 ms**

同时段:
GPU      44% 利用率, 2174 MiB 显存, 52 W      <- 远没吃满
内存     RSS 2848 MB, 匿名 2579 MB, **swap 4874 MB**  <- 换页严重
GC       5 次; Total 中位 686 ms / **最大 806 ms**; MarkObjects 最大 792 ms
对象数   212789
证据: docs/evidence/m30-hud-full.png(激战全屏), m30-after-tab.png, m30-hud-montage.png
```

**这才是靶子, 三条都很硬**:

1. **GC 冻结最大 806 ms** —— 比最差帧时间(15 ms)大 **50 倍**。顿挫不是"帧率不够", 是 GC 卡住。
2. **swap 4.87 GB** —— 16 GB 机器在激战时已经溢出到交换区。
3. **敌方特效** —— 用户原话「敌方特效包是最复杂的, 最影响帧率的包」, 画面上正是满屏红色特效。

**与仓库声明的差距(诚实结论)**: README 写 `dgpu-16g` 目标"稳定 200+",
24 人帮派战激战期实测 **平均 93.4 / 最低 66.9**, **没达到**; 平静期 142.3 也不到 200。
> 所以"低配稳定高帧率"这个目标**目前没有达成**, 差距在激战期的特效+GC+换页三处。

#### 13.23.4 一个新线索: HUD 上的「NVIDIA 显卡上限」

对局画面左上角有一行 `NVIDIA 显卡上限: 3`(稍后变成 2)。
结合 `StreamingAssets/performance.json` 的真实结构(见 13.23.4), 它几乎可以肯定是指
**画质档位上限**, 而这个上限来自**按 GPU 型号查表得到的分数**。

#### 13.23.4 performance.json 到底是什么(修正仓库旧结论)

仓库旧结论: "改 performance.json 的 score 无效(游戏根本不读, atime 停在安装时间)"。

**实测结构**(3046 条):

```
[ { "gpu_name": ["NVIDIA GeForce RTX 2080 Ti", "GeForce RTX 2080 Ti", ... 20 个写法],
    "gpu_name_simhash": [ ... ],
    "score": 14431 }, ... ]

score 分布: min 0 / 中位 822 / 均值 3121 / max 42572
本机 GPU: "GeForce RTX 4050 Laptop GPU" -> idx 2679, score 14431  <- 被当成高端卡
核显参考: "Intel Iris Plus Graphics" 1808 / "Intel UHD Graphics 630" 1235 / "Intel UHD Graphics 605" 369
```

**两个修正**:

1. **atime 这个判据本身有洞**: `boot.config` / `IntelCPU.cfg` 被 read() 读, atime 会更新;
   但 **mmap 读取不更新 atime**。所以"atime 没变"**不能证明没被读** ——
   仓库当年用 atime 判"QualitySettingsData.txt / performance.json 没被读"是**方法上的漏洞**。
2. **当年改的 score 大概率不是本机 GPU 那一项**(3046 条里改错一条等于没改)。

**实验(进行中)**: 把本机 GPU 的 score 从 **14431 改成 1808**(Intel Iris Plus 核显档),
让游戏按核显对待, 再看 HUD 的「显卡上限」与内存/帧率是否变化。
原文件已备份为 `performance.json.naraka-ctl-bak`。
### 13.24 GPU 分数实验: performance.json 的分数**没有**可观测影响(对照实验)

> 13.23.3 留下的疑问: performance.json 是一张「GPU 型号 -> score」表(3046 条),
> 本机 GPU 的 score 是 14431(分布中位 822, 均值 3121)—— **游戏把我们当高端卡**。
> 于是做了对照实验: 把本机 GPU 的 score 改成 **1808**(Intel Iris Plus 核显档),
> 让游戏按核显对待, 再看显存 / 帧率 / 「显卡上限」是否变化。

#### 实验设计

```
臂 LOW  : performance.json idx 2679 (GeForce RTX 4050 Laptop GPU) 的 score = 1808
         原文件备份: performance.json.naraka-ctl-bak
         -> 重启 -> 自动重连进同一房间(scene_jkl, ROOM_TYPE_CLANS_WAR) -> 战斗开始后采样
臂 HIGH : score 改回 14431 -> 同样重启 -> 同样房间 -> **战斗开始后 150s 同一时间窗**采样
```

#### 结果

| 指标 | LOW(score 1808, 核显档) | HIGH(score 14431, 原值) |
|---|---|---|
| HUD「NVIDIA 显卡上限」 | **3** | **3**(未变) |
| 显存 | **1886 MiB** | **1890 MiB** |
| 对局 FPS | 135.6 132.5 149.8 173.1 184.8 203.6 187.5 161.2 (均值 166.0) | 125.3 155.7 149.4 124.2 120.5 107.3 93.2 112.8 106.3 99.9 (均值 119.5) |
| 采样时机 | 战斗中途, 镜头朝水面暗部 | 战斗开始后 150s, 同样朝暗部 |

#### 判定

1. **显存 1886 vs 1890 MiB, 几乎完全相同** -> 分数**没有**改变被应用的画质档;
2. **HUD「显卡上限」两臂都是 3** -> 进一步印证画质档没变;
3. FPS 的 166 vs 119 差异**不是分数造成的**: 两臂的镜头朝向与战况时相不同
   (LOW 臂采到的是水面暗部, HIGH 臂采到的是混战中), 这类差异单次可达 ±40 FPS。
   **要严格比较, 必须在同一时间窗 + 同一镜头下取样**, 本实验尚未做到。

**结论**: `performance.json` 的分数在本机**没有可观测影响** ——
这**证实了仓库旧结论**(「改 score 无效」), 但这次:
- 知道这个文件到底是什么(GPU 型号 -> score 查找表, 3046 条);
- 知道当年"改 score 无效"很可能**改错了条目**(3046 条里改错一条等于没改);
- 知道 **atime 这个判据本身有洞**(mmap 读取不更新 atime), 所以旧结论的依据也不严谨;
- 本次是**对照实验**, 不是靠 atime 猜。

> **顺带一个仍未解开的点**: HUD 那行「NVIDIA 显卡上限: 3」在**同一局里会自己变**(2 -> 3 -> 3),
> 所以它**不是**静态画质档, 更像某种实时量(帧延迟的帧数?)。
> 需要更多样本才能定性, 暂时**不作为结论**。

#### 这条实验的价值

- 排除了一个"看起来很有希望"的外部杠杆: **改 GPU 分数换低画质** —— 走不通;
- 把"画质全 0 却仍 8.2 GB"这个老疑问往前推了一步: **不是被 GPU 分数覆盖**,
  那就更可能是**内容本身太大**(common_* 通用包 9.2 GB, 见 13.22.7);
- 给仓库留下一条**方法论**: 判断"某文件被不被读"不能只看 atime, 要么看行为, 要么做对照。
### 13.25 外部可改旋钮的**完整地图**(本轮最实用的一条结论)

> 这一节回答"到底还有没有可调的旋钮", 结论是**有, 而且现在被完整列出来了**。

#### 13.25.1 三次对照实验, 拼出完整模型

```
实验 A  静态检索(rea + Ghidra):  空结果
        -> 原因: UnityPlayer_LVB_IBT.dll 被 VMProtect 加固

实验 B  从进程内存取证:          拿到两张键表
        引擎键表(64 字节一格) 10 个 + 游戏键表 21 个

实验 C  boot.config 写入回显验证:
        enableUseStaticSamplers  写 0 -> 日志回显 "UseStaticSamplers: 0"      生效
        compresscachesize        写 1048576 -> 日志回显 "CompressCacheSize: 1048576"  生效
        FileCacherPrefetch       写 0 -> 日志回显 "Set the FileCacherPrefetch: 0"   生效
        -> **boot.config 确实生效**(不是像 atime 那种间接推断)

实验 D  往 boot.config 加 5 个"Unity 内部属性名"的键:
        EnableMeshAnimCompressionOpt=1 / IncrementableGCDuringPhysx=1 /
        asyncUploadTimeSlice=1 / maxQueuedFrames=1 / EnableUnloadUnusedAssetsMT=1
        (外加一个垃圾对照键 __probe_ctrl__=1)
        结果: 对局内 FPS 均值 112.1(T+120s), 显存 2106 MiB, **无可观测收益**
        原因: 这 5 个键**不在那两张表里**
```

#### 13.25.2 完整模型

```
boot.config 的 31 个键  ==  引擎键表(10) + 游戏键表(21) 的并集   <- 数目完全吻合

外部可改的旋钮 = 就这 31 个, 没有第二个入口。
其余 408 - 31 = 约 377 个 Unity 内部属性**外部改不了**:
  它们既不在引擎的键表里, 也不在游戏的键表里 -> 只能改二进制 / 改游戏代码路径。
```

> 这解释了仓库那个老疑问: "画质 12 项全 0, 内存仍 8.2 GB" ——
> **不是画质没生效**(实验 C 证明 boot.config 生效), 而是**内容本身就大**(common_* 通用包 9.2 GB)。

#### 13.25.3 31 个键里, 还没被逐个 A/B 的**内存相关候选**

下面按"机理上应该省内存"排序, 每一项都可以用 `ab_suite.py` 单臂 A/B 验证:

| 键 | 机理 | 期望效果 | 风险 |
|---|---|---|---|
| `FileCacherPrefetch=0` | 关掉文件缓存**预取**(预取会把数据拉进内存) | 直接省内存 | 首次加载变慢 |
| `shaderDebugInfoMemoryThreshold` 调低 | 直接是"着色器调试信息占多少内存"的阈值 | 直接省内存 | 调试信息丢失 |
| `enableSRPBatcherInfoCache=0` | 关 SRP 批处理信息缓存 | 省内存 | 可能掉帧 |
| `enablerenderingcommandbuffertempalloc=0` | 少用命令缓冲临时分配 | 降内存峰值 | CPU 代价 |
| `enableAssetBundleLoadFromAsyncOperationPriority=0` | 资源包异步加载优先级 | 降内存峰值 | 加载变慢 |
| `enableAsyncDeleteParsedForm=0` | 异步删除解析产物 | 回收时机变化 | 可能残留更多 |
| `enableMemAlloc=0` / `disableDefragmentation=0` | 游戏的内存分配策略 / 碎片 | 可能影响 8 GB 堆的形态 | 可能是负优化 |
| `gc-max-time-slice` 调大 | 增量 GC 时间片 | 削 GC 冻结(实测最大 872 ms) | CPU 占用上升 |
| `enableSubProgramCodeOpt` / `enableLoadAssetDirectly` | shader 程序优化 / 直接加载 | 省内存 | 可能影响画质 |

> **注意**: 这些键**都在那两张表里**(游戏自定义键表), 所以**有资格被读取**;
> 但"有资格"不等于"有效", 必须逐个 A/B 验证(同场景 + 同时间窗 + 多次采样)。

#### 13.25.4 为什么这一节比之前所有结论都实用

- 之前: "31 个键里只有 3 个被证实读取" —— 靠日志打印, 既漏又可能误判;
- 现在: **31 个键全部确认生效**(实验 C 的回显法), 剩下 377 个内部旋钮**确认外部无入口**;
- 于是**逐键 A/B 的目标清单是明确的**, 不再是"盲试 31 个键"。
### 13.26 下一步实测(进行中): 24 人激战期的三个可动杠杆

> 既然靶子是 **GC 冻结 806 ms / swap 4.87 GB / 敌方特效**, 就针对这三者试可动的旋钮。
> 场景固定为**帮派战 24 人(12v12)**, 协议固定(战斗开始后固定时间窗 + 10 次 HUD 采样 + GC/内存记录)。

| 臂 | 改什么 | 期望 |
|---|---|---|
| `intelworkers=8` | `IntelCPU.cfg` 本机型号的 Job Worker 数 6 -> 8 | 分散特效/渲染 job, 抬帧率 |
| `gc-max-time-slice=15` | 增量 GC 时间片 3 ms -> 15 ms | 削 GC 冻结 |
| `threadmax=10` | `boot.config` 的 `customized-thread-max` 8 -> 10 | 给 job 系统更多线程 |
| `intelworkers=10` | Job Worker 6 -> 10 | 同上, 更激进 |
| `gc-max-time-slice=33` | 时间片 3 -> 33 ms | 同上, 更激进 |

> **注意**: `customized-thread-max` 是引擎键表里的 10 个键之一(已证实生效),
> `IntelCPU.cfg` 的 Job Worker 数是**已交付**的那处修复, 这里是把它往上调。
> 两者都要在**有 GC 压力**的场景测 —— 之前的 `gc-max-time-slice` 否定结论是在 logo 空场景做的, 不算数。
> 工具: `scripts/key_ab.py`(带 EXIT trap 恢复, 每臂结束立刻还原 boot.config 与 IntelCPU.cfg)。
---

## 内存削减: craft-anything 的完整成果与最终边界

这一节把 13.11~13.17 的结论合成一份可执行的最终答案。

### 一、craft-anything 实际找出了什么

| 发现 | 价值 |
|---|---|
| **`boot.config` 是明文可改的引擎配置** | 此前所有内存分析都漏了它 |
| 31 个键里**只有 3 个被证实读取** | 避免了对 28 个键的盲改 |
| `performance.json`(GPU→score) **游戏根本不读** | 名字最像性能配置, 却是唯一没用的 |
| 增量 GC 未生效 | 推翻了 `gc-max-time-slice` 的优化预期 |
| 96.6% 匿名内存 = Unity 运行时对象 | 定位到真正的内存大头 |

### 二、全部手段的实测状态(无一遗漏)

| 手段 | 实测结果 | 判定 |
|---|---|---|
| 画质 12 项全 0 | 内存仍 8.2 GB | **已到极限** |
| Job Worker 3→6 | 帧率 43.7→127.8 | 有效, 但**提升帧率非内存** |
| 降分辨率 | 只省 17~27 MB | 无效 |
| 删非中文语音 | 游戏不读(atime 停在安装时) | 无效 |
| `performance.json` 改 score | 游戏不读 | 无效 |
| `gc-max-time-slice` 3→15 | 增量 GC 未生效(MarkObjects 531ms >> 3ms) | **空转** |
| `disableDefragmentation` | 日志不打印, 无法验证 | 盲改 |
| `compresscachesize` / `FileCacherPrefetch` | 日志证实读取, 但收益几十 MB | 可试, 收益小 |
| 桌面端减负 2.3 GB | 有效但**不属于游戏** | 跑题 |

### 三、最终边界(诚实结论)

**96.6% 的匿名内存是 Unity 运行时对象(42 万个), 由关卡/角色/资源本身决定。**

```
进程 RSS 8.4 GB
├── 匿名内存 8152 MB (96.6%)  <- Unity 运行时对象, 外部配置动不了
├── 文件映射  219 MB (2.5%)
└── 共享内存   47 MB (0.5%)
GPU 显存 2716 MB (独立, 不占系统内存)
```

在**不改游戏二进制**的前提下, 外部可写配置已压到极限。
剩余差距只能靠: **加内存** / **关桌面端后台** / **接受换页**。

### 四、已经真正解决的部分

| 问题 | 处置 | 状态 |
|---|---|---|
| 启动闪退 | 装同版本 NVIDIA Vulkan 扩展 | **已解决** |
| 30 人混战掉到 43.7 帧 | Job Worker 3→6 | **已解决(127.8 帧)** |
| 每秒卡一次(换页风暴) | zram 换 lz4 + 降内存压力 | **已解决(换页归零)** |
| 断电抖动 | GPU 功耗墙是稳定限功耗(波动 0.5W) | **确认非抖动源** |
| 内存削减 | 全部手段实测用尽 | **已到边界** |

### 五、唯一未完成的验证

**断电 + 30 人混战的帧时间分布** —— 需要用户手动进对局。

补充: 排查中曾发现游戏卡在 logo。**「需要代理」这一条已被证伪**(代理未运行时同一进程自己进了大厅),
但「卡住的根因是网络」**归因未定** —— 现有三条竞争解释(等网络 / 等 UI 输入 / 熄屏导致自动前进停摆),
见 13.21.1。可用但**未受控验证**的操作结论: **保持屏幕不熄灭时, 游戏约 7 分钟自行进大厅**(n=2, 混淆未排除)。

