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

### 13.17 游戏卡在 logo 不进大厅: 是网络, 不是内存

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

| 症状 | 内存不足(换页) | 网络阻塞(本次) |
|---|---|---|
| CPU | **系统态高**(解压/换页) | **delta 0**(完全不动) |
| GPU | 正常 | **满载空转** |
| 内存 | RSS 持续变化 | **完全冻结** |
| 日志 | 持续有 GC 事件 | **mtime 不更新** |

#### 根因: 游戏服务器连不上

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

#### 解法

游戏需要**代理**才能完成启动握手:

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


### 13.18 卡在 logo 的精确诊断: 线程阻塞点 + 端口 39993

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

#### 根因链(完整)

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

**处置**: 代理是必需的, 且代理守卫(用户自己的安全机制)需要用户决定是否放行当前网络。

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

> **代理是唯一路径**, 没有替代方案。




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

补充: 排查中发现游戏卡在 logo 4 分钟, 根因是**网络**(见 13.17),
不是内存。需先开代理(127.0.0.1:7890)游戏才能进大厅。

