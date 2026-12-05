#!/usr/bin/env python3
"""通过 /dev/uinput 注入一次真实按键事件。

为什么需要这个：Wine 的 GetKeyState(VK_NUMLOCK) 由「按过 NumLock 键」驱动翻转，
不是实时读 X 的 Mod2 锁定位。直接用 XkbLockModifiers 改 X 状态，Wine 完全不知道，
客户端上报给远端的仍然是 Numlock[0]。

走 uinput 创建虚拟键盘，内核 -> libinput -> mutter -> XWayland -> Wine 全链路
都把它当物理按键，Wine 必然会更新自己的切换位。

用法：uinput_key.py <KEY_NAME> [次数]
  KEY_NAME 取 linux/input-event-codes.h 里的名字，如 NUMLOCK / CAPSLOCK
"""
import ctypes, os, sys, time, fcntl

UI_DEV_CREATE = 0x5501
UI_DEV_DESTROY = 0x5502
UI_SET_EVBIT = 0x40045564
UI_SET_KEYBIT = 0x40045565
EV_SYN, EV_KEY = 0x00, 0x01

KEYCODES = {
    "NUMLOCK": 69,
    "CAPSLOCK": 58,
    "SCROLLLOCK": 70,
    # 小键盘数字区（linux/input-event-codes.h）。用来验证 xmodmap 是否真的
    # 把 KP_* 变成了普通数字键，见 test_numpad_keysym.py。
    "KP0": 82, "KP1": 79, "KP2": 80, "KP3": 81, "KP4": 75,
    "KP5": 76, "KP6": 77, "KP7": 71, "KP8": 72, "KP9": 73,
    "KPDOT": 83,
}


class InputEvent(ctypes.Structure):
    _fields_ = [
        ("sec", ctypes.c_long),
        ("usec", ctypes.c_long),
        ("type", ctypes.c_ushort),
        ("code", ctypes.c_ushort),
        ("value", ctypes.c_int),
    ]


def emit(fd, etype, code, value):
    ev = InputEvent(0, 0, etype, code, value)
    os.write(fd, bytes(ev))


def tap(name, count=1):
    code = KEYCODES[name.upper()]
    fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
    try:
        fcntl.ioctl(fd, UI_SET_EVBIT, EV_KEY)
        fcntl.ioctl(fd, UI_SET_KEYBIT, code)
        # 创建虚拟键盘设备。
        # 注意：内核按 sizeof(struct uinput_user_dev) 校验写入长度，必须带上
        # absmax/absmin/absfuzz/absflat 四个 ABS_CNT(64) 长度数组，否则 EINVAL。
        class UInputUserDev(ctypes.Structure):
            _fields_ = [
                ("name", ctypes.c_char * 80),
                ("id_bustype", ctypes.c_ushort),
                ("id_vendor", ctypes.c_ushort),
                ("id_product", ctypes.c_ushort),
                ("id_version", ctypes.c_ushort),
                ("ff_effects_max", ctypes.c_uint32),
                ("absmax", ctypes.c_int32 * 64),
                ("absmin", ctypes.c_int32 * 64),
                ("absfuzz", ctypes.c_int32 * 64),
                ("absflat", ctypes.c_int32 * 64),
            ]
        dev = UInputUserDev()
        dev.name = b"accessclient-keyhelper"
        dev.id_bustype = 0x03  # BUS_USB
        dev.id_vendor = 0x1234
        dev.id_product = 0x5678
        dev.id_version = 1
        os.write(fd, bytes(dev))
        fcntl.ioctl(fd, UI_DEV_CREATE)
        time.sleep(0.8)  # 等 udev / libinput 认出设备
        for _ in range(count):
            emit(fd, EV_KEY, code, 1)
            emit(fd, EV_SYN, 0, 0)
            time.sleep(0.05)
            emit(fd, EV_KEY, code, 0)
            emit(fd, EV_SYN, 0, 0)
            time.sleep(0.15)
        time.sleep(0.3)
        fcntl.ioctl(fd, UI_DEV_DESTROY)
    finally:
        os.close(fd)


if __name__ == "__main__":
    name = sys.argv[1] if len(sys.argv) > 1 else "NUMLOCK"
    n = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    tap(name, n)
    print(f"已注入 {name} x{n}")
