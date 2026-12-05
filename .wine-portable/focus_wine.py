#!/usr/bin/env python3
"""把 X 输入焦点交给 Wine 桌面窗口。

用途：uinput 注入的按键会送到「当前焦点窗口」，若焦点不在客户端上，
X 侧状态会翻转但 Wine 收不到，修复就落空了。所以注入前先强制聚焦。
"""
import sys
from Xlib import X, display

NAME = "Wine Desktop"


def walk(w, depth=0):
    out = []
    if depth > 6:
        return out
    try:
        n = w.get_wm_name()
        if n and NAME in str(n):
            out.append(w)
        for c in w.query_tree().children:
            out += walk(c, depth + 1)
    except Exception:
        pass
    return out


def main():
    d = display.Display()
    root = d.screen().root
    wins = walk(root)
    if not wins:
        print("NOT_FOUND")
        return 1
    w = max(wins, key=lambda x: x.get_geometry().width * x.get_geometry().height)
    d.set_input_focus(w, X.RevertToParent, X.CurrentTime)
    d.sync()
    f = d.get_input_focus().focus
    ok = f.id == w.id
    print(("FOCUSED" if ok else "FOCUS_FAILED") + f" 0x{w.id:x}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
