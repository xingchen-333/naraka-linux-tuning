# 环境说明

## 主力 AI

- **Codex**(craft-anything 后端, `agent_cli`, model=codex) —— 负责深度分析与报告生成
- **MCode / MiniMax(本仓库由 Mavis 代理在 MiniMax Code 桌面端协作产出)** —— 负责排查、脚本实现与实测
- 两者配合方式: Codex 提供 `craft-anything-cli triage/report/chat` 能力,
  Mavis 负责本机实测(帧率、内存、GC 停顿、供电)、脚本落地与提交

## 本机(采集实测数据的机器)

| 项 | 值 |
|---|---|
| 系统 | CachyOS, kernel 6.18.66-2-cachyos-lts |
| 桌面 | KDE Plasma / Wayland (wayland-1, XWayland) |
| CPU | Intel Core i5-13500H (4P+8E) |
| GPU | NVIDIA GeForce RTX 4050 Laptop (AD107M, 80W 功耗墙) + Intel Iris Xe 核显 |
| 内存 | 16 GB (实测 15.6 GiB) + zram 15.2 GB (zstd, swappiness 150) |
| Steam | Flatpak (com.valvesoftware.Steam) |
| Proton | Proton Experimental (DXVK 3.x / vkd3d-proton) |
| 显卡驱动 | 620.85.02 (NVIDIA open 内核模块) |
| 电源 | 插电 (电池供电时 GPU 功耗上限掉到 55W) |

## 测试环境 / 可复现步骤

```bash
# 1) 取证
scripts/diagnose.sh          # 显卡归属、供电、内存、GC 停顿
scripts/fps-shot.sh          # 帧率 HUD 截图
# 2) 改配置(只走预设, 不要手改游戏内画质)
./install.sh --preset balanced
# 3) 重启 Steam 客户端, 用 scripts/steam-restart.sh 起游戏
# 4) 取生效配置
grep -o '{"preset".*}' "<prefix>/pfx/drive_c/users/steamuser/AppData/LocalLow/24Entertainment/Naraka/Player.log" | tail -1
```

## 目标机器(8GB 核显轻薄本)

```
./install.sh --preset ultra-low
# 再手动在游戏里关闭"其他玩家服装/武器特效"
scripts/memwatch.sh          # 盯"工作集"列, 目标 <= 6000MB
```
