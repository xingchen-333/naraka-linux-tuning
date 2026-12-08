# AI 交付前检查清单

> 每一条都是本项目**真实踩过**的坑, 不是假想。
> 详细解释见 [`docs/REASONING.md`](REASONING.md) 与 [`docs/FINDINGS.md`](FINDINGS.md)。

---

## 1. "看起来生效但实际无效"的坑 (12 条)

| # | 做法 | 为什么无效 | 怎么验证 |
|---|---|---|---|
| 1 | 用 `Player.log` 帧计数器在大厅取样当对局帧率 | 场景错配: 大厅 272 FPS, 对局 43.7 FPS | 看 `scenes.py timeline` 的场景标志 |
| 2 | `MALLOC_ARENA_MAX=2` 省内存 | glibc arena 锁竞争, 16 线程基准慢 16.8 倍 | 基准测试对比 default |
| 3 | 切 DX12 换 Reflex | vkd3d-proton 无 Reflex 实现 | grep low_latency in libvkd3d-1.dll -> 0 处 |
| 4 | `/sys/module/intel_pstate/parameters/max_perf_pct` 限频 | intel_pstate active 模式不暴露 | cat 该文件 -> No such file |
| 5 | flatpak 里绑定 `/usr/lib/mangohud` | flatpak 保留 `/usr`, 路径被预订 | 报 "路径 /usr 已被 Flatpak 预订" |
| 6 | 手改 `tempdx12.txt` 切 DX12 | 带 MD5 校验, 被判伪造删除 | 文件消失 |
| 7 | 改 `renderScale`/`frameRateLimit` 就完事 | 游戏启动时按 preset 重算这些字段 | 看日志里的生效值 |
| 8 | 手动改游戏内画质菜单 | 游戏退出时把菜单值写回配置 | `QualitySettingsData.txt` 变了 |
| 9 | 看到 VSZ 31GB 就去"省内存" | 那是 Wine 64 位地址空间预留, RSS 只有 5.9GB | 对比 RSS 而不是 VSZ |
| 10 | `/sys` 写 CPU 频率就完事 | **重启即失效** | 装 systemd 服务 |
| 11 | tesseract OCR 读 DXVK HUD | 描边点阵字体, 实测 100% 失败 | 改用截图拼接让 AI 读图 |
| 12 | `pkill -f "steamrt64/steam"` | 会匹配到自身命令行 | 用 `[s]teamrt64/steam` 括号技巧 |

---

## 2. 交付前必做的三件事

### (1) 分场景取证, 并在报告里写明场景

任何帧率数字都必须带这三个限定:

    [场景: map_id 4900006] [人数: 游戏日志不记录, 需人工确认] [方法: DXVK HUD 直读, 12 次采样]

不允许只写 "实测 XXX FPS"。

### (2) 核对游戏实际生效值, 而不是核对配置文件

    LOG="<prefix>/pfx/drive_c/users/steamuser/AppData/LocalLow/24Entertainment/Naraka/Player.log"
    grep -o '{"preset".*}' "$LOG" | tail -1                  # 画质生效值
    grep -o 'numJobWorkerThreads:[0-9]*' "$LOG" | head -1    # 线程数生效值
    grep -c 'device removed' "$LOG"                          # 闪退计数, 必须是 0

### (3) 隐私自检

    scripts/audit-secrets.sh

必须全绿: 无令牌 / 密钥 / 邮箱 / 家目录绝对路径 / 提交历史泄漏。

---

## 3. 改动可回滚性

| 改动 | 回滚方式 |
|---|---|
| `QualitySettingsData.txt` / `dxvk.conf` | `./install.sh --uninstall` (读最新 tuning-backup-*) |
| `IntelCPU.cfg` | 备份在 `tuning-backup-*/IntelCPU.cfg`; 或删掉新增的那一行 |
| flatpak override | `flatpak override --user --reset com.valvesoftware.Steam` |
| ananicy 规则 | `sudo rm /etc/ananicy.d/00-naraka.rules && sudo systemctl restart ananicy-cpp` |
| CPU 频率服务 | `sudo systemctl disable --now naraka-cpufreq.service` |
| Steam 着色器后台预载 | 把 `EnableShaderBackgroundProcessing` 改回 1 |

---

## 4. 报告写作规范 (给 AI 代理)

**必须写**:
- 实测数字 + 场景 + 方法
- 改动前后的**对比表**
- 哪些是**实测**, 哪些是**推演**, 哪些**未验证**

**不许写**:
- 把目标值说成实测值
- 把大厅/加载期数字说成对局数字
- 没有基准测试就宣称"更快"
- 掩盖"只在一台机器、只在一个场景测过"这个事实

> 早期版本正是因为没遵守这条, 在 README 里写了 "实测 250 FPS"(实际是大厅数字),
> 而真实对局只有 43.7 FPS。这个教训已经写进 `docs/REASONING.md` 第 0 节。
