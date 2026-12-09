#!/usr/bin/env python3
"""
naraka-linux-tuning / assetresidency.py
=========================================
运行时**资产驻留**取证: 游戏当前到底把哪些资源包读进了内存。

为什么需要它
------------
磁盘上的资源包总量是 94 GB, 但进程 RSS 只有 ~5 GB —— 说明"装了"不等于"载入了"。
只有把**进程当前打开/映射的资产文件**逐个量出来, 才知道:
  - 进了大厅载入了哪些包(约多少 MB)
  - 进对局时多载入了哪些(地图/角色/特效)
  - 哪些是"装了但一直没进内存"的 -> 删掉它们不影响运行, 只省磁盘
  - 哪些是"一进大厅就吃掉几 GB"的 -> 那才是真正的内存大头, 也是"修成小游戏"的靶子

数据来源
--------
  /proc/<pid>/fd        -> 进程打开的资产文件(Unity 用文件句柄读 bundle)
  /proc/<pid>/maps      -> 映射进来的资产文件(可算文件映射 RSS)
  磁盘上的实际文件大小   -> 每个被载入资产占多少字节

用法
----
    python3 scripts/assetresidency.py                 # 当前快照
    python3 scripts/assetresidency.py --json out.json
"""
import argparse
import json
import os
import re
import subprocess

STEAM = os.path.expanduser("~/.var/app/com.valvesoftware.Steam/.local/share/Steam")
GAME = os.path.join(STEAM, "steamapps/common/NARAKA BLADEPOINT")
DATA = os.path.join(GAME, "NarakaBladepoint_Data")
LOG = os.path.join(STEAM, "steamapps/compatdata/1203220/pfx/drive_c/users/steamuser/"
                         "AppData/LocalLow/24Entertainment/Naraka/Player.log")


def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout


def game_pid():
    out = sh("pgrep -f '[N]arakaBladepoint.exe' | head -1").strip()
    return int(out) if out.isdigit() else None


def opened_assets(pid):
    """进程 fd 里指向 StreamingAssets 的文件"""
    out = []
    try:
        for name in os.listdir("/proc/%d/fd" % pid):
            try:
                target = os.readlink("/proc/%d/fd/%s" % (pid, name))
            except OSError:
                continue
            if "StreamingAssets" in target:
                out.append(target)
    except OSError:
        pass
    return sorted(set(out))


def mapped_assets(pid):
    """maps 里映射进来的资产文件 -> 该映射的 RSS"""
    res = {}
    try:
        with open("/proc/%d/smaps" % pid) as f:
            lines = f.read().splitlines()
    except OSError:
        return res
    cur = None
    for ln in lines:
        m = re.match(r"^([0-9a-f]+)-([0-9a-f]+) (\S{4}) (\S+) (\S+) (\d+)\s*(.*)$", ln)
        if m:
            cur = m.group(7).strip()
        elif cur and ln.startswith("Rss:") and ("StreamingAssets" in cur):
            kb = int(ln.split()[1])
            if kb:
                res[cur] = res.get(cur, 0) + kb
    return res


def size_of(path):
    try:
        return os.path.getsize(path)
    except OSError:
        return 0


def classify(path):
    p = path.replace("\\", "/")
    if "/Audio/" in p:
        return "audio"
    if p.endswith(".pck"):
        return "audio_pck"
    if "/Video/" in p or p.endswith(".mp4"):
        return "video"
    if "/Plugins/" in p:
        return "plugin"
    return "bundle"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", default=None)
    a = ap.parse_args()
    pid = game_pid()
    if not pid:
        print("游戏没在跑")
        return
    opened = opened_assets(pid)
    mapped = mapped_assets(pid)
    rows = []
    for p in opened:
        full = p if p.startswith("/") else os.path.join(DATA, p.replace("StreamingAssets/", "StreamingAssets/"))
        rows.append({
            "path": p,
            "size_mb": round(size_of(full) / 1048576.0, 2),
            "mapped_rss_mb": round(mapped.get(full, 0) / 1024.0, 2),
            "kind": classify(p),
        })
    rows.sort(key=lambda r: -r["size_mb"])
    by_kind = {}
    for r in rows:
        k = by_kind.setdefault(r["kind"], {"files": 0, "size_mb": 0.0})
        k["files"] += 1
        k["size_mb"] += r["size_mb"]
    for k in by_kind:
        by_kind[k]["size_mb"] = round(by_kind[k]["size_mb"], 2)
    txt = ""
    try:
        txt = open(LOG, encoding="utf-8", errors="replace").read()
    except OSError:
        pass
    scene = re.findall(r"scene=(\S+)", txt)
    obj = re.findall(r"Loaded Objects now:\s*(\d+)", txt)
    out = {
        "pid": pid,
        "scene": scene[-1] if scene else None,
        "objects": int(obj[-1]) if obj else None,
        "open_asset_files": len(rows),
        "total_open_asset_mb": round(sum(r["size_mb"] for r in rows), 2),
        "mapped_asset_rss_mb": round(sum(r["mapped_rss_mb"] for r in rows), 2),
        "by_kind": by_kind,
        "top": rows[:40],
    }
    print(json.dumps(out, ensure_ascii=False, indent=2))
    if a.json:
        with open(a.json, "w", encoding="utf-8") as f:
            json.dump(out, f, ensure_ascii=False, indent=2)
        print("已写出 %s" % a.json)


if __name__ == "__main__":
    main()
