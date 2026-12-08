#!/usr/bin/env python3
"""
naraka-linux-tuning / hudfps.py
===============================
DXVK HUD 帧率取证。

设计取舍 (为什么不用 OCR)
-------------------------
DXVK HUD 用带描边的点阵字体, 实测 tesseract 100% 识别失败
(各种 psm / 阈值 / 放大倍数组合都试过, 全部返回空字符串)。
所以本工具**不做 OCR**, 改为:
  1. 自动连续抓 N 张 HUD 截图
  2. 自动定位 HUD 的 FPS 行 (纯像素算法, 不依赖固定坐标)
  3. 把每张图的 FPS 行**拼接成一张对照图**
  4. 由 **AI 代理直接读这张图**得出数值

这比 OCR 更可靠, 而且天然适合"仓库给 AI 读"的设计:
AI 本来就能看图, 不必去猜字体。

用法:
    python3 scripts/hudfps.py sample 10        # 抓 10 张, 拼成一张图
    python3 scripts/hudfps.py sample 10 --raw  # 额外保留完整截图
输出:
    /tmp/naraka_hud_montage.png   <-- AI 读这张
    /tmp/naraka_hud_samples/      <-- 每次采样的完整截图 + GPU 状态
"""

import os
import shutil
import subprocess
import sys
import time

OUTDIR = "/tmp/naraka_hud_samples"
MONTAGE = "/tmp/naraka_hud_montage.png"
SHOT = "/tmp/naraka_hud.png"


def capture(path=SHOT):
    subprocess.run(["spectacle", "-b", "-n", "-o", path],
                   capture_output=True, timeout=45)
    return path if os.path.exists(path) else None


def find_fps_line(im):
    """
    定位 DXVK HUD 的 FPS 行。

    DXVK HUD 的四行(devinfo 三行 + FPS 一行) 在 1920x1080 下是固定排布:
        line0 y=14..24   NVIDIA <GPU 型号>
        line1 y=32..51   Driver: <驱动>
        line2 y=58..68   Version: <版本>
        line3 y=76..95   FPS: <数值>     <-- 我们要的
    实测: FPS 标签是红/粉色, 数字是白色, 且**数字一定紧跟在冒号后面**。
    所以: 在 y=70..110 区间里找最靠右的一组"连续白色字符", 往前回溯到标签即可。
    """
    import numpy as np
    from PIL import Image
    g = np.array(im.convert("L"))
    h, w = g.shape
    sy = h / 1080.0
    sx = w / 1920.0
    y0, y1 = int(70 * sy), int(112 * sy)
    x1 = int(340 * sx)
    seg = g[y0:y1, :x1]
    # FPS 行可能整体上下浮动几像素, 逐行找
    best = None
    for off in range(0, 10):
        rows = (seg[off:off + 22] > 175).sum(axis=1)
        if rows.max() >= 12:
            idx = [i for i, v in enumerate(rows) if v >= 6]
            if len(idx) >= 8:
                best = (y0 + off + idx[0], y0 + off + idx[-1] + 1)
                break
    if best is None:
        return None
    return best


def crop_fps_line(path):
    from PIL import Image
    im = Image.open(path)
    band = find_fps_line(im)
    if not band:
        return None
    y0, y1 = band
    crop = im.crop((0, max(0, y0 - 3), 460, y1 + 4))
    return crop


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


def sample(n=10, interval=2.0, keep_raw=False):
    from PIL import Image
    if os.path.isdir(OUTDIR):
        shutil.rmtree(OUTDIR)
    os.makedirs(OUTDIR)
    crops = []
    meta = []
    for i in range(n):
        p = capture()
        if not p:
            print("  #%02d 截图失败" % (i + 1))
            continue
        crop = crop_fps_line(p)
        g = gpu_sample()
        ts = time.strftime("%H:%M:%S")
        if crop:
            crops.append(crop)
            meta.append((ts, g))
            print("  #%02d  %s  FPS行 y=?  GPU: %s" % (i + 1, ts, g))
        else:
            print("  #%02d  %s  未定位到 FPS 行  GPU: %s" % (i + 1, ts, g))
        if keep_raw:
            shutil.copy(p, os.path.join(OUTDIR, "raw_%02d.png" % (i + 1)))
        with open(os.path.join(OUTDIR, "samples.txt"), "a") as f:
            f.write("#%02d %s %s\n" % (i + 1, ts, g))
        if i < n - 1:
            time.sleep(interval)
    if not crops:
        print("没有可用样本")
        return
    # 拼接: 每行左边标序号, 右边是 FPS 行裁剪
    W = max(c.width for c in crops)
    H = sum(c.height + 4 for c in crops)
    canvas = Image.new("L", (W + 90, H), 0)
    y = 0
    from PIL import ImageDraw
    d = ImageDraw.Draw(canvas)
    for i, c in enumerate(crops):
        canvas.paste(c, (90, y))
        d.text((4, y + 2), "#%02d" % (i + 1), fill=255)
        y += c.height + 4
    canvas = canvas.resize((canvas.width * 3, canvas.height * 3), Image.LANCZOS)
    canvas.save(MONTAGE)
    print()
    print("拼接图已生成: %s  (%d 个样本)" % (MONTAGE, len(crops)))
    print("请由 AI 代理**直接读这张图**读出每行 FPS 数字。")
    print("每次采样的时间与 GPU 状态见 %s/samples.txt" % OUTDIR)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "sample"
    if cmd == "sample":
        n = int(sys.argv[2]) if len(sys.argv) > 2 else 10
        keep = "--raw" in sys.argv
        sample(n, keep_raw=keep)
    else:
        print(__doc__)
        sys.exit(1)
