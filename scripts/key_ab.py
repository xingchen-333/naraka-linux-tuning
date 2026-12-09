#!/usr/bin/env python3
"""
naraka-linux-tuning / key_ab.py
==========================================
逐键 A/B: 把 boot.config 的 31 个键里"机理上应该省内存"的候选一个个试。

每一臂:
  1. 备份 boot.config -> 写入一个候选键 -> 重启游戏
  2. 等进战斗场景(scene_jkl / scene_huoluo), 再等固定时间窗(默认 150s)
  3. 记录: 显存 / RSS / 匿名 / swap / 对象数 / GC 次数与时长 / HUD 帧率拼图
  4. 立即把 boot.config 恢复原样

EXIT trap: 任何中断/异常/被 kill 都会恢复 boot.config, 并在恢复后自校验。

用法:
    python3 scripts/key_ab.py --list
    python3 scripts/key_ab.py --key FileCacherPrefetch=0
    python3 scripts/key_ab.py --all --out docs/evidence
"""
import argparse
import atexit
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GAME_DIR = os.path.expanduser(
    "~/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/common/NARAKA BLADEPOINT")
BOOT = os.path.join(GAME_DIR, "NarakaBladepoint_Data/boot.config")
LOG = os.path.expanduser(
    "~/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/compatdata/1203220/pfx/drive_c/users/steamuser/"
    "AppData/LocalLow/24Entertainment/Naraka/Player.log")
EVID = os.path.join(REPO, "docs/evidence")

# 候选: 机理上应该省内存 / 降峰值的键(全部来自进程内存里取到的"游戏自定义键表")
CANDIDATES = [
    ("FileCacherPrefetch=0", "关掉文件缓存预取: 预取会把数据拉进内存"),
    ("enableSRPBatcherInfoCache=0", "关 SRP 批处理信息缓存"),
    ("enablerenderingcommandbuffertempalloc=0", "少用渲染命令缓冲临时分配(降峰值, 有 CPU 代价)"),
    ("enableAssetBundleLoadFromAsyncOperationPriority=0", "资源包异步加载优先级(降峰值)"),
    ("enableAsyncDeleteParsedForm=0", "异步删除解析产物的时机"),
    ("enableMemAlloc=0", "游戏的内存分配策略"),
    ("disableDefragmentation=0", "内存碎片整理"),
    ("shaderDebugInfoMemoryThreshold=1024", "着色器调试信息内存阈值调低"),
    ("enableLoadAssetDirectly=0", "直接加载资源"),
    ("enableSubProgramCodeOpt=1", "shader 子程序代码优化"),
    ("enableAsyncSDFFont=0", "SDF 字体异步"),
]

RESTORE = {"done": False}


def sh(cmd, timeout=300):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout).stdout


def read_boot():
    d = {}
    for line in open(BOOT, encoding="utf-8", errors="replace"):
        line = line.strip()
        if "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            d[k.strip()] = v.strip()
    return d


def write_boot(d):
    with open(BOOT, "w", encoding="utf-8") as f:
        for k, v in d.items():
            f.write(k + "=" + v + "\n")


def restore(reason="manual"):
    if RESTORE["done"]:
        return
    bak = BOOT + ".key-ab-orig"
    if os.path.exists(bak):
        shutil.copy2(bak, BOOT)
        RESTORE["done"] = True
        print("[restore] boot.config 已恢复(%s)" % reason, flush=True)
        print("[restore] 自校验: 键数 = %d" % len(read_boot()), flush=True)


def install_traps():
    atexit.register(lambda: restore("atexit"))
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        try:
            signal.signal(sig, lambda s, f: (restore("signal"), sys.exit(128 + s)))
        except Exception:
            pass


def game_pid():
    out = sh("pgrep -f '[N]arakaBladepoint.exe' | head -1").strip()
    return int(out) if out.isdigit() else None


def mem_of():
    pid = game_pid()
    if not pid:
        return {}
    try:
        roll = open("/proc/%d/smaps_rollup" % pid).read()
    except Exception:
        return {}
    out = {}
    for k, pat in (("rss_mb", r"^Rss:\s+(\d+)"), ("anon_mb", r"^Anonymous:\s+(\d+)"),
                   ("swap_mb", r"^Swap:\s+(\d+)")):
        m = re.search(pat, roll, re.M)
        if m:
            out[k] = round(int(m.group(1)) / 1024.0, 1)
    return out


def gpu_of():
    out = sh("nvidia-smi --query-gpu=utilization.gpu,memory.used,power.draw --format=csv,noheader,nounits").strip()
    try:
        v = [float(x) for x in out.splitlines()[0].split(",")]
        return {"util_pct": v[0], "vram_mib": v[1], "power_w": v[2]}
    except Exception:
        return {}


def log_facts():
    try:
        t = open(LOG, encoding="utf-8", errors="replace").read()
    except Exception:
        return {}
    obj = re.findall(r"Loaded Objects now:\s*(\d+)", t)
    tot = [float(x) for x in re.findall(r"^Total:\s+([\d.]+) ms", t, re.M)]
    sc = re.findall(r"scene=(\S+)", t)
    import statistics
    return {"objects": int(obj[-1]) if obj else None,
            "gc_count": len(tot),
            "gc_median_ms": round(statistics.median(tot), 1) if tot else None,
            "gc_max_ms": round(max(tot), 1) if tot else None,
            "scene": sc[-1] if sc else None}


SCENES = ("scene_hall", "scene_jkl", "scene_huoluo")


