· Reading the investigation so far…
→ core_session_show
✓ core_session_show: {"active_target":null,"analysis_mode":"clean-room","clean_room":true,"evidence_not_loaded":0,"evidence_records":0,"host":"linux-x86_64","open":false,"project":n
→ core_targets_list
✓ core_targets_list: {"active":null,"targets":[]}
→ core_brief_write
✓ core_brief_write: {"brief":{"constraints":["clean room: 不查看目标内部代码/文件/页面源","只能改明文配置或纯文本表, 不改二进制","中文回答, ≤1200 字, 分节"],"done_when":"给出 3 条排序后的明文开关、1 套可执行二分实验、每条物理开关的原理/预期/验证, 并标注哪些
→ core_plan_update
✓ core_plan_update: {"brief":{"constraints":["clean room: 不查看目标内部代码/文件/页面源","只能改明文配置或纯文本表, 不改二进制","中文回答, ≤1200 字, 分节"],"done_when":"给出 3 条排序后的明文开关、1 套可执行二分实验、每条物理开关的原理/预期/验证, 并标注哪些
→ core_hypothesis_record
✓ core_hypothesis_record: {"hypothesis_id":"hyp_1","revision":3}
→ core_hypothesis_record
✓ core_hypothesis_record: {"hypothesis_id":"hyp_2","revision":4}
→ core_unknown_add
✓ core_unknown_add: {"domain":"config","evidence_against":[],"evidence_for":[],"id":"unk_bf8c7f980e6e7cad","probes":["用户在目标安装目录里检索明文配置中的相关键名(需 Deep mode 或用户自行检查)"],"question":"目标里到
→ core_unknown_add
✓ core_unknown_add: {"domain":"target","evidence_against":[],"evidence_for":[],"id":"unk_3e6f8fbd922a9287","probes":["用户提供进程/文件列表或切 Deep mode 读取构建信息"],"question":"目标是否真的是 Unity 201
→ core_plan_update
✓ core_plan_update: {"brief":{"constraints":["clean room: 不查看目标内部代码/文件/页面源","只能改明文配置或纯文本表, 不改二进制","中文回答, ≤1200 字, 分节"],"done_when":"给出 3 条排序后的明文开关、1 套可执行二分实验、每条物理开关的原理/预期/验证, 并标注哪些
→ core_handoff_write
✓ core_handoff_write: {"revision":6}
## 前提（推断）
你的数据把瓶颈定在**主线程 CPU + 托管 GC**：主线程 84.5%、渲染 53%、GPU 仅 46–64%。所以不该压分辨率/画质总档，而应削主线程与每帧分配。以下键名均为按 Unity 2019.4 惯例的**推断**——我在 clean room，未读目标文件，未产生证据记录（证据为空），落地前需你在目标里确认键存在。

## 1. 下一批明文开关（按预期收益）

**1) 战斗 UI / 特效档位（游戏自有明文画质表）** — 关掉伤害数字、命中特效、击杀播报、头像/缩略图、观战 UI、称号展示。原理：uGUI Canvas 重建在主线程，每次刷新伴随托管分配 → 同时压主线程和 GC 触发率。预期：主线程 -5~10%，GC 次数再降一档。验证：同图同人数 10 分钟，记录 GC.Collect 次数/总暂停、帧时 99 分位。

**2) 物理交互半径 + 远端玩家物理代理 LOD（明文网络/物理表）** — 见第 3 节，30 人贴身时收益最大。

**3) boot.config：`job-worker-count=10`（13500H 共 14 线程）与 `gfx-enable-gfx-jobs=1`** — 原理：Job 把 Animator/物理部分移出主线程，Gfx Jobs 并行化渲染线程录制。预期有限（主线程若不等 Job 则≈0）。风险：与渲染线程抢 worker。验证：两项单独开，看主线程%与 worker 占用。

先花 5 分钟确认（非收益项）：帧率上限/垂直同步、动态分辨率、是否已有可读画质预设。

## 2. 存活对象数是不是 GC 冻结根因：二分实验

先看已有数据：存活只降 19%，冻结总时长却从 67.7s 降到 0.86s（-78 倍）。若暂停 ∝ 存活集，19% 不该带来 78 倍 → 更可能是**分配速率/GC 触发频率**（或原生堆压力），不是存活数。实验要把 L（存活数）、A（每帧托管分配字节）、C（GC 次数）、T（总暂停）分开测。

1. 固定量表：同 map、同 30 人、同 10 分钟窗口、同对局阶段；你的 540,840 计数法全程不变；每组 ≥3 局取中位数。
2. 按明文配置**分组关功能**（UI / 特效 / 动画 / 网络同步），每组单独关，重测 L、A、C、T。
3. 判据：某组使 L 降 ≥40% 而 T 不降 → 否定“存活数根因”；L↓ 与 T↓ 呈稳定斜率 → 支持。
4. **切分配源**：只关瞬时生成物（伤害数字、命中特效、掉落提示），预期 L 变化小而 A、C 大降 → 支持“churn 根因”。
5. A→B→A 交替、同图同人数，排除对局差异。
6. 旁证：Unity 2019.4 无增量 GC；若长暂停伴随 L 不大，嫌疑转向大块分配/原生堆。

## 3. O(n²) 物理的等价开关（不改代码）

- **远端物理代理 LOD / 交互距离**：远端玩家碰撞体降级或关闭 → 参与窄相的 n 变小，n²→n′²。预期贴身战物理段 -30~60%。验证：物理线程时间占比 + 录像比对穿模。
- **玩家间碰撞/推挤开关**：关掉玩家-玩家窄相与求解，保留环境碰撞 → 贴身时物理段最大幅下降，代价穿模。
- **Ragdoll / 布料 / 挂件物理**：死亡后远端不启用刚体链 → 活跃刚体数大降。验证：活跃刚体数与每帧物理时间。
- **物理步频（仅当明文可调）**：物理时间 ∝ 步数，60→40Hz 省约 33%。注意 2019.4 的 fixedDeltaTime 在 TimeManager.asset（二进制），游戏自有表里没有对应项就不可用。
- **网络兴趣管理（服务器明文）**：远处玩家不同步物理/动画 → 降 n；收益有限但真实。

**不可脚本化（仅说明）**：碰撞体简化（资产）、broadphase 类型与碰撞矩阵（项目设置）、物理体池（需代码）——本是最强杠杆但都不在明文范围。

## 陷阱
若目标真是《永劫无间》PC 正式版，它是 Unreal Engine 4 而非 Unity，键名要换成 GameUserSettings.ini / Engine.ini，GC 思路也不同——请确认目标或切 Deep mode让我读文件。另：帧率上限与垂直同步会掩盖 CPU 瓶颈，测量前先确认。
[MiniMax: 67652 in / 13036 out]
