#!/usr/bin/env python3
"""
naraka-linux-tuning / desktop-input.py
=====================================
桌面操控(点击 / 按键), 走 **xdg-desktop-portal 的 RemoteDesktop**。

为什么走 portal 而不是 XTEST
-----------------------------
2026-12-09 实测: 用 X11 XTEST 注入会触发 Plasma 的
"python3 正在请求控制输入设备" 授权框, 而且是**广范围**授权
("总是允许声称为 python3 的应用"), 用户当时选择了**拒绝**。
portal 是 XDG 桌面环境**受支持**的输入注入通道:
  - 授权粒度是**本程序**, 不是"所有 python3"
  - 授权一次后长期有效(可勾"总是允许")
  - 合成事件, 不需要 root, 也不需要 /dev/uinput
    (本机 /dev/uinput 是 root:root 600, 用户不在 input 组 -> uinput 路线不可行)

架构
----
  daemon: 建 portal 会话 -> 等授权 -> 常驻, 通过 Unix socket 接命令
  client: 连 socket 发指令(click / move / key / type / status)

用法
----
  python3 scripts/desktop-input.py daemon          # 后台跑; 首次弹一次授权框
  python3 scripts/desktop-input.py click 960 540
  python3 scripts/desktop-input.py move 1710 990
  python3 scripts/desktop-input.py key space
  python3 scripts/desktop-input.py type hello
  python3 scripts/desktop-input.py status
"""
import json
import os
import socket
import sys
import time

SOCK = "/tmp/naraka-desktop-input.sock"
DBUS_NAME = "org.freedesktop.portal.Desktop"
DBUS_PATH = "/org/freedesktop/portal/desktop"
IFACE = "org.freedesktop.portal.RemoteDesktop"
REQ_IFACE = "org.freedesktop.portal.Request"

# evdev 键码(portal 的 NotifyKeyboardKeycode 用 evdev 码, 不是 X keysym)
KEYMAP = {
    "esc": 1, "escape": 1, "enter": 28, "return": 28, "space": 57,
    "tab": 15, "backspace": 14, "delete": 51,
    "up": 103, "down": 108, "left": 105, "right": 106,
    "home": 102, "end": 107, "pageup": 104, "pagedown": 109,
}
for _i, _c in enumerate("abcdefghijklmnopqrstuvwxyz"):
    KEYMAP[_c] = 30 + _i
for _i, _c in enumerate("0123456789"):
    KEYMAP[_c] = 2 + _i
SHIFT = 42
BTN_LEFT = 272


class Portal:
    """portal RemoteDesktop 会话"""

    def __init__(self):
        import dbus
        import dbus.mainloop.glib
        from gi.repository import GLib
        self.glib = GLib
        dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
        self.bus = dbus.SessionBus()
        self.responses = {}
        # 注意: 这个 dbus-python 版本把信号体当**位置参数**传(response, results),
        # 路径要用 path_keyword 拿; 而且必须在调用方法**之前**注册, 否则响应会丢。
        self.bus.add_signal_receiver(
            self._on_response, signal_name="Response",
            dbus_interface=REQ_IFACE, path_keyword="path")
        self.desktop = self.bus.get_object(DBUS_NAME, DBUS_PATH)
        self.rd = dbus.Interface(self.desktop, IFACE)
        self.session = None
        self.session_handle = None

    def _on_response(self, response, results, path=None):
        try:
            self.responses[str(path)] = (int(response), results)
        except Exception:
            pass

    def _await(self, method, *args, timeout=180):
        """调用 portal 方法并等它的 Response 信号"""
        out = {}
        ret = method(*args)
        req_path = str(ret)
        t0 = time.time()
        while req_path not in self.responses and time.time() - t0 < timeout:
            self.glib.MainContext.default().iteration(False)
            time.sleep(0.05)
        if req_path not in self.responses:
            raise RuntimeError("portal 响应超时: " + req_path)
        code, res = self.responses.pop(req_path)
        if code != 0:
            raise RuntimeError("portal 拒绝: code=%s" % code)
        return res or {}

    def open(self):
        import dbus
        opts = {"session_handle_token": "naraka_ctl_%d" % int(time.time())}
        res = self._await(self.rd.CreateSession, opts)
        self.session = res.get("session_handle")
        if not self.session:
            raise RuntimeError("CreateSession 未返回 session_handle: %r" % (res,))
        self._await(self.rd.SelectDevices, self.session, {
            "types": dbus.UInt32(3),     # 1=keyboard 2=pointer
            "persist_mode": dbus.UInt32(2),
        })
        res = self._await(self.rd.Start, self.session, "", {
            "persist_mode": dbus.UInt32(2),
        })
        handle = res.get("session_handle") or self.session
        self.session_handle = handle
        self.obj = self.bus.get_object(DBUS_NAME, str(handle))
        self.rd = dbus.Interface(self.obj, IFACE)
        return str(handle)

    # ---- 输入动作 ----
    def _flush(self):
        self.glib.MainContext.default().iteration(False)

    def move(self, x, y):
        import dbus
        self.rd.NotifyPointerMotion(self.session_handle, {
            "x": dbus.Int32(int(x)), "y": dbus.Int32(int(y))})
        self._flush()

    def click(self, x, y, button=BTN_LEFT):
        import dbus
        self.move(x, y)
        time.sleep(0.05)
        self.rd.NotifyPointerButtonAction(self.session_handle, {
            "button": dbus.Int32(int(button)), "state": dbus.Int32(0)})
        time.sleep(0.05)
        self.rd.NotifyPointerButtonAction(self.session_handle, {
            "button": dbus.Int32(int(button)), "state": dbus.Int32(1)})
        self._flush()

    def key(self, name):
        import dbus
        code = KEYMAP.get(name.lower())
        if code is None:
            raise RuntimeError("未知按键: %s" % name)
        self.rd.NotifyKeyboardKeycode(self.session_handle, {
            "keycode": dbus.Int32(int(code)), "state": dbus.Int32(0)})
        time.sleep(0.03)
        self.rd.NotifyKeyboardKeycode(self.session_handle, {
            "keycode": dbus.Int32(int(code)), "state": dbus.Int32(1)})
        self._flush()

    def type(self, text):
        import dbus
        for ch in text:
            if ch == " ":
                self.key("space")
            elif ch.lower() in KEYMAP:
                if ch.isupper():
                    self.rd.NotifyKeyboardKeycode(self.session_handle, {
                        "keycode": dbus.Int32(SHIFT), "state": dbus.Int32(0)})
                    self.key(ch.lower())
                    self.rd.NotifyKeyboardKeycode(self.session_handle, {
                        "keycode": dbus.Int32(SHIFT), "state": dbus.Int32(1)})
                else:
                    self.key(ch)
            time.sleep(0.02)


