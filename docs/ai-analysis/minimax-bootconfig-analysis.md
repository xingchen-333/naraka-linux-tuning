· Reading the investigation so far…
→ core_session_show
✓ core_session_show: {"active_target":null,"analysis_mode":"deep","clean_room":false,"evidence_not_loaded":0,"evidence_records":0,"host":"linux-x86_64","open":false,"project":null,"
→ core_targets_list
✓ core_targets_list: {"active":null,"targets":[]}
→ core_brief_write
✓ core_brief_write: {"brief":{"constraints":["不推翻用户提供的 9 条实测事实","目标是给出可外部执行的内存削减手段，而不是修改代码","区分确认/推测"],"done_when":"逐项回答 A/B/C/D：每项给出 Unity 官方语义、内存影响、风险、验证实验，并标注确认 vs 推测","purpose"
→ core_plan_update
✓ core_plan_update: {"brief":{"constraints":["不推翻用户提供的 9 条实测事实","目标是给出可外部执行的内存削减手段，而不是修改代码","区分确认/推测"],"done_when":"逐项回答 A/B/C/D：每项给出 Unity 官方语义、内存影响、风险、验证实验，并标注确认 vs 推测","purpose"
→ core_archive_show
✓ core_archive_show: / (directory) holds 0 files in 400 entries (listing cut short by a limit); 0 nested container(s). [ev_b32c2c9cf3fde2f7ab5fdc0665ee8b0d8151b33503ac5a17fe5a4d7b2a4a0a2c]
→ core_archive_show
✓ core_archive_show: mnt (directory) holds 0 files in 0 entries; 0 nested container(s). [ev_33b2e5f84d3301c589e0554761cd2b99c65033ab1be9976a591bdc789f1723a4]
→ list_toolsets
✓ list_toolsets: Listed toolsets
→ enable_toolset
✓ enable_toolset: Enabled Websites
→ web_site_open
! Open a website needs your OK: Open a website runs code or changes a device, so it needs your OK first. (allowed by --allow-run)
✗ web_site_open: the page didn't load: net::ERR_PROXY_CONNECTION_FAILED
→ web_site_open
! Open a website needs your OK: Open a website runs code or changes a device, so it needs your OK first. (allowed by --allow-run)
✗ web_site_open: the page didn't load: net::ERR_PROXY_CONNECTION_FAILED
→ core_archive_show
✓ core_archive_show: data (directory) holds 0 files in 80 entries (listing cut short by a limit); 0 nested container(s). [ev_0da7509a8393b9bd70240684562f9759662096f342383365cad3abd2c688eb74]
→ core_archive_show
✓ core_archive_show: archive (directory) holds 0 files in 80 entries (listing cut short by a limit); 0 nested container(s). [ev_f58c358a4fc66ae33ac9d1de4a35a8cb4dadf9e5193db209b0ce59457bb17e48]
→ core_evidence_show
✓ core_evidence_show: {"not_loaded":0,"records":[{"carries_target_content":false,"confidence":"observed","coverage":{"examined":80,"status":"complete","total":80},"evidence_id":"ev_f
→ core_finding_record
✓ core_finding_record: {"finding_id":"fnd_1","revision":3}
→ core_finding_record
✓ core_finding_record: {"finding_id":"fnd_2","revision":4}
→ core_unknown_add
✓ core_unknown_add: {"domain":"unity-bootconfig","evidence_against":[],"evidence_for":[],"id":"unk_514766b0f1e72546","probes":["目标机 boot.config 全文","Unity 版本（Data/globalgamemanager
→ core_unknown_add
✓ core_unknown_add: {"domain":"memory","evidence_against":[],"evidence_for":[],"id":"unk_77f7f0d67e274579","probes":["VMMap: Heap/Private Data/Direct3D 分项","Private Bytes vs Workin
→ core_plan_update
✓ core_plan_update: {"brief":{"constraints":["不推翻用户提供的 9 条实测事实","目标是给出可外部执行的内存削减手段，而不是修改代码","区分确认/推测"],"done_when":"逐项回答 A/B/C/D：每项给出 Unity 官方语义、内存影响、风险、验证实验，并标注确认 vs 推测","purpose"
→ core_handoff_write
✓ core_handoff_write: {"revision":6}
# 《永劫无间》IL2CPP 外部降内存分析

**前提声明**：本调查主机无游戏安装目录（/mnt 空，/data、/archive 仅无关工程）→ ev_b32c2c9cf3fde2f7ab5fdc0665ee8b0d8151b33503ac5a17fe5a4d7b2a4a0a2c、ev_33b2e5f84d3301c589e0554761cd2b99c65033ab1be9976a591bdc789f1723a4；外网代理不通，Unity 文档无法在线核验（fnd_2）。故：**"确认"= 你的实测事实 + 通行工程常识；其余一律标"推测"，附验证法。**

## 0. 先定预期（决定值不值得做）
确认：匿名 8.15GB；42 万存活对象；画质全 0 无效；GC 24 次、中位 293ms、MarkObjects 占 93%；单次 UnloadUnusedAssets 丢 3.5 万对象。
推测：8GB ≈ ①托管堆高水位（Unity GC 保留已申请页，基本不还给 OS）②原生分配（网格/贴图/音频/物理）③仍在生成的对象（Addressable 未卸载）。**boot.config 只影响 ① 的时序和少量线程/缓存开销，量级是几百 MB，不是 GB 级。** 这是所有实验的基线。

## A) gc-max-time-slice=3
确认：键存在、被读取。
语义（推测，Unity 内部参数无公开文档）：增量 GC 每帧允许的最大工作时间片(ms)。3ms/帧 ≈ 每秒 180ms GC 预算。
- 调大（8~15）：垃圾更早回收 → 托管堆高水位下降（几百 MB 级），829ms 尖峰被切短；代价是每帧 CPU 上升，可能掉帧。总 GC 工作量不变。
- 调小（1/0）：垃圾堆积更久 → 堆更高 → RSS 上升；尖峰不变或更大。
- 关键疑点（推测）：你测到**单次 MarkObjects 274ms 阻塞段**，说明该次 GC 没被切成 ≤3ms 片 → 增量 GC 可能没生效，或此键只作用于增量模式。**判定**：Player.log 若显示 GC 被切成多帧，键才生效；否则调它是空转。

## B) disableDefragmentation=1 → 0
确认：键存在。语义（推测）：GC 堆页整理开关。
结论（推测）：**改成 0 大概率不降 RSS**。Unity 托管堆非移动/压缩式 GC，碎片整理只是归拢空闲页，不 unmap 归还 Windows；还可能需临时页导致 RSS 反升。真实代价是完整 GC 后的额外 CPU 停顿（卡顿）。以 D 的测法判定，无降就立刻改回。

## C) 其他候选键
确认级（Unity 公开命令行中存在）：`disableManagedDebugger=1`（官方说明即为省内存；IL2CPP release 下可能本就无效，收益≈0）；`job-worker-count=4`（2022+，限 job worker，每 worker 原生内存/栈，代价：异步加载变慢）；`force-gfx32`（现代 Unity 已废弃，忽略）。
推测级（拼写不确定，需实测）：`gc-incremental=1`／增量 GC 开关（若能开，可能同时降峰值与尖峰）；堆上限类键（限堆→更频繁 GC，降峰值但加剧卡顿）；`customized-thread-max` 8→4（省线程原生内存/栈，几十 MB 级，代价卡顿）；`enableMemAlloc=1→0`（疑似带元数据/守卫页的分配器，风险高收益低，最后试）；`FileCacherPrefetch=1→0`（预取缓冲，几十 MB 级）；`compresscachesize` 下调（压缩缓存，收益小）。注意 Unity 只在启动时读 boot.config，改完必须完全重启。

## D) 实验矩阵（每次只改一个键）
0. 前置检查：改前 sha256 → 启动一次 → 再 sha256，若被改写说明启动器覆盖，必须改启动器配置。
1. 统一指标：三个时点（登录后/进对局/对局10分钟）记录 Private Bytes 与 Working Set（VMMap 看 Anonymous Private 分项）、Player.log 的 GC 次数与 Loaded Objects 数、RTSS 帧时间。对比"10 分钟时峰值"，不看启动值。
2. gc-max-time-slice 3→15：预期尖峰 829ms→<300ms，匿名内存 -100~400MB（推测）；反向 3→1 预期 +100~300MB。
3. disableDefragmentation 1→0：预期 RSS ±100MB 内（推测）+ 出现额外停顿；无降即回滚。
4. customized-thread-max 8→4：预期 -20~100MB，帧时间变差。
5. enableMemAlloc / FileCacherPrefetch：小额，重点看是否崩溃。
6. 风险：该游戏有 ACE 反作弊，改文件可能被完整性校验发现 → 先离线/非排位试，保留原文件备份。

## 仍未知
Unity 版本、boot.config 全文、启动器是否改写、8GB 中托管堆 vs 原生占比（本机无法测，需目标机 VMMap 分页统计）——见 unk_514766b0f1e72546、unk_77f7f0d67e274579。**若你回传 boot.config 全文与 Player.log 头部，A/C 两节的"推测"可升级为确认。**
[MiniMax: 362748 in / 13075 out]
