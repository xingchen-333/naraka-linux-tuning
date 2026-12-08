# AI 代理自检清单: 哪些"看起来生效但其实没生效"

代理交付前逐条核对。这些都是本项目实测踩过的坑。

| # | 现象 | 真因 | 处理 |
|---|---|---|---|
| 1 | 改了配置, 游戏里没变化 | 游戏**启动时**才读配置 | 改完必须重启游戏 |
| 2 | 改了 flatpak 环境变量, 没变化 | 环境在 **Steam 客户端启动时**注入 | 改完必须重启 Steam 客户端 |
| 3 | 配置项写了却被改回去 | 游戏对部分字段做归一化(`preset`/`renderScale`/`upSamplingType`/`frameRateLimit`) | 以**游戏日志打印的生效值**为准: `grep -o '{"preset".*}' Player.log | tail -1` |
| 4 | 游戏启动报 `AppError_16` | 直接 kill 内层进程 → 启动器 `StartGame.exe` 残留, Steam 认为还在运行 | 必须用 `scripts/steam-restart.sh` 启停 |
| 5 | 覆盖层不显示 | flatpak 里 **MangoHud 的库不可见**(flatpak 不允许绑 /usr 下路径) | 用 DXVK 自带 HUD(`DXVK_HUD=1`) |
| 6 | 帧率突然变差 | **电池供电**时 NVIDIA 功耗上限 80W→55W | `scripts/diagnose.sh` 会打印功耗上限, 必须插电 |
| 7 | 游戏跑在核显上(会闪退) | 沙箱缺 NVIDIA Vulkan ICD, 或扩展版本≠内核驱动版本 | 扩展版本必须与 `/proc/driver/nvidia/version` 完全一致 |
| 8 | GameMode 没效果 | flatpak 默认没有 `com.feralinteractive.GameMode` 总线权限 | `flatpak override --user --talk-name=com.feralinteractive.GameMode` |
| 9 | ananicy 规则没生效 | 规则装在 `/etc/ananicy.d/`, 且要 reload | `sudo systemctl restart ananicy-cpp`; 规则只认**精确进程名** |
| 10 | Steam 界面长时间加载 | 客户端启动时搬 3.7GB 着色器缓存 | `EnableShaderBackgroundProcessing=0`; 商店要代理 |
| 11 | 卡顿像"来回读包" | 内存不足 → 页被换出换回 → UE 每次 GC 停 0.15~1.5 秒 | `scripts/memwatch.sh` 看"工作集"列 |
| 12 | 设了帧率上限反而更卡 | 限速器让每帧晚半帧呈现(+5ms), 且卡在边界时帧时间抖 | 延迟优先就别锁; 要帧时间恒定才锁, 且要低于可持续帧率 |

## 交付前必须做的三件事

1. `scripts/diagnose.sh` —— 无 `[X]` 项
2. `scripts/fps-shot.sh` —— 拿到 HUD 帧率截图, 且波动 ≤ ±10%
3. `scripts/audit-secrets.sh` —— 输出"干净, 可以推送"

## 工具链备注

craft-anything(`craft-anything-cli`)可以调用 Codex 做深度分析:
```bash
craft-anything-cli --project /tmp/x.cany --deep --allow-run chat --target AGENTS.md "审阅…"
craft-anything-cli --project /tmp/x.cany --allow-run report --format md --out REPORT.md
```
**前提**: Codex CLI 需要有效登录(`codex login`)。若报
`Failed to refresh token: 403 Forbidden`, 说明登录令牌过期, 先重新登录。
`craft-anything-cli doctor` 可以检查 AI 后端与各种引擎是否就绪。
