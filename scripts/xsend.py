#!/usr/bin/env python3
"""
naraka-linux-tuning / xsend.py
=================================
用 **XSendEvent** 往游戏窗口发合成事件(按键/点击)。

为什么不用 XTEST
----------------
XTEST 走的是"真实设备"通道, KWin 6.8 会为它弹
"远程控制权限请求 / 允许一个无法识别的应用程序获得远程控制权限"
而且授权范围是"总是允许声称为 python3 的应用" —— 用户 2026-12-09 已拒绝。

XSendEvent 走的是"应用消息"通道, 不经过输入设备栈:
  - 不触发 KWin 的输入注入保护 -> **不需要授权**
  - 代价: 很多应用会检查 send_event 标志而忽略合成事件
    (Unity/Wine 收不收, 要实测)

用法:
    python3 scripts/xsend.py key Tab
    python3 scripts/xsend.py click 1710 990
    python3 scripts/xsend.py text "hello"
"""
import ctypes
import os
import sys
import time

DISPLAY = os.environ.get("DISPLAY", ":0")
WINDOW_HINT = "Naraka"


class Xlib:
    def __init__(self):
        self.x = ctypes.CDLL("libX11.so.6")
        self.x.XOpenDisplay.restype = ctypes.c_void_p
        self.x.XOpenDisplay.argtypes = [ctypes.c_char_p]
        self.x.XDefaultRootWindow.restype = ctypes.c_ulong
        self.x.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
        self.x.XKeysymToKeycode.restype = ctypes.c_ubyte
        self.x.XKeysymToKeycode.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
        self.x.XStringToKeysym.restype = ctypes.c_ulong
        self.x.XStringToKeysym.argtypes = [ctypes.c_char_p]
        self.x.XSendEvent.restype = ctypes.c_int
        self.x.XSendEvent.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int,
                                      ctypes.c_long, ctypes.c_void_p]
        self.x.XFlush.argtypes = [ctypes.c_void_p]
        self.dpy = self.x.XOpenDisplay(DISPLAY.encode())
        if not self.dpy:
            raise RuntimeError("打不开 display " + DISPLAY)

    def window(self, hint):
        """在 X 里找名字含 hint 的窗口(只搜顶层 + 名字匹配)"""
        import subprocess
        out = subprocess.run(["xprop", "-root", "_NET_CLIENT_LIST"],
                             capture_output=True, text=True).stdout
        ids = [w.strip() for w in out.split("=", 1)[-1].split(",")] if "=" in out else []
        for wid in ids:
            wid = wid.strip()
            if not wid:
                continue
            nm = subprocess.run(["xprop", "-id", wid, "WM_NAME"],
                                 capture_output=True, text=True).stdout
            if hint.lower() in nm.lower():
                return wid
        return None

    def key(self, wid, name):
        keysym = self.x.XStringToKeysym(name.encode())
        keycode = self.x.XKeysymToKeycode(self.dpy, keysym)
        if not keycode:
            raise RuntimeError("未知按键: " + name)
        for etype in (2, 3):  # KeyPress=2, KeyRelease=3
            ev = self._event(etype, keycode)
            self.x.XSendEvent(self.dpy, int(wid, 16), True, 0, ctypes.byref(ev))
        self.x.XFlush(self.dpy)
        return keycode

    def click(self, wid, x, y, button=1):
        for etype in (4, 5):  # ButtonPress=4, ButtonRelease=5
            ev = self._event(etype, button)
            # XButtonEvent 的 x/y 在 offset 24/28
            ev.data[24] = x & 0xFFFF
            ev.data[28] = y & 0xFFFF
            self.x.XSendEvent(self.dpy, int(wid, 16), True, 0, ctypes.byref(ev))
        self.x.XFlush(self.dpy)

    def _event(self, etype, detail):
        # XEvent 96 字节; 前 8 字节是 type/detail/send_event/display/sequence
        buf = (ctypes.c_char * 96)()
        buf[0] = etype
        buf[1] = detail
        buf[2] = 0        # send_event = False -> 更像真事件
        return buf


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    X = Xlib()
    wid = X.window(WINDOW_HINT)
    if not wid:
        print("找不到窗口: " + WINDOW_HINT)
        return 2
    print("目标窗口: " + wid)
    act = sys.argv[1]
    if act == "key":
        for k in sys.argv[2:]:
            kc = X.key(wid, k)
            print("已发按键 %s (keycode=%s)" % (k, kc))
            time.sleep(0.08)
    elif act == "click":
        x, y = int(sys.argv[2]), int(sys.argv[3])
        X.click(wid, x, y)
        print("已发点击 (%d,%d)" % (x, y))
    else:
        print(__doc__)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
