#!/usr/bin/env python3
"""
naraka-linux-tuning / scenes.py
================================
分场景取证器 (scene-aware evidence collector)

为什么需要这个文件
------------------
永劫是 Unity 2019.4 引擎, 同一个可执行文件会跑在完全不同的场景里:

    logo_scene        启动 Logo / 资源预载      -> 帧率毫无意义 (可到 700+)
    scene_hall        大厅 3D (roomType=...)     -> 帧率毫无意义 (可到 270+)
    battle(map_id)    真实对局 (排位/娱乐/蓬莱岛) -> **这才是要优化的数字**

常见的错误测量 (本仓库早期版本就犯过):
  用 Player.log 的 [frame] 计数器在"大厅/加载期"取样, 得到 250~405 FPS,
  然后把它当成"对局帧率"写进 README。
  实际上同一局对局的 HUD 读数只有 40 多 FPS。

本工具的职责
------------
1. 从 Player.log 还原出**场景时间轴** (哪一段是哪个场景)
2. 用 HUD 截图 (DXVK HUD) 读**真实帧率**, 而不是猜
3. 输出**顿挫分布** (GC 冻结时长 / 换页 / 帧时间抖动)
4. 输出**操作延迟**链路分解

用法:
    python3 scripts/scenes.py timeline      # 场景时间轴
    python3 scripts/scenes.py gc            # GC 冻结统计 (顿挫)
    python3 scripts/scenes.py hud           # 抓 HUD 截图 + OCR 帧率
    python3 scripts/scenes.py latency       # 操作延迟链路分解
    python3 scripts/scenes.py all           # 全套
"""

import json
import os
import re
import statistics
import subprocess
import sys
import time
from datetime import datetime, timedelta

STEAM_FLATPAK = os.path.expanduser("~/.var/app/com.valvesoftware.Steam/.local/share/Steam")
COMPAT = os.path.join(STEAM_FLATPAK, "steamapps/compatdata/1203220")
LOG = os.path.join(
    COMPAT, "pfx/drive_c/users/steamuser/AppData/LocalLow/24Entertainment/Naraka/Player.log"
)

# 日志时间戳里秒可能是一位数 (12:11:6), 所以用 {1,2}
TS = re.compile(
    r"\[\s*(\d{4})-(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2}):(\d{1,2})\s*\]"
    r"\s*\[\s*(\d+)\s*\]"
)
GC_TOTAL = re.compile(r"^Total:\s+([\d.]+) ms", re.M)


def read_log():
    if not os.path.exists(LOG):
        sys.exit("找不到 Player.log: %s" % LOG)
    with open(LOG, encoding="utf-8", errors="replace") as f:
        return f.read().splitlines()


def parse_points(lines):
    """返回 [(datetime, frame, line_index)]"""
    pts = []
    for i, l in enumerate(lines):
        m = TS.search(l)
        if m:
            y, mo, d, h, mi, s, fr = map(int, m.groups())
            pts.append((datetime(y, mo, d, h, mi, s), fr, i))
    return pts


def scene_events(lines):
    """从日志还原场景切换事件"""
    ev = []
    for i, l in enumerate(lines):
        if "EnvDebug] OnEnable" in l and "scene=" in l:
            m = re.search(r"scene=(\S+)", l)
            r = re.search(r"roomType=(\S+)", l)
            ev.append((i, "scene", m.group(1) if m else "?", r.group(1) if r else ""))
        elif "StartLoadBattleScenePacket" in l:
            m = re.search(r"map_id:\s*(\d+)", l)
            ev.append((i, "battle_load", m.group(1) if m else "?", ""))
        elif "On_ConnectRoomResponse" in l and "ip:1" in l:
            m = re.search(r"room_type:(\d+)", l)
            ev.append((i, "room_join", m.group(1) if m else "?", ""))
    return ev


def cmd_timeline(lines):
    pts = parse_points(lines)
    ev = scene_events(lines)
    print("=" * 74)
    print("场景时间轴  (日志时钟; 本机比日志快 8 小时)")
    print("=" * 74)
    for i, kind, a, b in ev:
        # 找到该行对应的时间戳
        ts = next((p[0] for p in pts if p[2] == i), None)
        tstr = ts.strftime("%H:%M:%S") if ts else "?"
        extra = (" roomType=%s" % b) if b else ""
        print("  %-8s  line %-5d %s  %s%s" % (kind, i, tstr, a, extra))
    print()
    print("各段平均帧率 (由 [frame] 计数器推导 —— 只用于看**相对**负载, 不可当作对局帧率)")
    print("-" * 74)
    prev = None
    for i, kind, a, b in ev:
        seg = [p for p in pts if prev is not None and prev < p[2] <= i]
        if len(seg) > 1:
            dt = (seg[-1][0] - seg[0][0]).total_seconds()
            df = seg[-1][1] - seg[0][1]
            fps = df / dt if dt > 0 else 0
            print("  %-22s -> %-22s %7.1f FPS  (%d 帧 / %d 秒)"
                  % (prev_kind if prev_kind else "start", a, fps, df, dt))
        prev, prev_kind = i, a
    print()
    print("!! 重要: 上面的 FPS 若落在 logo_scene / scene_hall 区间, 它**不是**对局帧率。")
    print("   对局帧率必须用 HUD 读数 (scripts/scenes.py hud) 或在 battle 段内取样。")


