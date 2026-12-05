#!/bin/bash
# ============================================================================
# 小键盘映射守护进程
# ============================================================================
# 背景：accessclient.sh 用 xmodmap 把小键盘 KP_1..KP_0 映射成普通数字键，
#       从而绕开 Wine 读不出 NumLock 状态的问题（见脚本内「小键盘」一节）。
#       但 mutter 在输入法切换、键盘布局重载、显示器热插拔后会重新下发
#       XWayland 的整份键位表，xmodmap 的改动会被静默冲掉。
#
# 本脚本每 5 秒核对一次 87 号键（小键盘 1）第 0 层是不是普通 "1"，
# 被冲掉就重新写一遍；客户端进程退出后自动结束。
# 由 accessclient.sh 通过 systemd-run --user 拉起，不需要手动执行。
# ============================================================================
set -u

# 键码:目标符号。79..91 是 evdev 小键盘数字区，106/63/82/86 是 / * - +，
# 这几颗本来就不受 NumLock 影响，保持原样。
NUMPAD_MAP="79:7 80:8 81:9 83:4 84:5 85:6 87:1 88:2 89:3 90:0 91:period"

apply() {
  local kv
  for kv in $NUMPAD_MAP; do
    xmodmap -e "keycode ${kv%%:*} = ${kv##*:}" 2>/dev/null
  done
}

# 初始状态不确定性太多，先无条件写一次
apply

while :; do
  sleep 5
  pgrep -f 'CloudClient[.]exe' >/dev/null 2>&1 || exit 0
  if ! xmodmap -pke 2>/dev/null | grep -qE "^keycode +87 = 1( |$)"; then
    apply
  fi
done
