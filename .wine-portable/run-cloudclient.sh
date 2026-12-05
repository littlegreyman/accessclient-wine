#!/bin/bash
# 直接前台启动 CloudClient（调试用；日常请用仓库根目录的 accessclient.sh）
# 关键点：
#  1) 不设置 WINEARCH —— 否则 user32 初始化时稳定 page fault（实测 10/10 崩）
#  2) 虚拟桌面尺寸见 accessclient.sh，避免按物理像素铺满
#  3) 软件渲染 —— 规避 EGL 扩展缺失导致的 OpenGL 初始化失败
#  4) 抑制 winedbg 弹窗 —— 崩溃时不弹出调试器干扰操作
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/env.sh"

cd "$WINEPREFIX/drive_c/Program Files/Huawei/HDPClient" || exit 1

export LIBGL_ALWAYS_SOFTWARE=1
export WINEDLLOVERRIDES="winedbg.exe=d"

"$WINE" CloudClient.exe
echo "CLOUDCLIENT_EXIT=$?"
