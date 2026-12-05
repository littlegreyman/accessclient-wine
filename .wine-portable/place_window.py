#!/usr/bin/env python3
"""把 Wine Desktop 窗口摆到主屏正中，并置于最前。

背景（都由实测得出）：
  1. Wine 默认按主屏物理像素铺满窗口，字号过小，而且客户区与窗口框架的
     坐标会错开一截，鼠标点不准。所以先用 Wine 虚拟桌面限定尺寸
     （见 accessclient.sh），再由本脚本摆位。
  2. 主屏原点不一定是 (0,0)：多显示器时 X 根窗口跨越所有屏，必须取
     「主显示器」的几何来居中，否则窗口会被摆到屏幕外，看起来像没启动。
  3. 铺满全屏的应用会压住新开的窗口，表现为「已启动但什么都看不到」，
     因此要显式请求激活并置顶。

用法：
  place_window.py            摆位 + 置顶
  place_window.py 1920 1080  指定尺寸（一般由虚拟桌面决定，通常不用传）
"""
import re
import subprocess
import sys

from Xlib import X, display, protocol

TARGET = "Wine Desktop"


def primary_geometry(d):
    """返回主显示器的 (x, y, w, h)；取不到就退化成整个屏幕。"""
    try:
        out = subprocess.run(
            ["xrandr", "--query"], capture_output=True, text=True, timeout=5
        ).stdout
        for line in out.splitlines():
            # 形如：DP-3 connected primary 5120x2880+3840+0 (normal ...)
            if " connected primary " in line:
                m = re.search(r"(\d+)x(\d+)\+(-?\d+)\+(-?\d+)", line)
                if m:
                    w, h, x, y = (int(v) for v in m.groups())
                    return x, y, w, h
    except Exception:
        pass
    s = d.screen()
    return 0, 0, s.width_in_pixels, s.height_in_pixels


def find_windows(d):
    """递归遍历窗口树，收集名字匹配且已显示的窗口。"""
    found = []

    def walk(w, depth=0):
        if depth > 6:
            return
        try:
            name = w.get_wm_name()
            attrs = w.get_attributes()
            geom = w.get_geometry()
        except Exception:
            return
        if name and TARGET in str(name) and attrs.map_state == X.IsViewable:
            found.append((w, geom.width, geom.height))
        try:
            for c in w.query_tree().children:
                walk(c, depth + 1)
        except Exception:
            pass

    walk(d.screen().root)
    return found


def send_root_message(d, win, atom_name, data):
    """向根窗口投递 EWMH 客户端消息，交给窗口管理器处理（XWayland 下必须走这条）。"""
    ev = protocol.event.ClientMessage(
        window=win,
        client_type=d.intern_atom(atom_name),
        data=(32, data),
    )
    mask = X.SubstructureRedirectMask | X.SubstructureNotifyMask
    d.screen().root.send_event(ev, event_mask=mask)
    d.flush()


def activate(d, win):
    """请求窗口管理器激活窗口：置顶 + 聚焦。source=2 表示由分页器/工具发起。"""
    send_root_message(d, win, "_NET_ACTIVE_WINDOW", [2, X.CurrentTime, 0, 0, 0])


def set_above(d, win, enable=True):
    """切换 _NET_WM_STATE_ABOVE：保持在普通窗口之上，避免再次被压住。"""
    action = 1 if enable else 0  # 1=_NET_WM_STATE_ADD, 0=_NET_WM_STATE_REMOVE
    above = d.intern_atom("_NET_WM_STATE_ABOVE")
    send_root_message(d, win, "_NET_WM_STATE", [action, above, 0, 1, 0])


def main():
    want_w = int(sys.argv[1]) if len(sys.argv) > 1 else None
    want_h = int(sys.argv[2]) if len(sys.argv) > 2 else None

    d = display.Display()
    wins = find_windows(d)
    if not wins:
        print("未找到 Wine Desktop 窗口")
        return 1

    # 取最大的那个（真正的桌面容器），用它的父窗口（窗口管理器的框架）来操作
    win, gw, gh = max(wins, key=lambda t: t[1] * t[2])
    try:
        parent = win.query_tree().parent
        target = parent if parent and parent.id != d.screen().root.id else win
    except Exception:
        target = win

    if want_w and want_h:
        try:
            target.configure(width=want_w, height=want_h)
            d.sync()
            gw, gh = want_w, want_h
        except Exception:
            pass

    mx, my, mw, mh = primary_geometry(d)
    px = mx + (mw - gw) // 2
    py = my + (mh - gh) // 2
    try:
        target.configure(x=px, y=py)
        d.sync()
    except Exception as e:
        print(f"摆位失败：{e}")

    # 不置顶就完全看不到客户端（被铺满屏幕的应用挡住）
    set_above(d, target, True)
    activate(d, target)
    d.sync()

    g = target.get_geometry()
    print(f"已就位并置顶 0x{target.id:x}: {g.width}x{g.height} @ ({px},{py})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
