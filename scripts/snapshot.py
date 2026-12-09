#!/usr/bin/env python3
"""naraka-linux-tuning / snapshot.py
=====================================
一次快照: 场景 + 引擎事实 + GC + 进程内存 + 显存 + 配置现状。
用法: python3 scripts/snapshot.py            # 人读的表
      python3 scripts/snapshot.py --json     # 机器读
"""
import json
import os
import re
import statistics
import subprocess

STEAM = os.path.expanduser("~/.var/app/com.valvesoftware.Steam/.local/share/Steam")
GAME = os.path.join(STEAM, "steamapps/common/NARAKA BLADEPOINT")
DATA = os.path.join(GAME, "NarakaBladepoint_Data")
LOG = os.path.join(STEAM, "steamapps/compatdata/1203220/pfx/drive_c/users/steamuser/"
                         "AppData/LocalLow/24Entertainment/Naraka/Player.log")


def sh(c):
    return subprocess.run(c, shell=True, capture_output=True, text=True).stdout.strip()


def main():
    txt = ""
    if os.path.exists(LOG):
        txt = open(LOG, encoding="utf-8", errors="replace").read()
    scenes = re.findall(r"scene=(\S+)", txt)
    rooms = re.findall(r"roomType=(\S+)", txt)
    obj = re.findall(r"Loaded Objects now:\s*(\d+)", txt)
    tot = [float(x) for x in re.findall(r"^Total:\s+([\d.]+) ms", txt, re.M)]
    mk = [float(x) for x in re.findall(r"MarkObjects:\s+([\d.]+) ms", txt)]
    jw = re.findall(r"numJobWorkerThreads:(\d+)", txt)
    d = {
        "scene": scenes[-1] if scenes else None,
        "room_type": rooms[-1] if rooms else None,
        "objects": int(obj[-1]) if obj else None,
        "job_worker_threads": jw[0] if jw else None,
        "gc_count": len(tot),
        "gc_total_median_ms": round(statistics.median(tot), 1) if tot else None,
        "gc_total_max_ms": round(max(tot), 1) if tot else None,
        "markobjects_max_ms": round(max(mk), 1) if mk else None,
    }
    pid = sh("pgrep -f '[N]arakaBladepoint.exe' | head -1")
    if pid.isdigit():
        d["pid"] = int(pid)
        try:
            roll = open("/proc/%d/smaps_rollup" % int(pid)).read()
            for k, pat in (("rss_mb", r"^Rss:\s+(\d+)"), ("anon_mb", r"^Anonymous:\s+(\d+)"),
                           ("swap_mb", r"^Swap:\s+(\d+)")):
                m = re.search(pat, roll, re.M)
                if m:
                    d[k] = round(int(m.group(1)) / 1024.0, 1)
        except Exception:
            pass
    g = sh("nvidia-smi --query-gpu=utilization.gpu,memory.used,power.draw --format=csv,noheader,nounits")
    if g:
        try:
            v = [float(x) for x in g.splitlines()[0].split(",")]
            d["gpu"] = {"util_pct": v[0], "vram_mib": v[1], "power_w": v[2]}
        except Exception:
            pass
    pj = os.path.join(DATA, "StreamingAssets/performance.json")
    if os.path.exists(pj):
        try:
            arr = json.load(open(pj, encoding="utf-8", errors="replace"))
            for e in arr:
                if any("4050 Laptop" in n for n in (e.get("gpu_name") or [])):
                    d["gpu_score_entry"] = {"score": e.get("score"), "index": arr.index(e)}
                    break
        except Exception:
            pass
    ic = os.path.join(DATA, "StreamingAssets/IntelCPU.cfg")
    if os.path.exists(ic):
        d["intel_cpu_cfg_has_our_cpu"] = "13500H" in open(ic, encoding="utf-8", errors="replace").read()
    if "--json" in os.sys.argv:
        print(json.dumps(d, ensure_ascii=False, indent=2))
        return
    print("场景      : %s  %s" % (d.get("scene"), d.get("room_type") or ""))
    print("对象数    : %s" % d.get("objects"))
    print("JobWorker : %s" % d.get("job_worker_threads"))
    print("GC        : %s 次, Total 中位 %s ms / 最大 %s ms, MarkObjects 最大 %s ms" % (
        d.get("gc_count"), d.get("gc_total_median_ms"), d.get("gc_total_max_ms"), d.get("markobjects_max_ms")))
    print("内存      : RSS %s MB, 匿名 %s MB, swap %s MB" % (d.get("rss_mb"), d.get("anon_mb"), d.get("swap_mb")))
    if d.get("gpu"):
        print("显存/GPU  : %s MiB, %s%%, %s W" % (d["gpu"]["vram_mib"], d["gpu"]["util_pct"], d["gpu"]["power_w"]))
    if d.get("gpu_score_entry"):
        print("GPU 分数  : %s (performance.json idx=%s)" % (d["gpu_score_entry"]["score"], d["gpu_score_entry"]["index"]))
    print("IntelCPU  : 本机型号已写入 = %s" % d.get("intel_cpu_cfg_has_our_cpu"))


if __name__ == "__main__":
    main()