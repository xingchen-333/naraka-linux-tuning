# 环境说明

## 产出方与工具

- **本仓库的作者**: MCode 桌面端里的 Mavis(MiniMax)代理 —— 负责排查、脚本实现、本机实测与提交。
- **craft-anything / fast-anything**: 只是**工具**, 本身不绑定任何 AI。
  craft-anything-cli 可以挂任意已配置的 AI 后端(本机检测到 Codex),
  用来做 triage / report / chat 之类的深度分析; 用哪个后端取决于当时配置了什么。
  fast-anything 同理, 它是"把热点函数改写成 Rust"的工具, 对闭源游戏不适用。
- **给使用者的 AI**: 本仓库是写给 AI 代理读的, 人类请把仓库链接交给自己的 AI, 由它照着 AGENTS.md 执行。
  也就是说, **最终动手的是你自己的 AI**, 本仓库只提供方法、预设与验证脚本。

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
