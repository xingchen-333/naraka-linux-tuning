· Reading the investigation so far…
→ core_brief_write
✓ core_brief_write: {"brief":{"constraints":["Clean room: no target binary inspected; the user's system was measured by them outside this toolset","No device/host access to the use
→ core_plan_update
✗ core_plan_update: The investigation is at revision 1, not 0.
→ core_plan_update
✓ core_plan_update: {"brief":{"constraints":["Clean room: no target binary inspected; the user's system was measured by them outside this toolset","No device/host access to the use
→ core_hypothesis_record
✓ core_hypothesis_record: {"hypothesis_id":"hyp_1","revision":3}
→ core_hypothesis_record
✓ core_hypothesis_record: {"hypothesis_id":"hyp_2","revision":4}
→ core_hypothesis_record
✓ core_hypothesis_record: {"hypothesis_id":"hyp_3","revision":5}
→ core_unknown_add
✓ core_unknown_add: {"domain":"performance","evidence_against":[],"evidence_for":[],"id":"unk_2af57f5a8c9398f2","probes":["cat /proc/pressure/memory during the fight (full avg10)",
→ core_unknown_add
✓ core_unknown_add: {"domain":"performance","evidence_against":[],"evidence_for":[],"id":"unk_c7e81be4bb466db8","probes":["Per-frame frame-time log with timestamps during the fight
→ core_plan_update
✓ core_plan_update: {"brief":{"constraints":["Clean room: no target binary inspected; the user's system was measured by them outside this toolset","No device/host access to the use
→ core_handoff_write
✓ core_handoff_write: {"revision":7}
# 审阅结论

## 1. 因果链:方向可能反了,而且从未被验证

**① 因果方向反了(最严重)。** 你测的是"**每秒**"的 si。内核没有 1Hz 换页节拍器:kswapd 按水位触发,kcompactd/khugepaged 10s 一次。si 呈每秒规律,只可能是**游戏侧每秒一次的周期性需求**(BR 的 1Hz 服务器 tick、每 tick 的状态应用/资源流式)在驱动物理性换入。**换页是结果,不是原因**。你把"周期性的果"当成了"因"。

**② 量级对不上。** si 峰值 26MB/s,LZ4 解压 ~1GB/s ≈ 26ms CPU/s ≈ 单核 2.6%;1Hz×16ms 的卡顿也才 1.6%。**解压算力造不出肉眼可见的卡顿**。真正吃帧的是分配线程被直接回收阻塞 + zram slot 锁竞争。LZ4 与 ZSTD 单页解压差 ~50µs vs ~120µs,远小于一帧。

**③ 症状从未被验证(硬伤)。** 全篇没有一条"改完后卡顿消失/依旧"的数据,你只验证了 RSS/si 变了。若换页风暴是病因,si→0 必然让卡顿消失;若没有,链条当场作废。**这条不补,后面全是空中楼阁。**

**④ 工作集数字错了 2~3 倍。** VmSwap 是**压缩后**大小:3771MB 压缩 ≈ 7.5GB 解压,真实匿名工作集 ≈ 6302+7500 ≈ **13.8GB**,不是 10.1GB。16GB 装不下 13.8GB 工作集 + Steam + 合成器 + 驱动,你的缺口被低估一半。

**⑤ 只查了系统内存,没查显存。** 4050 Laptop 只有 4GB VRAM,30 人 1080p 极易打满 → DXVK 纹理逐出/重传 → 同样表现为周期性卡顿,与 zram 无关。一条 `nvidia-smi` 就能排除,你没查。

**⑥ OOM 消息只证明"某刻有压力"**,是对齐不了每秒节拍的快照;它说明 zram 已满,不是卡顿成因。

## 2. 画质全 0:代价大,性价比差

12 项全 0 只换 2GB,说明大头根本不在画质项。按性价比:

1. **Steam 客户端 + Overlay(0 画质成本)**:常驻常吃 1~2GB,关 Overlay(Shift+Tab)、关网页助手,省 0.5~1.5GB。
2. **帧率上限 60(0 画质成本,可能更稳)**:127fps 说明 CPU 已近饱和,任何 5ms 抖动都掉帧;限 60 留一半余量。
3. **`vm.swappiness=180~200` + zram 给到 8GB**(0 成本):冷页进 zram 而非页面回收。
4. **分辨率/渲染比例降一档**(同时省显存与带宽)。
5. **只砍显存大户**:阴影距离/级数、植被、后处理、粒子、贴图与各向异性;保留 UI/特效/抗锯齿。
6. **Unity 侧**:GC 堆上限(Boehm/IL2CPP 释放后常不还给 OS,`MALLOC_*` 基本无效)、`streamingMipmapsMemoryBudget`、`backgroundLoadingPriority` 降(削峰不省量)。

先做 1~3 再重测卡顿,别再动画质。

## 3. lz4 换 zstd:数字不可靠,方向可能反

**"2:1 vs 3:1" 是文档值,不是你的数据。** 直接读:`cat /sys/block/zram0/mm_stat`,`orig_data_size/comp_data_size` 就是你的真实压缩比。Unity 匿名页里既有近乎全零的堆页又有已压缩的音视频(≈1:1),总比值很可能只有 1.3~2.2:1。

**取舍本质:** zstd 省**物理内存**,lz4 省**解压延迟**。这台机器稀缺的是物理内存,所以从"少占 RAM"看 **zstd 才是对的**;换 lz4 让更多冷数据留在 RAM 里的 zram,反而更挤、更易触发回收。要消卡顿,先缩工作集,压缩算法是次要变量。另外 lz4 下 zram 需更大容量才能存同样冷数据,容量够不够要一并算。

## 4. 下一步:四个可证伪实验(按序)

**E0(必做)。** 同一图、同一局、同一段混战,记录改前/改后:逐帧帧时间(MangoHud frametime CSV)、每秒 `pgmajfault`、`cat /proc/pressure/memory`。
判据:卡顿秒内 PSI `full` avg10 > 0 → 内存停顿成立;**恒为 0 → 整条链被直接证伪**,§1 到此结束。

**E1.** 逐帧日志统计卡顿间隔:随帧率变化的固定**帧数**间隔 → 渲染循环/流式;固定**墙钟**间隔 → 定时器/网络 tick。

**E2.** 卡顿时 100ms 采样 `for t in /proc/PID/task/*; do cat $t/wchan; done`,再 `perf record -g -p PID -e sched:*` 抓 30s。判据:`do_swap_page`/直接回收 → 换页成因;`futex`/`epoll` → 逻辑或网络。

**E3.** `nvidia-smi --query-gpu=memory.used,memory.total --format=csv -l 1`。used ≥ 95% → 显存问题,回到 §2 第 4/5 项。

**E4.** 单人/训练场测卡顿率;`bpftrace -e 'tracepoint:syscalls:sys_enter_fsync { @=count() }'` 查 1Hz fsync(存档/遥测/Proton prefix 写入的经典元凶)。卡顿率不随场景变化 → 定时器路线。

纪律:一次只改一个变量,同脚本同场景,输出卡顿次数与总卡顿时长做 A/B。

---

**已记录的未决项:** 修复后卡顿是否消失(unk_2af57f5a8c9398f2)、1Hz 是墙钟还是每 N 帧(unk_c7e81be4bb466db8);三个假设(hyp_1/2/3)仍在 testing。
[MiniMax: 77796 in / 17845 out]
