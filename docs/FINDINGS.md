# 实测记录与结论

所有数字都是在 **i5-13500H + RTX 4050 Laptop (80W) + 16GB + CachyOS + Steam Flatpak + Proton Experimental** 上实测的。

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

## 2. 卡顿: 三条独立的链, 都不是"画质不够"

### 2.1 GPU 瓶颈
最高画质档(阴影/SSR/云/模型/纹理/后处理全 2)在 80W 移动卡上跑不满 → 降到 1 档后:
磁盘读 32.3 MB/s → 6.6 MB/s, GC 次数 10 → 1。

### 2.2 内存不够 → UE 垃圾回收停顿(最隐蔽的一条)
游戏工作集(RSS + swap)实测:

| 时机 | RSS | swap | 合计 |
|---|---|---|---|
| 开局 80 秒 | 3584 MB | 682 MB | 4.3 GB |
| 开局 4 分钟 | 6027 MB | 3272 MB | **9.3 GB** |
| 20 分钟后 | 5226 MB | 5149 MB | **10.4 GB** |

UE 日志里每次 GC 的耗时:
```
Unloading 55213 unused Assets to reduce memory usage. Loaded Objects now: 451353.
Total: 799.502800 ms (FindLiveObjects: 71.9ms  MarkObjects: 510.5ms  DeleteObjects: 0.1ms)
```

**0.15 ~ 1.5 秒的主线程冻结**, 且在 18 秒内能连发 7 次(占该时段 19% 的时间)。
这就是"时不时卡一下"的直接来源。根因是 16GB 装不下 10GB 工作集 + 桌面程序,
页被换出又换回(major 缺页)。

### 2.3 电池供电(最容易被忽略)
```
电池 5% 放电中:   NVIDIA "Current Power Limit : 55.00 W"
插电后:           NVIDIA "Current Power Limit : 80.00 W"
```
GPU 算力少 31%, 帧率与帧时间必然变差。**这一条曾让我误判成"配置改动导致变卡"。**

## 3. 帧率与延迟的实测对照

| 配置 | 帧率采样 | 平均 | 最低 |
|---|---|---|---|
| 原始(全最高档, 锁 60, 开帧生成) | 100 / 132 / 140 / 142 / **62.8** / 90 / 102 / 92 | 108 | 62.8 |
| 降档 + 锁 90 + 限速器等 | 78 / 83 / 87 / 85 | 83 | 78 |
| 降档 + 不限帧 + 关帧生成 | 142 / 180 / 183 / 180 / 174 / 138 | **166** | 138.5 |

**锁帧会掉帧率也掉延迟优势**: 限速器让每帧平均晚半帧呈现(约 +5ms),
而且卡在限速边界时帧时间会抖。

## 4. 关于 Reflex(想靠 DX12 换低延迟的人请看)

- **DX11**: UE 引擎直接拒绝 —— `[LowLatency] Only available in Dx12. Disable Lowlatency`
- **DX12**: 走 vkd3d-proton, 但 **vkd3d-proton 没有实现 Reflex**
  (`libvkd3d-1.dll` 里 `low_latency` 字样 0 处);
  UE4 的 Reflex 插件又依赖 NVAPI, 而本机 **整个系统没有任何 NvAPI_ 符号**
  (`libnvidia-glcore/glvkspirv/ml` 全是 0)
- 驱动本身支持 `VK_NV_low_latency2` (revision 3, 沙箱内也可见),
  **DXVK 3 的 `enableNvLowLatency2` 能用**, 但 DXVK 官方说明:
  *"most Unreal Engine 4 games running in D3D11 mode do not work with this path
  because they do not call LatencySleep"*

结论: **切 DX12 在这台机器上拿不到 Reflex, 只会多一层 vkd3d 损耗。**
保持 DX11 更快。

## 5. CPU 温度降频

对局时实测:
```
CPU 频率在 3499 ↔ 4200 MHz 之间来回跳
60 秒内 package 级降频 13 次, core 级 10 次
封装温度 77~87°C
```
把 `scaling_max_freq` 压到 3.6GHz 后:
```
频率稳定在 3529~3600 MHz, core 级降频 0 次, package 级 4 次
温度 74~81°C, 帧率 142~183
```
(代价: 单核性能降 14%, 输入延迟略增; 追求手感可以恢复满速)

## 6. Steam 客户端长时间加载

两个原因:
1. `EnableShaderBackgroundProcessing=1` + `ShaderCacheSize=3695385548`
   → 每次开客户端都在后台搬 3.7GB 着色器缓存(日志: "starting commit from .../shadercache/1203220")
   → 改成 0 后不再发生
2. 国内网络下 Steam 商店/新闻走直连(代理未运行时 proxy 环境变量为空)→ 界面一直等

## 7. 进程调度

```
安装 ananicy 规则后:
  Naraka Main Thr   nice -20
  StartGame.exe     nice -20
  NeacClient.exe    nice +5   (反作弊原本常驻 48% CPU)
```

## 8. 踩过的坑清单

1. **别直接 kill 内层游戏进程** —— 启动器 `StartGame.exe` 会残留, Steam 报 `AppError_16` 拒绝再启动。必须让 Steam 感知退出。
2. **改游戏配置文件有"归一化"** —— 游戏启动时会按 preset 重算部分字段
   (`renderScale`/`upSamplingType`/`frameRateLimit` 会被改回去), 只有画质档位那 12 项是真正生效的;
   **权威判据是游戏日志里的 "当前设置信息是 {...}" 与实际帧率, 不是配置文件本身**。
3. **DXVK 帧生成开关在配置文件里不一定生效**, 实际要看引擎日志。
4. **flatpak 里 MangoHud 的库不可见**(flatpak 不允许绑定 /usr 下的路径), 只能用 DXVK 自带 HUD。
5. **`/sys/module/intel_pstate/parameters/max_perf_pct` 在本机不存在**(intel_pstate active 模式没暴露),
   限频要用 `/sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq`。
6. **游戏自己的 `tempdx12.txt` 是带 MD5 校验的启动器参数标记**, 手改会被当伪造删掉, DX12 切换只能在启动器 UI 里做。
