#!/usr/bin/env python3
"""
naraka-linux-tuning / memcurve.py
================================
内存"哪里还够"分析器: 随时间采样, 回答"20 分钟涨 6 GB 是谁在涨"。

采集项(每条都有出处):
  - RSS / 匿名 / Swap       : /proc/<pid>/smaps_rollup
  - 匿名 VMA 按大小排序      : /proc/<pid>/smaps  (判断是"少数大块=GC堆" 还是"碎片=资源")
  - 存活对象数 / GC 次数     : Player.log 的 "Loaded Objects now" / "Total: N ms"
  - 显存                    : nvidia-smi
  - 进程级占用               : 每个相关进程的 RSS/CPU(反作弊 / overlay 等)

用法:
    python3 scripts/memcurve.py --minutes 20 --interval 10 --out docs/evidence
    python3 scripts/memcurve.py --minutes 20 --interval 10 --out docs/evidence --vma-top 20
"""
import argparse
import json
import os
import re
import statistics
import subprocess
import time

STEAM = os.path.expanduser("~/.var/app/com.valvesoftware.Steam/.local/share/Steam")
LOG = os.path.join(STEAM, "steamapps/compatdata/1203220/pfx/drive_c/users/steamuser/"
                         "AppData/LocalLow/24Entertainment/Naraka/Player.log")
GAME_PAT = "[N]arakaBladepoint.exe"
OTHER_PAT = ["[N]eacClient.exe", "[x]alia.exe", "[s]teamwebhelper", "[p]lasmashell"]


def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout.strip()


def game_pid():
    out = sh("pgrep -f %s | head -1" % GAME_PAT)
    return int(out) if out.isdigit() else None


def read_log():
    if not os.path.exists(LOG):
        return ""
    with open(LOG, encoding="utf-8", errors="replace") as f:
        return f.read()


def mem_of(pid):
    try:
        with open("/proc/%d/smaps_rollup" % pid) as f:
            roll = f.read()
    except Exception:
        return {}
    out = {}
    for key, pat in (("rss_kb", r"^Rss:\s+(\d+)"), ("anon_kb", r"^Anonymous:\s+(\d+)"),
                     ("swap_kb", r"^Swap:\s+(\d+)"), ("private_kb", r"^Private_Clean:\s+(\d+)"),
                     ("private_dirty_kb", r"^Private_Dirty:\s+(\d+)")):
        m = re.search(pat, roll, re.M)
        if m:
            out[key] = int(m.group(1))
    if "rss_kb" in out:
        out["rss_mb"] = round(out["rss_kb"] / 1024.0, 1)
    if "anon_kb" in out:
        out["anon_mb"] = round(out["anon_kb"] / 1024.0, 1)
    if out.get("rss_kb"):
        out["anon_pct"] = round(out["anon_kb"] * 100.0 / out["rss_kb"], 1) if out.get("anon_kb") else None
    return out


