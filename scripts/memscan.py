#!/usr/bin/env python3
"""
naraka-linux-tuning / memscan.py
=================================
在**运行中的游戏进程内存**里检索字符串。

为什么需要它
------------
2026-12-09 实测: 永劫的 UnityPlayer.dll(实为 UnityPlayer_LVB_IBT.dll)被
**VMProtect 加固**(段名 .vmp0/.vmp1, objdump 看到的段大小全为 0),
磁盘上的代码与字符串是加密的 —— 所以:
  * rea + Ghidra 的字符串检索 -> 空结果
  * strings / grep -> 空结果
  * **但进程内存里是解密的**

于是"引擎到底有哪些命令行/内存旋钮"这个问题, 只能在运行时问。
这个工具就是去问的: 流式扫进程内存, 找 boot.config 的键名与内存旋钮候选。

用法
----
    python3 scripts/memscan.py --pid <PID> --keys boot.config 键表
    python3 scripts/memscan.py --pid <PID> --extra "job-worker-count|mipmap"
    python3 scripts/memscan.py --pid <PID> --dump-hits out.json

注意: 需要能读 /proc/<pid>/mem(同一用户 + 该进程是自己的后代时可用)。
"""
import argparse
import json
import os
import re
import sys

DEFAULT_KEYS = [
    "gc-max-time-slice", "customized-thread-max", "job-worker-count",
    "graphics-job-worker-count", "job-worker-max-count",
    "enableconcurrentio", "compresscachesize", "FileCacherPrefetch",
    "enableMemAlloc", "disableDefragmentation", "enableUseStaticSamplers",
    "NeedPresentThread", "input-worker-thread", "shaderDebugInfoMemoryThreshold",
    "EnableAsyncRTSO", "enablePersistentManagerOptimize",
    "gfx-enable-gfx-jobs", "gfx-enable-native-gfx-jobs",
    "enableAssetBundleLoadFromAsyncOperationPriority",
    "enableFastPhysxInteractionOptim", "enableSRPBatcherInfoCache",
    "enableAsyncDeleteParsedForm", "enableLoadAssetDirectly",
    "enableSubProgramCodeOpt", "enableAsyncSDFFont",
    "enableRenderingCommandBufferTempAlloc",
    "enableSkipDisabledParticleSystemModules", "hdr-display-enabled",
    "vr-enabled", "wait-for-native-debugger", "dts-mode",
    "enableSwitchD3D12SwapChain", "XeSS_EnableDx11",
    "gfx-disable-manual-hook-streamline",
]

EXTRA_DEFAULT = (
    "incremental-gc|gc-incremental|asyncUploadTimeSlice|asyncUploadBufferSize|"
    "streamingMipmapsActive|maxQueuedFrames|texture-memory-budget|"
    "streamingMemoryBudget|mipmapStreaming|TextureStreaming|gcMaxTimeSlice|"
    "force-gc|memory-budget|gc-max-time-slice-ms"
)


def ranges_of(pid):
    out = []
    rx = re.compile(r"^([0-9a-f]+)-([0-9a-f]+)\s+(\S+)\s+([0-9a-f]+)\s+\S+\s+(\d+)\s*(.*)$")
    with open("/proc/%d/maps" % pid) as f:
        for ln in f:
            m = rx.match(ln)
            if not m:
                continue
            a = int(m.group(1), 16)
            b = int(m.group(2), 16)
            perm = m.group(3)
            name = m.group(6).strip()
            if "r" not in perm:
                continue
            if b - a > 512 * 1024 * 1024:
                continue
            out.append((a, b, perm, name))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pid", type=int, required=True)
    ap.add_argument("--keys", default=",".join(DEFAULT_KEYS))
    ap.add_argument("--extra", default=EXTRA_DEFAULT)
    ap.add_argument("--chunk", type=int, default=4 * 1024 * 1024)
    ap.add_argument("--out", default=None)
    ap.add_argument("--max-mb", type=int, default=8192)
    a = ap.parse_args()

    keys = [k for k in a.keys.split(",") if k]
    extras = [k for k in a.extra.split("|") if k]
    pats = {}
    for k in keys + extras:
        pats[k.encode()] = ("ascii", k)
        pats[k.encode("utf-16-le")] = ("utf16", k)

    rngs = ranges_of(a.pid)
    total = sum(b - x for x, b, p, n in rngs)
    print("可读映射 %d 段, 合计 %.1f MB" % (len(rngs), total / 1048576.0), flush=True)

    mem = open("/proc/%d/mem" % a.pid, "rb", 0)
    hits = []
    scanned = 0
    limit = a.max_mb * 1024 * 1024
    for start, end, perm, name in rngs:
        if scanned > limit:
            break
        size = end - start
        if size > limit:
            end = start + limit
            size = limit
        try:
            mem.seek(start)
            prev = b""
            pos = start
            while pos < end:
                data = mem.read(min(a.chunk, end - pos))
                if not data:
                    break
                scanned += len(data)
                buf = prev + data
                for pat, (kind, key) in pats.items():
                    i = buf.find(pat)
                    while i != -1:
                        addr = pos - len(prev) + i
                        hits.append({"key": key, "kind": kind, "addr": hex(addr),
                                     "mapping": name, "perm": perm})
                        i = buf.find(pat, i + 1)
                        if len(hits) > 500:
                            break
                prev = buf[-256:]
                pos += len(data)
        except Exception as e:
            print("  读取 %s 失败: %s" % (name, e))
    mem.close()
    print("已扫描 %.1f MB, 命中 %d 处" % (scanned / 1048576.0, len(hits)))
    uniq = {}
    for h in hits:
        uniq.setdefault((h["key"], h["kind"]), h)
    for (key, kind), h in sorted(uniq.items()):
        print("  %-28s %-6s %-18s %s" % (key, kind, h["addr"], h["mapping"][:60]))
    if a.out:
        with open(a.out, "w", encoding="utf-8") as f:
            json.dump({"pid": a.pid, "scanned_mb": round(scanned / 1048576.0, 1),
                       "hits": hits}, f, ensure_ascii=False, indent=2)
        print("已写出 %s" % a.out)


if __name__ == "__main__":
    main()
