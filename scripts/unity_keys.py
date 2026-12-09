#!/usr/bin/env python3
"""
naraka-linux-tuning / unity_keys.py
===================================
从**运行中的游戏进程内存**里提取 Unity 引擎的命令行键表与内部旋钮清单,
并与 boot.config 的键做交叉分析。

为什么必须从内存取(2026-12-09 实测)
-------------------------------------
永劫的引擎模块 UnityPlayer_LVB_IBT.dll 被 **VMProtect 加固**
(段名 .vmp0/.vmp1, objdump 看到的段大小全为 0), 磁盘上的字符串是加密的:
  * rea + Ghidra 的字符串检索 -> 空结果
  * strings / grep -> 连 -batchmode 都搜不到
但**进程内存里是解密的**, 所以键表能直接读出来。

产出
----
  docs/evidence/rea/unity-player-keytables.md   两张键表 + 键<->内部属性交叉表
  docs/evidence/rea/unity-internal-knobs.json   全部绑定调用名
  docs/evidence/rea/unity-memory-knobs.md       内存/渲染相关内部属性(可外部改 vs 不可)

用法
----
    python3 scripts/unity_keys.py --pid <PID> --out docs/evidence/rea
"""
import argparse
import json
import os
import re

BT = chr(96)

ENGINE_TABLE_BASE = 0x3b3ef8
ENGINE_TABLE_STEP = 64
ENGINE_TABLE_LEN = 0x400
GAME_TABLE_HINT = 0x617ae200
GAME_TABLE_LEN = 0x1000
SCAN_REGIONS = [(0x61800000, 0x200000), (0x617a0000, 0x100000), (0x3000000, 0x200000)]

BOOT_KEYS = [
    "gfx-enable-gfx-jobs", "gfx-enable-native-gfx-jobs", "wait-for-native-debugger",
    "vr-enabled", "hdr-display-enabled", "gc-max-time-slice", "customized-thread-max",
    "enableconcurrentio", "compresscachesize", "enablerenderingcommandbuffertempalloc",
    "enableskipdisabledparticlesystemmodules",
    "enableAssetBundleLoadFromAsyncOperationPriority", "enableFastPhysxInteractionOptim",
    "NeedPresentThread", "enableUseStaticSamplers", "gfx-disable-manual-hook-streamline",
    "enableSwitchD3D12SwapChain", "XeSS_EnableDx11", "enableLoadAssetDirectly",
    "enableAsyncDeleteParsedForm", "enableMemAlloc", "enableSubProgramCodeOpt",
    "enableAsyncSDFFont", "enableSRPBatcherInfoCache", "disableDefragmentation",
    "shaderDebugInfoMemoryThreshold", "dts-mode", "input-worker-thread",
    "EnableAsyncRTSO", "FileCacherPrefetch", "enablePersistentManagerOptimize",
]

MEMKW = re.compile(
    r"(gc|heap|memory|alloc|texture|mipmap|stream|upload|compress|cache|unload|bundle|"
    r"worker|thread|render|particle|buffer|pool|evict|quality|scal|cloth|solver)", re.I)


def strings(mem, start, length, minlen=6):
    mem.seek(start)
    buf = mem.read(length)
    return [(start + m.start(), m.group().decode("ascii", "replace"))
            for m in re.finditer(rb"[\x20-\x7e]{%d,}" % minlen, buf)]