def wait_battle(timeout=900, scenes=SCENES):
    """等进入一个有内容的场景(大厅/战斗)。

    之前只等 jkl/huoluo, 房间一结束就白等 15 分钟; 大厅永远在, 所以放宽。
    实际落在哪个场景会记进结果, 跨臂比较时只比同场景的。
    """
    t0 = time.time()
    while time.time() - t0 < timeout:
        try:
            t = open(LOG, encoding="utf-8", errors="replace").read()
            for sc in scenes:
                if "scene=" + sc in t:
                    return time.time(), sc
        except Exception:
            pass
        time.sleep(5)
    return None, None


INTEL = os.path.join(GAME_DIR, "NarakaBladepoint_Data/StreamingAssets/IntelCPU.cfg")
CPU_TAG = "13th Gen Intel(R) Core(TM) i5-13500H"


def set_intel_workers(n):
    """改 IntelCPU.cfg 里本机 CPU 的 Job Worker 数。"""
    lines = [l for l in open(INTEL, encoding="utf-8").read().splitlines()
             if not l.startswith(CPU_TAG)]
    lines.append(CPU_TAG + ", " + str(n))
    open(INTEL, "w", encoding="utf-8").write("\n".join(lines) + "\n")
    return n


def run_arm(kv, note, settle=150, samples=8):
    key = kv
    print("\n=== 臂: %s   (%s) ===" % (kv, note), flush=True)
    d = read_boot()
    if kv == "__baseline__":
        print("[arm] 基线臂: 不改任何键(用于测噪声底噪)", flush=True)
    elif kv.startswith("intelworkers="):
        n = set_intel_workers(kv.split("=", 1)[1])
        print("[arm] IntelCPU.cfg 本机型号 -> Job Workers=%s" % n, flush=True)
    elif kv.startswith("threadmax="):
        n = kv.split("=", 1)[1]
        d["customized-thread-max"] = n
        write_boot(d)
        print("[arm] boot.config customized-thread-max=%s" % n, flush=True)
    else:
        key, val = kv.split("=", 1)
        d[key] = val
        write_boot(d)
        print("[arm] 已写入 %s=%s" % (key, val), flush=True)
    sh("bash %s restart" % os.path.join(REPO, "scripts/steam-restart.sh"), timeout=300)
    t0, sc = wait_battle()
    if not t0:
        print("[arm] 没进有内容的场景, 跳过", flush=True)
        return {"key": kv, "note": note, "error": "no_scene"}
    print("[arm] 战斗场景就绪, 等 %ds 时间窗" % settle, flush=True)
    time.sleep(settle)
    rec = {"key": kv, "note": note, "t": time.strftime("%H:%M:%S")}
    rec.update(mem_of())
    rec.update(gpu_of())
    rec.update(log_facts())
    rec["valid"] = bool(rec.get("scene") in SCENES and (rec.get("objects") or 0) > 50000)
    rec["waited_scene"] = sc
    rec["total_workset_mb"] = round((rec.get("rss_mb") or 0) + (rec.get("swap_mb") or 0), 1)
    print("[arm] 显存 %s MiB, RSS %s MB, 匿名 %s MB, swap %s MB, 对象 %s, GC %s 次(最大 %s ms)" % (
        rec.get("vram_mib"), rec.get("rss_mb"), rec.get("anon_mb"), rec.get("swap_mb"),
        rec.get("objects"), rec.get("gc_count"), rec.get("gc_max_ms")), flush=True)
    sh("python3 %s sample %d" % (os.path.join(REPO, "scripts/hudfps.py"), samples), timeout=300)
    mp = "/tmp/naraka_hud_montage.png"
    if os.path.exists(mp):
        shutil.copy2(mp, os.path.join(EVID, "keyab-%s.png" % key))
        rec["montage"] = "docs/evidence/keyab-%s.png" % key
    # 立刻恢复
    shutil.copy2(BOOT + ".key-ab-orig", BOOT)
    if os.path.exists(INTEL + ".key-ab-orig"):
        shutil.copy2(INTEL + ".key-ab-orig", INTEL)
    print("[arm] boot.config / IntelCPU.cfg 已恢复", flush=True)
    return rec


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--key", action="append", default=[])
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--settle", type=int, default=150)
    ap.add_argument("--samples", type=int, default=8)
    ap.add_argument("--out", default=EVID)
    a = ap.parse_args()
    if a.list:
        for kv, n in CANDIDATES:
            print("  %-52s %s" % (kv, n))
        return
    picks = []
    if a.all:
        picks = list(CANDIDATES)
    for kv in a.key:
        note = next((n for c, n in CANDIDATES if c == kv), "手动指定")
        picks.append((kv, note))
    if not picks:
        print(__doc__)
        return
    install_traps()
    shutil.copy2(BOOT, BOOT + ".key-ab-orig")
    shutil.copy2(INTEL, INTEL + ".key-ab-orig")
    print("[setup] 原始 boot.config / IntelCPU.cfg 已备份", flush=True)
    results = []
    for kv, note in picks:
        try:
            results.append(run_arm(kv, note, a.settle, a.samples))
        except Exception as e:
            print("[arm] 出错: %s" % e, flush=True)
            results.append({"key": kv, "error": str(e)})
            try:
                shutil.copy2(BOOT + ".key-ab-orig", BOOT)
                if os.path.exists(INTEL + ".key-ab-orig"):
                    shutil.copy2(INTEL + ".key-ab-orig", INTEL)
                print("[arm] 异常后已恢复配置", flush=True)
            except Exception:
                pass
        with open(os.path.join(a.out, "key-ab.json"), "w") as f:
            json.dump(results, f, ensure_ascii=False, indent=2)
    restore("end")
    print("\n结果已写: %s/key-ab.json" % a.out, flush=True)


if __name__ == "__main__":
    main()