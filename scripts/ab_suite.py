#!/usr/bin/env python3
"""
naraka-linux-tuning / ab_suite.py
=================================
同场景 A/B 实验台 (把"跨场景对比"升级成"同场景对比")

为什么需要这个文件
------------------
仓库早期最大的方法论缺陷: 43.7 FPS 是在**植被场景**读的,
127.8 FPS 是在**另一个场景**读的, 两者不能直接相减。
本工具让每一"臂"(arm)在**完全相同的场景**(scene_hall 大厅)里,
用**完全相同的协议**(同样的等待逻辑、同样的 HUD 采样次数、同样的采样时机)测一遍,
于是臂与臂之间的差值才可信。

协议(每一臂都一样)
------------------
1. 应用该臂的配置(IntelCPU.cfg / boot.config)
2. 用 scripts/steam-restart.sh 重启游戏
3. 轮询 Player.log, 等待 scene=scene_hall 出现
4. 再等"资源加载静默" —— 连续 45 秒没有新的 Unloading 行
5. 抓 N 张 DXVK HUD 截图, 拼成 montage(由 AI 代理直接读图取 FPS)
6. 立刻备份 Player.log(Unity 每次启动会覆盖它!)
7. 记录: 存活对象数 / GC 次数 / MarkObjects 中位数与最大值 / RSS

测量条件(所有臂一致, 写进报告)
--------------------------------
- 采样期间桌面上有一个窗口(AI 代理的 IDE 窗口)叠在游戏画面上
- DXVK HUD 开, 读数是引擎提交帧率
- 场景: scene_hall(大厅 3D, 有角色和其他玩家聊天)

用法:
    python3 scripts/ab_suite.py --list
    python3 scripts/ab_suite.py --arm jobworker3-gc3
    python3 scripts/ab_suite.py --all
"""

import argparse
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STEAM = os.path.expanduser("~/.var/app/com.valvesoftware.Steam/.local/share/Steam")
GAME = os.path.join(STEAM, "steamapps/common/NARAKA BLADEPOINT")
DATA = os.path.join(GAME, "NarakaBladepoint_Data")
LOG = os.path.join(STEAM, "steamapps/compatdata/1203220/pfx/drive_c/users/steamuser/AppData/LocalLow/24Entertainment/Naraka/Player.log")
INTEL_CFG = os.path.join(DATA, "StreamingAssets/IntelCPU.cfg")
BOOT_CFG = os.path.join(DATA, "boot.config")
EVID = os.path.join(REPO, "docs/evidence")
RESTART = os.path.join(REPO, "scripts/steam-restart.sh")
CPU_TAG = "13th Gen Intel(R) Core(TM) i5-13500H"
JOB_WORKERS = "6"

# ---------------------------------------------------------------- 兜底恢复(EXIT trap)
# 2026-12-09 教训: 本套件曾把用户机器留在"Job Worker 修复被关掉"的降级状态 ——
# 因为套件异常/中断时没有恢复, 最后一臂的 baseline 从未执行。
# 现在: 改配置前先快照 -> 每臂结束立即恢复 -> 再注册 atexit + 信号处理,
# 任何退出路径(正常/异常/Ctrl-C/被 kill)都会把配置还原。
RESTORE_DIR = "/tmp/naraka_ab_restore"
_SNAPSHOT = {"done": False}


def snapshot_configs():
    if _SNAPSHOT["done"]:
        return
    os.makedirs(RESTORE_DIR, exist_ok=True)
    for path in (INTEL_CFG, BOOT_CFG):
        if os.path.exists(path):
            shutil.copy2(path, os.path.join(RESTORE_DIR, os.path.basename(path)))
    _SNAPSHOT["done"] = True
    print("[兜底] 已快照原始配置 -> %s" % RESTORE_DIR)


def restore_configs(reason="normal"):
    if not os.path.isdir(RESTORE_DIR):
        return False
    for path in (INTEL_CFG, BOOT_CFG):
        src = os.path.join(RESTORE_DIR, os.path.basename(path))
        if os.path.exists(src):
            shutil.copy2(src, path)
    has = False
    if os.path.exists(INTEL_CFG):
        with open(INTEL_CFG, encoding="utf-8", errors="replace") as f:
            has = CPU_TAG in f.read()
    print("[兜底] 已恢复原始配置(%s); 本机型号行存在=%s" % (reason, has))
    return has