def cmd_gc(lines):
    """GC 冻结 = 顿挫的直接来源"""
    pts = parse_points(lines)
    ev = scene_events(lines)
    # 找出最后一个 battle_load 的行号 -> 之后的都是"当前对局"
    battles = [i for i, k, a, b in ev if k == "battle_load"]
    lo = battles[-1] if battles else 0
    txt = "\n".join(lines[lo:])
    tot = [float(x) for x in GC_TOTAL.findall(txt)]
    print("=" * 74)
    print("顿挫来源: Unity GC / UnloadUnusedAssets 主线程冻结")
    print("=" * 74)
    print("统计区间: 当前对局 (line %d 起)" % lo)
    if not tot:
        print("  (无 GC 事件)")
        return
    ss = sorted(tot)
    print("  事件数        : %d" % len(tot))
    print("  总冻结时长    : %.2f s" % (sum(tot) / 1000))
    print("  平均          : %.0f ms" % (sum(tot) / len(tot)))
    print("  中位          : %.0f ms" % ss[len(ss) // 2])
    print("  最长          : %.0f ms" % max(tot))
    print("  最短          : %.0f ms" % min(tot))
    print("  >300ms 的事件 : %d" % sum(1 for t in tot if t > 300))
    print("  >500ms 的事件 : %d" % sum(1 for t in tot if t > 500))
    print("  最近 10 次     : %s" % [round(t) for t in tot[-10:]])
    un = re.findall(r"Unloading (\d+) unused Assets", txt)
    if un:
        print("  每次卸载对象数 : %s" % un[-8:])
    objs = re.findall(r"Loaded Objects now:\s*(\d+)", txt)
    if objs:
        print("  存活对象总数   : %s (最后一次)" % objs[-1])
    print()
    print("  >> 一次 500ms 冻结 = 直接丢掉 20 帧; 30 人混战里每秒一次就足以毁掉手感。")
    print("  >> 这些冻结是**主线程同步**的, 无法靠加线程掩盖。")


def cmd_hud():
    """帧率读取已移到 scripts/hudfps.py (OCR 对 DXVK HUD 不可靠)"""
    print("帧率取证请用: python3 scripts/hudfps.py sample 12")
    print("  (DXVK HUD 是描边点阵字体, tesseract 实测 100% 识别失败; hudfps.py")
    print("   自动截图 + 切出 FPS 行 + 拼成对照图, 由 AI 代理直接读图)")


def gpu_sample():
    try:
        r = subprocess.run(
            ["nvidia-smi",
             "--query-gpu=utilization.gpu,memory.used,power.draw,clocks.sm",
             "--format=csv,noheader"],
            capture_output=True, text=True, timeout=10)
        return r.stdout.strip().replace("\n", " ")
    except Exception:
        return "n/a"


def cmd_latency():
    print("=" * 74)
    print("操作延迟链路分解")
    print("=" * 74)
    print("从按键到 photons 的每一段, 以及我们能控制哪一段:")
    print()
    print("  [1] 键盘扫描 + 游戏采样      ~1-3 ms    不可控")
    print("  [2] 游戏逻辑 + Unity 主线程   1 帧      可控: 降 GC 冻结/降逻辑负载")
    print("  [3] 提交命令 (dxvk-submit)    <1 ms     固定开销")
    print("  [4] GPU 渲染 (DXVK/Vulkan)    1 帧      可控: 降画质/降分辨率")
    print("  [5] 呈现 + 合成器             1 帧      可控: 关 vSync")
    print("  [6] 扫描输出到面板           1 帧      不可控")
    print()
    print("  关键结论:")
    print("    * 每多一段 '1 帧' 就是多等一个帧时间。")
    print("    * 用限速器锁帧会让每帧多等**半帧** (~5ms @100FPS),")
    print("      所以延迟优先时**不能锁帧**。")
    print("    * vSync 开启会把延迟绑定到刷新率 (144Hz -> 理论 +6.9ms 且抖动), 必须关。")
    print("    * 30 人混战里, GC 冻结 500ms 相当于凭空插入 20+ 帧延迟 ——")
    print("      这才是'操作延迟'里最大的一段, 也是最该先消掉的。")
    print()
    # 实测当前状态
    try:
        with open("/proc/pressure/memory") as f:
            psi = f.read().strip().splitlines()
        print("  当前内存压力 (PSI):")
        for l in psi:
            print("    " + l)
        full = re.search(r"full avg10=([\d.]+)", psi[1] if len(psi) > 1 else "")
        if full:
            v = float(full.group(1))
            print()
            print("    >> memory PSI full avg10 = %.2f%%" % v)
            if v > 0.05:
                print("    >> 存在换页停顿, 主线程会被阻塞 -> 直接表现为操作延迟与顿挫。")
    except Exception:
        pass
    try:
        r = subprocess.run(["vmstat", "1", "3"], capture_output=True, text=True, timeout=15)
        print()
        print("  换页速率 (si=换入 so=换出, KB/s):")
        for l in r.stdout.strip().splitlines()[-2:]:
            print("    " + l)
    except Exception:
        pass


def cmd_all():
    lines = read_log()
    cmd_timeline(lines)
    print()
    cmd_gc(lines)
    print()
    cmd_latency()


if __name__ == "__main__":
    what = sys.argv[1] if len(sys.argv) > 1 else "all"
    if what == "timeline":
        cmd_timeline(read_log())
    elif what == "gc":
        cmd_gc(read_log())
    elif what == "hud":
        cmd_hud()
    elif what == "latency":
        cmd_latency()
    elif what == "all":
        cmd_all()
    else:
        print(__doc__)
        sys.exit(1)