def norm(s):
    return s.lower().replace("-", "").replace("_", "")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pid", type=int, required=True)
    ap.add_argument("--out", default="docs/evidence/rea")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    mem = open("/proc/%d/mem" % a.pid, "rb", 0)

    mem.seek(ENGINE_TABLE_BASE)
    tbl = mem.read(ENGINE_TABLE_LEN)
    engine_keys = []
    for i in range(0, ENGINE_TABLE_LEN, ENGINE_TABLE_STEP):
        cell = tbl[i:i + ENGINE_TABLE_STEP].split(b"\x00")[0]
        try:
            s = cell.decode("ascii")
        except Exception:
            continue
        if len(s) >= 4 and re.fullmatch(r"[A-Za-z0-9_.-]+", s):
            engine_keys.append((hex(ENGINE_TABLE_BASE + i), s))

    game_strings = strings(mem, GAME_TABLE_HINT, GAME_TABLE_LEN, 4)

    allstr = []
    for start, length in SCAN_REGIONS:
        try:
            allstr += strings(mem, start, length, 6)
        except Exception:
            pass
    calls = [{"addr": hex(s), "s": t} for s, t in allstr if "::" in t]
    props = set()
    for c in calls:
        if "::set_" in c["s"]:
            props.add(c["s"].split("::set_", 1)[1])
        elif "::get_" in c["s"]:
            props.add(c["s"].split("::get_", 1)[1])
    pmap = {norm(p): p for p in props}

    mapped, unmapped = [], []
    for k in BOOT_KEYS:
        nk = norm(k)
        hit = None
        for pn, orig in pmap.items():
            if nk == pn or pn.startswith(nk) or nk.startswith(pn):
                hit = orig
                break
        (mapped if hit else unmapped).append((k, hit))

    memkw = sorted(p for p in props if MEMKW.search(p))
    mapped_norm = {norm(v) for _, v in mapped if v}

    def external(p):
        n = norm(p)
        for m in mapped_norm:
            if n.startswith(m) or m.startswith(n):
                return True
        return False

    md = ["# Unity 引擎键表 与 内部旋钮(取自运行中进程内存, 2026-12-09)",
          "",
          "> 引擎模块 " + BT + "UnityPlayer_LVB_IBT.dll" + BT + " 被 **VMProtect** 加固(段 " + BT + ".vmp0" + BT + "/" + BT + ".vmp1" + BT + ",",
          "> objdump 看到的段大小全为 0), 磁盘字符串加密, rea/Ghidra/strings/grep 全部查不到。",
          "> 下面的表是**进程内存里的明文**, 由 " + BT + "scripts/unity_keys.py" + BT + " 提取。",
          "",
          "## 1. Unity 引擎原生命令行键表(每 64 字节一格)",
          "",
          "| 地址 | 键 |", "|---|---|"]
    for ad, s in engine_keys:
        md.append("| %s | %s%s%s |" % (ad, BT, s, BT))
    md += ["", "## 2. 游戏自定义键(游戏自己的 C# 解析)", "", "```"]
    for ad, s in game_strings[:60]:
        md.append("%-14s %s" % (ad, s[:100]))
    md += ["```", "", "## 3. boot.config 的 31 个键 -> Unity 内部属性",
           "", "**有对应** = 引擎确实按这个名字读(键名与内部属性名同源)。", "",
           "| boot.config 键 | 内部属性 |", "|---|---|"]
    for k, v in mapped:
        md.append("| %s%s%s | %s%s%s |" % (BT, k, BT, BT, v, BT))
    md += ["", "**无对应**(引擎原生表里的键, 或由游戏代码自己解析):", "", "```"]
    for k, v in unmapped:
        md.append("%s" % k)
    md += ["```", "", "## 4. 内存/渲染相关内部属性 %d 个" % len(memkw), "",
           "标记 [外部可达] 的能通过 boot.config 改; 其余**外部改不了**,",
           "要动它们只能改游戏代码路径或二进制(即\"把大游戏修成小游戏\"的真正战场)。", "",
           "| 属性 | 外部可达 |", "|---|---|"]
    for p in memkw:
        md.append("| %s%s%s | %s |" % (BT, p, BT, "[外部可达]" if external(p) else "—"))
    with open(os.path.join(a.out, "unity-player-keytables.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(md) + "\n")
    with open(os.path.join(a.out, "unity-internal-knobs.json"), "w", encoding="utf-8") as f:
        json.dump(calls, f, ensure_ascii=False, indent=1)
    idx = md.index("## 4. 内存/渲染相关内部属性 %d 个" % len(memkw))
    with open(os.path.join(a.out, "unity-memory-knobs.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(md[idx:]) + "\n")
    print("已写出:")
    for n in ("unity-player-keytables.md", "unity-internal-knobs.json", "unity-memory-knobs.md"):
        print("  %s" % os.path.join(a.out, n))
    print("引擎键 %d 个; 绑定调用 %d 条; 内存相关属性 %d 个; 键可映射 %d/%d"
          % (len(engine_keys), len(calls), len(memkw), len(mapped), len(BOOT_KEYS)))


if __name__ == "__main__":
    main()