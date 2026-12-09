#!/usr/bin/env python3
"""naraka-linux-tuning / kwin-game.py
=====================================
用 **KWin 脚本接口**(org.kde.KWin /Scripting)做窗口管理操作:
激活游戏窗口 / 隐藏或恢复 IDE 窗口 / 查询窗口状态。

为什么需要它(2026-12-09 实测结论)
--------------------------------
无人值守跑测量时, 游戏停在**公告页**(要 Space)或 **Logo 页**(要点击)。
实测三条事实:
  1. 屏幕熄灭时, 游戏 75 分钟不前进; 屏幕点亮时约 5~7 分钟前进;
  2. **屏幕点亮但游戏窗口没有焦点时, 同样不前进**;
  3. 输入注入(XTEST)会触发 Plasma 的"控制输入设备"授权框,
     用户 2026-12-09 明确选择**拒绝** -> 所以不能靠注入。
于是唯一合规的无人值守手段是: **保持屏幕常亮 + 让游戏窗口拿到焦点**,
两者都只需要窗口管理/电源管理, 不需要输入注入。

用法
    python3 scripts/kwin-game.py activate      # 激活游戏窗口(置前 + 焦点)
    python3 scripts/kwin-game.py hide-ide      # 最小化 IDE
    python3 scripts/kwin-game.py show-ide      # 恢复 IDE
    python3 scripts/kwin-game.py state         # 打印窗口状态到 stdout
"""
import json
import subprocess
import sys
import time

GAME_CAPTION = "Naraka"
IDE_CAPTIONS = ("MiniMax Code", "MCode")


def run_js(js, tag):
    path = "/tmp/naraka_kwin_%s.js" % tag
    with open(path, "w") as f:
        f.write(js)
    subprocess.run(["qdbus6", "org.kde.KWin", "/Scripting",
                    "org.kde.kwin.Scripting.loadScript", path],
                   capture_output=True, timeout=20)
    subprocess.run(["qdbus6", "org.kde.KWin", "/Scripting",
                    "org.kde.kwin.Scripting.start"],
                   capture_output=True, timeout=20)
    time.sleep(1.2)


def _ide_cond():
    return "||".join("c.indexOf('%s')>=0" % c for c in IDE_CAPTIONS)


def activate():
    js = ("var ws=workspace.windowList();var n=0;"
          "for(var i=0;i<ws.length;i++){var w=ws[i];"
          "var c=(w.caption||'').toString();"
          "if(c==='" + GAME_CAPTION + "'){n++;"
          "try{w.activate();}catch(e){}"
          "try{workspace.activeWindow=w;}catch(e2){}}}"
          "print('[kwin] activated='+n);")
    run_js(js, "activate")
    return True


def set_ide_minimized(hide):
    want = "true" if hide else "false"
    js = ("var ws=workspace.windowList();var n=0;"
          "for(var i=0;i<ws.length;i++){var w=ws[i];"
          "var c=(w.caption||'').toString();"
          "if(" + _ide_cond() + "){w.minimized=" + want + ";n++;}}"
          "print('[kwin] ide_windows='+n+' minimized=" + want + "');")
    run_js(js, "ide")


def state():
    js = ("var out=[];var a=workspace.activeWindow;"
          "out.push('active='+(a?(a.caption||''):'(none)'));"
          "var ws=workspace.windowList();"
          "for(var i=0;i<ws.length;i++){var w=ws[i];"
          "var c=(w.caption||'').toString();"
          "if(c.indexOf('Naraka')>=0||" + _ide_cond() + "){"
          "out.push(c+'|active='+w.active+'|min='+w.minimized);}}"
          "print('[kwinstate] '+out.join(' ;; '));")
    run_js(js, "state")
    return True


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "state"
    if cmd == "activate":
        activate()
    elif cmd == "hide-ide":
        set_ide_minimized(True)
    elif cmd == "show-ide":
        set_ide_minimized(False)
    elif cmd == "state":
        state()
    else:
        print(__doc__)
        sys.exit(1)
    print(json.dumps({"ok": True, "cmd": cmd}, ensure_ascii=False))


if __name__ == "__main__":
    main()