def install_safety_net():
    import atexit
    import signal
    atexit.register(lambda: restore_configs("atexit"))
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        try:
            signal.signal(sig, lambda s, f: (restore_configs("signal"), sys.exit(128 + s)))
        except Exception:
            pass

# 臂定义: name -> (IntelCPU.cfg 是否注入本机型号, boot.config 里 gc-max-time-slice 的值)
# 注意顺序: **最后一臂必须是 baseline**(即最终交付配置),
# 这样即使整套跑完, 机器也停在"要交付的那个状态"。
ARMS = {
    "nojobfix-job3-gc3": (False, "3"),
    "job6-gc0": (True, "0"),
    "baseline-job6-gc3": (True, "3"),
}


def sh(cmd, **kw):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, **kw)


def log_size():
    return os.path.getsize(LOG) if os.path.exists(LOG) else 0


def read_log():
    if not os.path.exists(LOG):
        return []
    with open(LOG, encoding="utf-8", errors="replace") as f:
        return f.read().splitlines()


def apply_arm(name):
    inject, gc = ARMS[name]
    snapshot_configs()
    # --- IntelCPU.cfg ---
    if os.path.exists(INTEL_CFG):
        with open(INTEL_CFG, encoding="utf-8", errors="replace") as f:
            lines = [l for l in f.read().splitlines()
                     if not l.startswith(CPU_TAG)]
        if inject:
            lines.append(CPU_TAG + ", " + JOB_WORKERS)
        with open(INTEL_CFG, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
    # --- boot.config 的 gc-max-time-slice ---
    if os.path.exists(BOOT_CFG):
        with open(BOOT_CFG, encoding="utf-8", errors="replace") as f:
            txt = f.read()
        if re.search(r"^gc-max-time-slice=.*$", txt, re.M):
            txt = re.sub(r"^gc-max-time-slice=.*$", "gc-max-time-slice=" + gc, txt, flags=re.M)
        else:
            txt += "\ngc-max-time-slice=" + gc + "\n"
        with open(BOOT_CFG, "w", encoding="utf-8") as f:
            f.write(txt)
    print("[配置] IntelCPU.cfg 注入=%s  gc-max-time-slice=%s" % (inject, gc))


def activate_game():
    """用 KWin 脚本激活游戏窗口(窗口管理操作, 不需要输入注入授权)。"""
    sh("python3 %s activate" % os.path.join(REPO, "scripts/kwin-game.py"))


def wait_hall(max_wait=1500, since=None):
    """等待进入 scene_hall, 返回 (是否成功, 等待秒数)

    since: 本次重启的时间戳。Unity 每次启动会**截断重写** Player.log,
    所以必须先确认日志已被重写(否则会把上一局的 "scene_hall" 当成本局的),
    再等本局真正进入大厅。
    """
    t0 = time.time()
    seen = False
    fresh = False
    last_act = time.time()
    while time.time() - t0 < max_wait:
        # 每 60 秒重新激活一次, 防止焦点被别的窗口抢走
        if time.time() - last_act > 60:
            activate_game()
            last_act = time.time()
        if os.path.exists(LOG):
            mtime = os.path.getmtime(LOG)
            if since is None or mtime >= since - 10:
                fresh = True
                lines = read_log()
                if any("scene=scene_hall" in l for l in lines):
                    seen = True
                    break
        time.sleep(5)
    if not fresh:
        print("[警告] Player.log 看起来没有被重写(仍是上一局的?)")
    if not seen:
        return False, time.time() - t0
    print("[场景] 已进入 scene_hall (等待 %.0f 秒)" % (time.time() - t0))
    return True, time.time() - t0


def wait_settle(quiet=45, max_wait=900):
    """等待资源加载静默: 连续 quiet 秒没有新的 Unloading 行"""
    t0 = time.time()
    last_change = time.time()
    n = -1
    while time.time() - t0 < max_wait:
        lines = read_log()
        cnt = sum(1 for l in lines if "Unloading" in l)
        if cnt != n:
            n = cnt
            last_change = time.time()
            print("  [加载] Unloading 行数=%d" % cnt)
        elif time.time() - last_change >= quiet:
            print("  [加载] 已静默 %d 秒 (共 %d 次 Unloading)" % (quiet, n))
            return n
        time.sleep(5)
    return n


def stats(lines):
    obj = [int(x) for x in re.findall(r"Loaded Objects now:\s*(\d+)", "\n".join(lines))]
    tot = [float(x) for x in re.findall(r"^Total:\s+([\d.]+) ms", "\n".join(lines), re.M)]
    mk = [float(x) for x in re.findall(r"MarkObjects:\s*([\d.]+) ms", "\n".join(lines))]
    jw = re.findall(r"numJobWorkerThreads:(\d+)", "\n".join(lines))
    d = {
        "objects_max": max(obj) if obj else None,
        "objects_last": obj[-1] if obj else None,
        "gc_count": len(tot),
        "gc_total_median_ms": round(statistics.median(tot), 1) if tot else None,
        "gc_total_max_ms": round(max(tot), 1) if tot else None,
        "gc_total_sum_s": round(sum(tot) / 1000.0, 2) if tot else None,
        "markobjects_median_ms": round(statistics.median(mk), 1) if mk else None,
        "markobjects_max_ms": round(max(mk), 1) if mk else None,
        "job_worker_threads": jw[0] if jw else None,
    }
    try:
        pid = 0
        for pat in ("[N]arakaBladepoint.exe", "[N]araka Main Thr"):
            got = sh("pgrep -f %s | head -1" % pat).stdout.strip()
            if got:
                pid = int(got)
                break
        if pid:
            roll = open("/proc/%d/smaps_rollup" % pid).read()
            a = int(re.search(r"^Anonymous:\s+(\d+)", roll, re.M).group(1))
            r = int(re.search(r"^Rss:\s+(\d+)", roll, re.M).group(1))
            d["rss_mb"] = round(r / 1024.0, 1)
            d["anon_mb"] = round(a / 1024.0, 1)
            d["anon_pct"] = round(a * 100.0 / r, 1) if r else None
    except Exception:
        pass
    return d


def _run_arm_inner(name, samples=12):
    print("=" * 70)
    print("臂: %s   (%s)" % (name, ARMS[name]))
    print("=" * 70)
    apply_arm(name)
    print("[重启] ", end="", flush=True)
    sh("bash %s restart" % RESTART)
    # 关键: 无人值守时必须让游戏窗口拿到焦点, 否则公告页/Logo 页不前进
    # (2026-12-09 实测: 屏幕常亮但无焦点时同样卡住)
    activate_game()
    ok, _ = wait_hall(since=time.time() - 60)
    if not ok:
        print("[失败] 没等到 scene_hall")
        return {"arm": name, "error": "no_hall"}
    wait_settle()
    # 备份日志(Unity 下次启动会覆盖)
    os.makedirs(EVID, exist_ok=True)
    log_backup = os.path.join(EVID, "ab-%s-Player.log" % name)
    shutil.copy2(LOG, log_backup)
    # HUD 采样
    print("[采样] %d 张 HUD 截图" % samples)
    sh("python3 %s sample %d" % (os.path.join(REPO, "scripts/hudfps.py"), samples))
    montage = "/tmp/naraka_hud_montage.png"
    if os.path.exists(montage):
        shutil.copy2(montage, os.path.join(EVID, "ab-%s-hud.png" % name))
    d = stats(read_log())
    d["arm"] = name
    d["timestamp"] = time.strftime("%Y-%m-%d %H:%M:%S")
    d["log_backup"] = os.path.basename(log_backup)
    d["hud_montage"] = "docs/evidence/ab-%s-hud.png" % name
    d["fps"] = "由 AI 代理直接读 ab-%s-hud.png 得出, 不做 OCR" % name
    with open(os.path.join(EVID, "ab-%s.json" % name), "w") as f:
        json.dump(d, f, ensure_ascii=False, indent=2)
    print(json.dumps(d, ensure_ascii=False, indent=2))
    return d


def run_arm(name, samples=12):
    """包装: 任何退出路径都恢复原始配置(EXIT trap)。"""
    install_safety_net()
    try:
        return _run_arm_inner(name, samples)
    finally:
        restore_configs("arm-end")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--arm")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--samples", type=int, default=12)
    a = ap.parse_args()
    if a.list:
        for k, v in ARMS.items():
            print("%-22s 注入本机型号=%-5s gc-max-time-slice=%s" % (k, v[0], v[1]))
        return
    if a.all:
        res = []
        for k in ARMS:
            res.append(run_arm(k, a.samples))
        print(json.dumps(res, ensure_ascii=False, indent=2))
        return
    if a.arm:
        run_arm(a.arm, a.samples)
        return
    ap.print_help()


if __name__ == "__main__":
    main()
