#!/bin/bash
# AccessClient Wine 运行环境（供启动脚本 source）
# 路径全部由本文件位置推导，不写死家目录，换机器/换用户名可直接用。
_ENV_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
_ROOT="$(dirname -- "$_ENV_DIR")"
export WINEPREFIX="$_ROOT/.wine-accessclient"

# 运行时绝不能设置 WINEARCH=win32，否则 wine 会在 user32 初始化时
# 稳定地 page fault（实测 10/10 崩溃）。该变量仅供 wineboot 创建前缀时使用。
unset WINEARCH

export WINE="$_ENV_DIR/wine-11.23-x86/bin/wine"
export DISPLAY="${DISPLAY:-:0}"
unset WAYLAND_DISPLAY
export WINEDEBUG=-all

# ---------------------------------------------------------------------------
# X 授权文件自动探测
# gnome-shell 每次登录都会生成 .mutter-Xwaylandauth.XXXXXX（后缀随机），
# 写死路径在重新登录后必然失效，表现为客户端静默退出，journal 里是
# "Authorization required, but no authorization protocol specified"。
# ---------------------------------------------------------------------------
_find_xauth() {
  local c
  for c in "${XAUTHORITY:-}" \
           /run/user/"$(id -u)"/.mutter-Xwaylandauth.* \
           "$HOME"/.Xauthority; do
    [ -n "$c" ] && [ -f "$c" ] || continue
    if DISPLAY=:0 XAUTHORITY="$c" xdpyinfo >/dev/null 2>&1; then
      printf '%s' "$c"; return 0
    fi
  done
  # xdpyinfo 缺失时退化为取最新的授权文件
  ls -t /run/user/"$(id -u)"/.mutter-Xwaylandauth.* 2>/dev/null | head -1
}
export XAUTHORITY="$(_find_xauth)"

# winedevice.exe = Wine 内核驱动加载服务。
# 该客户端自带的 USB 重定向 / Trace 驱动在 Wine 下会让 winedevice 稳定地
# page fault（user32+0x7F64），进而拖垮整个 wine 会话。屏蔽后实测 10/10 稳定。
# 副作用：Windows 内核级驱动（USB 重定向、读卡器）不可用，其余功能不受影响。
export WINEDLLOVERRIDES="winedevice.exe=d,winedbg.exe=d"