def anon_vmas(pid, top=15):
    """匿名映射按大小排序 —— 少数大块=GC堆/分配器, 碎片=资源分配"""
    try:
        with open("/proc/%d/smaps" % pid) as f:
            lines = f.read().splitlines()
    except Exception:
        return []
    entries = []
    cur = None
    for ln in lines:
        m = re.match(r"^([0-9a-f]+)-([0-9a-f]+) (\S{4}) (\S+) (\S+) (\d+)\s*(.*)$", ln)
        if m:
            if cur:
                entries.append(cur)
            name = m.group(7).strip()
            cur = {"start": m.group(1), "perm": m.group(3), "path": name or "[anon]",
                   "rss_kb": 0, "anon_kb": 0, "size_kb": (int(m.group(2), 16) - int(m.group(1), 16)) // 1024}
        elif cur and ln.startswith("Rss:"):
            cur["rss_kb"] = int(ln.split()[1])
        elif cur and ln.startswith("Anonymous:"):
            cur["anon_kb"] = int(ln.split()[1])
    if cur:
        entries.append(cur)
    anon = [e for e in entries if e["path"] == "[anon]" and e["anon_kb"] > 0]
    anon.sort(key=lambda e: -e["anon_kb"])
    for e in anon[:top]:
        e["anon_mb"] = round(e["anon_kb"] / 1024.0, 1)
        e["rss_mb"] = round(e["rss_kb"] / 1024.0, 1)
    total = sum(e["anon_kb"] for e in anon)
    return {"vmas": anon[:top], "anon_total_mb": round(total / 1024.0, 1),
            "vma_count": len(anon),
            "top3_share_pct": round(100.0 * sum(e["anon_kb"] for e in anon[:3]) / total, 1) if total else None}


def gpu():
    out = sh("nvidia-smi --query-gpu=utilization.gpu,memory.used,power.draw --format=csv,noheader,nounits")
    if not out:
        return {}
    try:
        v = [float(x) for x in out.splitlines()[0].split(",")]
        return {"util_pct": v[0], "vram_mib": v[1], "power_w": v[2]}
    except Exception:
        return {}


def log_facts():
    txt = read_log()
    obj = re.findall(r"Loaded Objects now:\s*(\d+)", txt)
    tot = [float(x) for x in re.findall(r"^Total:\s+([\d.]+) ms", txt, re.M)]
    mk = [float(x) for x in re.findall(r"MarkObjects:\s*([\d.]+) ms", txt)]
    scenes = re.findall(r"scene=(\S+)", txt)
    return {"objects": int(obj[-1]) if obj else None,
            "objects_max": max(int(x) for x in obj) if obj else None,
            "gc_count": len(tot),
            "gc_total_median_ms": round(statistics.median(tot), 1) if tot else None,
            "gc_total_max_ms": round(max(tot), 1) if tot else None,
            "markobjects_max_ms": round(max(mk), 1) if mk else None,
            "scene": scenes[-1] if scenes else None}


def others():
    out = {}
    for pat in OTHER_PAT:
        pid = sh("pgrep -f %s | head -1" % pat)
        if pid.isdigit():
            rss = sh("awk '/^VmRSS/{print $2}' /proc/%s/status" % pid)
            cpu = sh("ps -o %%cpu= -p %s" % pid)
            out[pat.strip("[]")] = {"pid": int(pid),
                                   "rss_mb": round(int(rss) / 1024.0, 1) if rss.isdigit() else None,
                                   "cpu_pct": float(cpu) if cpu else None}
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--minutes", type=float, default=20)
    ap.add_argument("--interval", type=float, default=10)
    ap.add_argument("--out", default=os.path.join(os.path.dirname(os.path.dirname(
        os.path.abspath(__file__))), "docs/evidence"))
    ap.add_argument("--vma-top", type=int, default=15)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    rows = []
    t_end = time.time() + a.minutes * 60
    n = 0
    while time.time() < t_end:
        pid = game_pid()
        row = {"t": time.strftime("%H:%M:%S"), "elapsed_s": round(n * a.interval, 1), "pid": pid}
        if pid:
            row.update(mem_of(pid))
            v = anon_vmas(pid, a.vma_top)
            row["vma_count"] = v["vma_count"]
            row["anon_vma_total_mb"] = v["anon_total_mb"]
            row["anon_top3_share_pct"] = v["top3_share_pct"]
            row["vmas"] = v["vmas"]
        row.update(log_facts())
        row.update(gpu())
        row["others"] = others()
        rows.append(row)
        print("[%s] rss=%sMB anon=%sMB swap=%sKB obj=%s gc=%s scene=%s vmas=%s top3=%s%%" % (
            row["t"], row.get("rss_mb"), row.get("anon_mb"), row.get("swap_kb"),
            row.get("objects"), row.get("gc_count"), row.get("scene"),
            row.get("vma_count"), row.get("anon_top3_share_pct")), flush=True)
        with open(os.path.join(a.out, "memcurve.json"), "w") as f:
            json.dump(rows, f, ensure_ascii=False, indent=1)
        n += 1
        time.sleep(a.interval)
    print("已写出 %s/memcurve.json (%d 个采样点)" % (a.out, len(rows)))


if __name__ == "__main__":
    main()
