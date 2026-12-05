#!/usr/bin/env python3
"""验证小键盘重映射是否真的改变了 X 客户端看到的 keysym。

做法：开一个临时窗口抢焦点并抓键盘（XGrabKeyboard），用 /dev/uinput 注入
一颗小键盘按键，看窗口收到 KeyPress 的 keysym 是 KP_1（未重映射）
还是 1（重映射生效）。结束前把焦点还给原来的窗口。

用法：test_numpad_keysym.py [KP1]
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import uinput_key  # noqa: E402

from Xlib import X, XK, display  # noqa: E402


def main():
    name = sys.argv[1] if len(sys.argv) > 1 else "KP1"
    d = display.Display()
    screen = d.screen()
    old_focus = d.get_input_focus().focus

    w = screen.root.create_window(
        10, 10, 100, 100, 0, screen.root_depth,
        X.InputOutput, X.CopyFromParent,
        event_mask=X.KeyPressMask | X.KeyReleaseMask | X.FocusChangeMask,
        override_redirect=True,
    )
    w.map()
    d.sync()
    time.sleep(0.2)
    d.set_input_focus(w, X.RevertToParent, X.CurrentTime)
    d.sync()

    grabbed = False
    try:
        d.grab_keyboard(w, False, X.GrabModeAsync, X.GrabModeAsync, X.CurrentTime)
        d.sync()
        grabbed = True
    except Exception:
        pass

    # 注入放在抓键盘之后：uinput 建虚拟设备本身要等 udev 认出来
    import threading
    threading.Thread(target=uinput_key.tap, args=(name, 1), daemon=True).start()

    got = []
    deadline = time.time() + 6
    while time.time() < deadline and not got:
        while d.pending_events():
            ev = d.next_event()
            if ev.type == X.KeyPress:
                ks = d.keycode_to_keysym(ev.detail, 0)
                got.append((ev.detail, ks))
        if not got:
            time.sleep(0.05)

    if grabbed:
        d.ungrab_keyboard(X.CurrentTime)
    try:
        d.set_input_focus(old_focus, X.RevertToParent, X.CurrentTime)
    except Exception:
        pass
    w.destroy()
    d.sync()

    if not got:
        print("未捕获到按键（焦点或注入失败）")
        return 2

    kc, ks = got[0]
    nm = XK.keysym_to_string(ks) or hex(ks)
    print(f"keycode={kc} keysym={hex(ks)} ({nm})")
    if ks == XK.XK_1:
        print("=> 重映射生效：小键盘送出的是普通数字键 1")
        return 0
    print(f"=> 仍是 {nm}，重映射未生效")
    return 1


if __name__ == "__main__":
    sys.exit(main())