def daemon():
    p = Portal()
    print("[daemon] 正在请求桌面操控授权(首次会弹一次 Plasma 授权框)…", flush=True)
    handle = p.open()
    print("[daemon] 会话已建立: %s" % handle, flush=True)
    print("[daemon] 授权只需这一次; 之后所有 click/key 免确认", flush=True)
    if os.path.exists(SOCK):
        os.unlink(SOCK)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(SOCK)
    srv.listen(8)
    srv.setblocking(False)
    print("[daemon] socket: %s" % SOCK, flush=True)

    def on_conn(sock, _fd, _ev):
        conn, _ = sock.accept()
        data = conn.recv(65536).decode("utf-8", "replace").strip()
        try:
            req = json.loads(data)
            cmd = req.get("cmd")
            if cmd == "click":
                p.click(req["x"], req["y"], req.get("button", BTN_LEFT))
                out = {"ok": True, "cmd": cmd}
            elif cmd == "move":
                p.move(req["x"], req["y"])
                out = {"ok": True, "cmd": cmd}
            elif cmd == "key":
                p.key(req["key"])
                out = {"ok": True, "cmd": cmd}
            elif cmd == "type":
                p.type(req.get("text", ""))
                out = {"ok": True, "cmd": cmd}
            elif cmd == "status":
                out = {"ok": True, "session": handle, "pid": os.getpid()}
            else:
                out = {"ok": False, "error": "unknown cmd: %s" % cmd}
        except Exception as e:
            out = {"ok": False, "error": str(e)}
        conn.sendall((json.dumps(out, ensure_ascii=False) + "\n").encode("utf-8"))
        conn.close()
        return True

    p.glib.unix_fd_add(p.glib.PRIORITY_DEFAULT, srv.fileno(), on_conn)
    p.glib.MainLoop().run()


def client(cmd, args):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(60)
    s.connect(SOCK)
    s.sendall((json.dumps({"cmd": cmd, **args}, ensure_ascii=False) + "\n").encode("utf-8"))
    buf = b""
    while not buf.endswith(b"\n"):
        chunk = s.recv(65536)
        if not chunk:
            break
        buf += chunk
    s.close()
    try:
        out = json.loads(buf.decode("utf-8", "replace").strip() or "{}")
    except Exception:
        out = {"ok": False, "raw": buf.decode("utf-8", "replace")}
    print(json.dumps(out, ensure_ascii=False))
    return 0 if out.get("ok") else 1


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    cmd = sys.argv[1]
    if cmd == "daemon":
        daemon()
        return 0
    if cmd == "click":
        return client("click", {"x": int(sys.argv[2]), "y": int(sys.argv[3])})
    if cmd == "move":
        return client("move", {"x": int(sys.argv[2]), "y": int(sys.argv[3])})
    if cmd == "key":
        return client("key", {"key": sys.argv[2]})
    if cmd == "type":
        return client("type", {"text": sys.argv[3] if len(sys.argv) > 3 else ""})
    if cmd == "status":
        return client("status", {})
    print(__doc__)
    return 1


if __name__ == "__main__":
    sys.exit(main())
