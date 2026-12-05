#!/usr/bin/env bash
# ============================================================================
# AccessClient —— 在 Linux（Wine）上运行华为 FusionAccess HDP 客户端的启动器
# ============================================================================
# 命令与选项用 `./accessclient.sh --help` 查看，这里只留「为什么这么写」。
#
# 设计要点（均为实测得出，改动前请先看注释）：
#  1. 必须在「无 seccomp、无 4GB 虚拟内存限制」的干净环境里跑。
#     工具沙箱会杀掉所有 32 位进程（连 32 位 ld.so 都段错误），
#     所以统一用 systemd 用户单元拉起。
#  2. 运行时不能设 WINEARCH=win32，否则 wine 在 user32 初始化时稳定 page fault。
#  3. 必须屏蔽 winedevice.exe：客户端自带的 USB/Trace 驱动会让它崩溃（10/10 复现）。
#  4. Wine 虚拟桌面限定 2K，否则客户端按 5120x2880 物理像素铺窗口，
#     字极小且客户区与窗口框架坐标错位，鼠标点不准。
#  5. X 授权文件必须动态探测：gnome-shell 每次登录都会换随机后缀，
#     写死路径会在重新登录后静默失败（客户端连不上 X 直接退出）。
#  6. 小键盘不靠 NumLock —— 直接把小键盘键位映射成普通数字键。
#     原因见下面「小键盘」一节，改回 NumLock 方案前请先看那段说明。
#  7. 所有路径都从脚本自身位置推导，不写死家目录：换机器、换用户名都能直接跑，
#     也不会把本地路径带到公开仓库里。
# ============================================================================
set -u

PROG="accessclient.sh"
VERSION="1.0.0"

# 脚本自身所在目录：兼容软链接、相对路径调用、从 .desktop 启动
SELF="$(readlink -f -- "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "$0")"
SELF_DIR="$(cd -- "$(dirname -- "$SELF")" && pwd)"

BASE="$SELF_DIR/.wine-portable"
PREFIX="$SELF_DIR/.wine-accessclient"
CLIENT_DIR="$PREFIX/drive_c/Program Files/Huawei/HDPClient"
WINE="$BASE/wine-11.23-x86/bin/wine"

DISPLAY_NUM="${DISPLAY:-:0}"
export DISPLAY="$DISPLAY_NUM"

WIDTH=5120
HEIGHT=2880
DPI=192
UNIT="ac-client"
QUIET=0
CMD="start"
SUB=""

die() {  # 参数错误统一走这里：退出码 2，并提示怎么看帮助
  printf '%s: %s\n' "$PROG" "$1" >&2
  printf '试试 %s --help\n' "$PROG" >&2
  exit 2
}

usage() {
  cat <<EOF
$PROG $VERSION —— 在 Linux（Wine）上运行华为 FusionAccess HDP 客户端

用法:
  $PROG [命令] [选项]

命令:
  start             启动客户端并置顶（缺省命令）
  stop              停止客户端、还原小键盘键位
  restart           先 stop 再 start，改了配置后用它
  toggle            运行中则停止，否则启动（桌面图标用的就是它）
  untop             取消窗口置顶
  numpad            重新应用小键盘重映射（切输入法后失灵时用）
  numpad off        把小键盘还原成 KP_*（数字/方向键随 NumLock 切换）
  numlock           注入一次 NumLock 按键（历史方案，对本客户端无效，仅排错用）
  led               打印小键盘映射状态与客户端上报的 LED 值
  help              显示本帮助（等同 -h）

选项:
  -h, --help            显示本帮助并退出
  -V, --version         显示版本并退出
  -w, --width <像素>    虚拟桌面宽度，默认 5120
      --height <像素>   虚拟桌面高度，默认 2880
  -d, --dpi <数值>      字号 DPI：96 原始 / 144 1.5 倍 / 192 2 倍（默认）
  -q, --quiet           不弹桌面通知（无终端环境下默认会弹）

旧写法（位置参数，仍然支持）:
  $PROG [宽度] [高度] [DPI]

示例:
  $PROG                              按默认 5120x2880、2 倍字号启动
  $PROG 3840 2160 144                1.5 倍字号
  $PROG --dpi 96                     只改字号，尺寸用默认
  $PROG -w 2560 --height 1440 -d 96  小尺寸 + 原始字号
  $PROG numpad off                   还原小键盘，当方向键用
  $PROG restart                      改完配置后重启

退出码:
  0  成功
  1  运行时失败（启动失败、找不到 X 会话、注入失败等）
  2  参数错误（未知命令或选项、数值不合法）

更多说明见仓库根目录的 README.md。
EOF
}

# ---------- 参数解析 ----------
# 约定：选项可出现在命令前后；`--` 之后一律当位置参数；
# 第一个位置参数是命令（start/stop/…），若为纯数字则按旧写法的尺寸处理。
POS=()
OPT_W=""; OPT_H=""; OPT_D=""

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help|help)   usage; exit 0 ;;
    -V|--version)     printf '%s %s\n' "$PROG" "$VERSION"; exit 0 ;;
    -q|--quiet)       QUIET=1; shift ;;
    -w|--width)       [ $# -ge 2 ] || die "选项 $1 缺少参数"; OPT_W="$2"; shift 2 ;;
    --width=*)        OPT_W="${1#*=}"; shift ;;
    --height)         [ $# -ge 2 ] || die "选项 $1 缺少参数"; OPT_H="$2"; shift 2 ;;
    --height=*)       OPT_H="${1#*=}"; shift ;;
    -d|--dpi)         [ $# -ge 2 ] || die "选项 $1 缺少参数"; OPT_D="$2"; shift 2 ;;
    --dpi=*)          OPT_D="${1#*=}"; shift ;;
    --)               shift; while [ $# -gt 0 ]; do POS+=("$1"); shift; done ;;
    -*)               die "未知选项：$1" ;;
    *)                POS+=("$1"); shift ;;
  esac
done

is_int() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

if [ ${#POS[@]} -gt 0 ]; then
  case "${POS[0]}" in
    start|stop|restart|toggle|untop|numpad|numlock|led) CMD="${POS[0]}"; SUB="${POS[1]:-}" ;;
    *) is_int "${POS[0]}" || die "未知命令：${POS[0]}"
       WIDTH="${POS[0]}"; HEIGHT="${POS[1]:-$HEIGHT}"; DPI="${POS[2]:-$DPI}" ;;
  esac
fi

# 显式选项优先于位置参数
[ -n "$OPT_W" ] && WIDTH="$OPT_W"
[ -n "$OPT_H" ] && HEIGHT="$OPT_H"
[ -n "$OPT_D" ] && DPI="$OPT_D"

is_int "$WIDTH" || die "宽度必须是正整数：$WIDTH"
is_int "$HEIGHT" || die "高度必须是正整数：$HEIGHT"
is_int "$DPI" || die "DPI 必须是正整数：$DPI"
[ "$WIDTH" -ge 320 ] && [ "$WIDTH" -le 16384 ] || die "宽度应在 320-16384 之间：$WIDTH"
[ "$HEIGHT" -ge 240 ] && [ "$HEIGHT" -le 16384 ] || die "高度应在 240-16384 之间：$HEIGHT"
[ "$DPI" -ge 72 ] && [ "$DPI" -le 480 ] || die "DPI 应在 72-480 之间：$DPI"
WIDTH=$((WIDTH)); HEIGHT=$((HEIGHT)); DPI=$((DPI))

# ---------- 桌面通知 ----------
# 从应用面板 / 桌面图标启动时没有终端，输出全部丢弃，
# 因此用桌面通知告知结果，避免「点了没反应」的错觉。
notify() {
  [ "${QUIET:-0}" = 1 ] && return 0
  [ -t 1 ] && return 0
  command -v notify-send >/dev/null 2>&1 && \
    notify-send -a AccessClient -i "$SELF_DIR/icons/accessclient.png" "AccessClient" "${1:-}" >/dev/null 2>&1
  return 0
}

# ---------- 探测 X 授权文件 ----------
# gnome-shell 每次登录都会换随机后缀，所以必须逐个试，不能写死路径。
find_xauth() {
  local c
  for c in "${XAUTHORITY:-}" \
           /run/user/"$(id -u)"/.mutter-Xwaylandauth.* \
           "$HOME"/.Xauthority; do
    [ -n "$c" ] && [ -f "$c" ] || continue
    if DISPLAY="$DISPLAY_NUM" XAUTHORITY="$c" xdpyinfo >/dev/null 2>&1; then
      printf '%s' "$c"; return 0
    fi
  done
  return 1
}

# ---------- 小键盘：把键位映射成普通数字键 ----------
# 为什么不再折腾 NumLock（三轮实测的结论，别再改回去）：
#   现象 —— 登录页（客户端自己的 Qt 输入框）用小键盘打 IP 一切正常，
#           连上虚拟机后小键盘按下去毫无反应；X 侧 NumLock 开或关都一样。
#   证据 —— 客户端每次会话都会打印
#             "ClientLeds:0<=c0-n0-s0"（本机 LED）和
#             "Send client led flags: ... Numlock[0] ..."（上报给远端）
#           12 个历史会话、包括登录页小键盘正常工作的那些，全部是 n0。
#           即 Wine 的 VK_NUMLOCK 切换位在客户端那条输入线程上恒为 0，
#           用 uinput 注入真实按键（WINEDEBUG=+key 已确认 vkey=0090 到达）
#           也只能翻转 X 侧与当前队列，读 LED 的线程永远看不到。
#   后果 —— 远端被强制 NumLock 关，小键盘数字键变成方向键，桌面上看不出反应。
#   做法 —— 不跟 Wine 的状态机较劲：直接用 xmodmap 把 KP_1..KP_0/KP_Decimal
#           映射成普通数字键位。Wine 于是把它当主键区 "1" 处理
#           （VK_1 + 扫描码 0x02），客户端转发过去远端只会打出 "1"，
#           与两边 NumLock 状态彻底无关。
#   代价 —— 客户端运行期间小键盘不再能当方向键用；`numpad off` 可还原。
NUMPAD_MAP="79:7 80:8 81:9 83:4 84:5 85:6 87:1 88:2 89:3 90:0 91:period"
NUMPAD_KEYS="79|80|81|83|84|85|87|88|89|90|91"
NUMPAD_ORIG="$BASE/numpad-orig.xmodmap"

numpad_remapped() {  # 87 号键（小键盘 1）第 0 层是否为普通数字 1
  xmodmap -pke 2>/dev/null | grep -qE "^keycode +87 = 1( |$)"
}

apply_numpad() {
  numpad_remapped && return 0
  # 只在第一次备份原始键位：备份文件存在时说明已经是原始状态，
  # 若被重映射后覆盖备份，还原就会把重映射当成原状存下来。
  if [ ! -s "$NUMPAD_ORIG" ]; then
    xmodmap -pke 2>/dev/null | grep -E "^keycode +($NUMPAD_KEYS) " > "$NUMPAD_ORIG" 2>/dev/null
  fi
  local kv
  for kv in $NUMPAD_MAP; do
    xmodmap -e "keycode ${kv%%:*} = ${kv##*:}" 2>/dev/null
  done
  numpad_remapped
}

restore_numpad() {
  if [ -s "$NUMPAD_ORIG" ]; then
    xmodmap "$NUMPAD_ORIG" 2>/dev/null
  else
    # 备份丢了也能还原：evdev 标准小键盘键位
    xmodmap -e "keycode 79 = KP_Home KP_7 KP_Home KP_7" \
            -e "keycode 80 = KP_Up KP_8 KP_Up KP_8" \
            -e "keycode 81 = KP_Prior KP_9 KP_Prior KP_9" \
            -e "keycode 83 = KP_Left KP_4 KP_Left KP_4" \
            -e "keycode 84 = KP_Begin KP_5 KP_Begin KP_5" \
            -e "keycode 85 = KP_Right KP_6 KP_Right KP_6" \
            -e "keycode 87 = KP_End KP_1 KP_End KP_1" \
            -e "keycode 88 = KP_Down KP_2 KP_Down KP_2" \
            -e "keycode 89 = KP_Next KP_3 KP_Next KP_3" \
            -e "keycode 90 = KP_Insert KP_0 KP_Insert KP_0" \
            -e "keycode 91 = KP_Delete KP_Decimal KP_Delete KP_Decimal" 2>/dev/null
  fi
  return 0
}

# ---------- 停止 ----------
if [ "$CMD" = "stop" ]; then
  systemctl --user stop "$UNIT" 2>/dev/null
  systemctl --user stop "$UNIT-numpad" 2>/dev/null
  # 用字符类避免 pkill -f 匹配到调用者自身的命令行
  pgrep -f 'CloudClient[.]exe' | while read -r p; do kill "$p" 2>/dev/null; done
  pgrep -f '[w]ineserver' | while read -r p; do kill "$p" 2>/dev/null; done
  # 还原小键盘（在客户端退出后做，避免它又读到一半状态）
  XA="$(find_xauth)" && [ -n "${XA:-}" ] && DISPLAY="$DISPLAY_NUM" XAUTHORITY="$XA" restore_numpad
  echo "已停止"
  notify "已停止"
  exit 0
fi

# ---------- 重启（改了配置后用） ----------
if [ "$CMD" = "restart" ]; then
  "$SELF" stop
  sleep 3
  OPTS=(--width "$WIDTH" --height "$HEIGHT" --dpi "$DPI")
  [ "$QUIET" = 1 ] && OPTS+=(-q)
  exec "$SELF" "${OPTS[@]}"
fi

# ---------- 开关切换（桌面图标用：运行中→停止，否则→启动） ----------
if [ "$CMD" = "toggle" ]; then
  if pgrep -f 'CloudClient[.]exe' >/dev/null 2>&1; then
    exec "$SELF" stop
  else
    OPTS=(--width "$WIDTH" --height "$HEIGHT" --dpi "$DPI")
    [ "$QUIET" = 1 ] && OPTS+=(-q)
    exec "$SELF" "${OPTS[@]}"
  fi
fi

# ---------- 取消置顶（不想让它一直压在最前面时用） ----------
if [ "$CMD" = "untop" ]; then
  for c in "${XAUTHORITY:-}" /run/user/"$(id -u)"/.mutter-Xwaylandauth.* "$HOME"/.Xauthority; do
    [ -n "$c" ] && [ -f "$c" ] || continue
    if DISPLAY="$DISPLAY_NUM" XAUTHORITY="$c" xdpyinfo >/dev/null 2>&1; then
      XAUTH="$c"; break
    fi
  done
  [ -n "${XAUTH:-}" ] && export XAUTHORITY="$XAUTH"
  python3 - <<'PY'
from Xlib import X, display, protocol
d = display.Display()
root = d.screen().root
def walk(w, depth=0):
    out = []
    if depth > 6:
        return out
    try:
        n = w.get_wm_name()
        if n and "Wine Desktop" in str(n):
            out.append(w)
        for c in w.query_tree().children:
            out += walk(c, depth + 1)
    except Exception:
        pass
    return out
ws = walk(root)
if not ws:
    print("未找到 Wine Desktop 窗口，可能尚未启动")
else:
    w = max(ws, key=lambda x: x.get_geometry().width * x.get_geometry().height)
    ev = protocol.event.ClientMessage(
        window=w, client_type=d.intern_atom("_NET_WM_STATE"),
        data=(32, [0, d.intern_atom("_NET_WM_STATE_ABOVE"), 0, 1, 0]))
    root.send_event(ev, event_mask=X.SubstructureRedirectMask | X.SubstructureNotifyMask)
    d.flush()
    print("已取消置顶")
PY
  exit 0
fi

# ---------- 查看小键盘相关状态 ----------
# 客户端在会话建立时会执行：
#   HDPCore/InputPluginWindows: "Send client led flags: CapsLock[%d], Numlock[%d], ScrollLock[%d]"
# 实测 12 个会话恒为 Numlock[0]（含登录页小键盘能打数字的那些），
# 说明 Wine 这个位读不出来，所以小键盘改用键位映射方案，不再依赖它。
# 本命令用来确认「映射有没有生效」，Numlock 位只作参考。
if [ "$CMD" = "led" ]; then
  LOGDIR="$PREFIX/drive_c/HdpLog/clientlog"
  L="$(ls -t "$LOGDIR"/*.log 2>/dev/null | head -1)"
  if [ -z "${L:-}" ]; then
    echo "还没有会话日志：请先启动客户端并连接一次虚拟机。"
    exit 1
  fi
  echo "日志：$(basename "$L")"
  grep -a "Send client led flags" "$L" | tail -2
  grep -a "ClientLeds" "$L" | tail -2
  echo "--- 小键盘映射 ---"
  for c in "${XAUTHORITY:-}" /run/user/"$(id -u)"/.mutter-Xwaylandauth.* "$HOME"/.Xauthority; do
    [ -n "$c" ] && [ -f "$c" ] || continue
    DISPLAY="$DISPLAY_NUM" XAUTHORITY="$c" xdpyinfo >/dev/null 2>&1 || continue
    if DISPLAY="$DISPLAY_NUM" XAUTHORITY="$c" xmodmap -pke 2>/dev/null \
         | grep -qE "^keycode +87 = 1( |$)"; then
      echo "已生效：小键盘发送普通数字键（与 NumLock 无关）"
    else
      echo "未生效：小键盘仍是 KP_* 键位，执行 $PROG numpad 修复"
    fi
    echo "--- 当前 X 侧锁定键状态 ---"
    DISPLAY="$DISPLAY_NUM" XAUTHORITY="$c" xset q 2>/dev/null | grep -E "Num Lock"
    break
  done
  exit 0
fi

# ---------- 定位 X 会话 ----------
XAUTH="$(find_xauth)"
if [ -z "${XAUTH:-}" ]; then
  echo "错误：找不到可用的 X 授权文件，无法连接到图形界面（DISPLAY=$DISPLAY_NUM）。" >&2
  echo "      请在桌面会话里执行本脚本，或检查 \$XAUTHORITY。" >&2
  exit 1
fi
export XAUTHORITY="$XAUTH"

# ---------- NumLock 注入（历史方案，保留供排查，启动流程已不再使用） ----------
# 结论：对本客户端无效。客户端读锁定键状态的那条线程永远得到 0，
#       注入前后日志里的 ClientLeds / Numlock 值一模一样。
#       现在小键盘走键位映射（见脚本开头「小键盘」一节），不再依赖 NumLock。
# 以下函数保留，仅用于复现实验或排查别的客户端。
x_numlock() {  # $1: 1 开 / 0 关。只改 X 侧状态，不产生按键事件，所以不会驱动 Wine
  python3 - "$1" <<'PY' >/dev/null 2>&1
import ctypes, ctypes.util, sys
want = 1 if sys.argv[1] == "1" else 0
x11 = ctypes.CDLL(ctypes.util.find_library("X11") or "libX11.so.6")
x11.XOpenDisplay.restype = ctypes.c_void_p
d = x11.XOpenDisplay(None)
if not d:
    sys.exit(1)
dp = ctypes.c_void_p(d)
x11.XkbLockModifiers(dp, 0x0100, 0x10, 0x10 if want else 0)  # XkbUseCoreKbd / Mod2Mask
x11.XSync(dp, 0)
x11.XCloseDisplay(dp)
PY
}

numlock_is_on() {
  DISPLAY="$DISPLAY_NUM" XAUTHORITY="${XAUTH:-$XAUTHORITY}" xset q 2>/dev/null \
    | grep -q "01: Num Lock:    on"
}

# 注入一次真实 NumLock，并用 X 侧状态是否翻转来证明事件真的走通了链路
inject_numlock() {
  local before after
  # 注入前先抢焦点：uinput 按键只送到当前焦点窗口，
  # 焦点不在客户端时 X 会翻转但 Wine 收不到，等于白做。
  python3 "$BASE/focus_wine.py" >/dev/null 2>&1 || return 1
  sleep 0.3
  if numlock_is_on; then before=1; else before=0; fi
  python3 "$BASE/uinput_key.py" NUMLOCK >/dev/null 2>&1 || return 1
  sleep 1
  if numlock_is_on; then after=1; else after=0; fi
  [ "$before" != "$after" ]
}

# ---------- 手动注入一次 NumLock（历史方案，已证明无效，仅排错用） ----------
# 现在的小键盘修复是 `numpad`（键位映射）。这个子命令留着是为了复现实验：
# 注入确实能让 X 侧翻转，但客户端日志里的 Numlock 值不会变。
if [ "$CMD" = "numlock" ]; then
  echo "注入前 X 侧：$(DISPLAY="$DISPLAY_NUM" xset q 2>/dev/null | grep -o '01: Num Lock: *[a-z]*')"
  if inject_numlock; then
    echo "注入成功，X 侧现为：$(DISPLAY="$DISPLAY_NUM" xset q 2>/dev/null | grep -o '01: Num Lock: *[a-z]*')"
    echo "注意：实测客户端不会因此上报 Numlock[1]，小键盘请用 $PROG numpad。"
  else
    echo "注入失败：uinput 事件没到达 X（检查 /dev/uinput 权限与焦点窗口）。" >&2
    exit 1
  fi
  exit 0
fi

# ---------- 小键盘映射：手动补一次 / 还原 ----------
# 会话中发现小键盘不灵（通常是切换输入法后 mutter 重写了 XWayland 键位表，
# 把我们的映射冲掉了）时执行 `numpad` 补回来；`numpad off` 恢复原状。
if [ "$CMD" = "numpad" ]; then
  case "$SUB" in
    "") ;;
    off) restore_numpad
         echo "小键盘已还原为 KP_* 键位（数字键/方向键随 NumLock 切换）"
         exit 0 ;;
    *)   die "numpad 只接受 off 这一个参数，收到：$SUB" ;;
  esac
  if apply_numpad; then
    echo "小键盘已映射为普通数字键：现在按小键盘只会送出 0-9 与 .，不再受 NumLock 影响。"
    echo "还原：$PROG numpad off"
  else
    echo "映射失败：xmodmap 未能写入（检查 X 授权与 DISPLAY=$DISPLAY_NUM）。" >&2
    exit 1
  fi
  exit 0
fi


# ---------- 已在运行则直接切到前台，不重复启动 ----------
if pgrep -f 'CloudClient[.]exe' >/dev/null 2>&1; then
  # 顺手确保映射还在：切前台这个动作本来就是「我觉得它该有反应了」的时刻
  apply_numpad >/dev/null 2>&1
  python3 "$BASE/place_window.py" >/dev/null 2>&1
  echo "AccessClient 已在运行，已切换到前台（停止：$PROG stop）"
  notify "已在运行，已切换到前台"
  exit 0
fi

# ---------- 先让 wine 彻底退出，再改注册表 ----------
# wineserver 退出时会把内存中的注册表整份 dump 回 user.reg，
# 若它在我们写入之后才退出，刚写的配置会被旧值覆盖。
# 另外 DPI 与 UseXIM 都只在 wineserver 启动时读取一次，残留进程会让新值不生效。
if pgrep -f "[w]ineserver" >/dev/null 2>&1; then
  pgrep -f "[w]ineserver" | while read -r p; do kill "$p" 2>/dev/null; done
  for _ in $(seq 1 10); do
    pgrep -f "[w]ineserver" >/dev/null 2>&1 || break
    sleep 0.5
  done
  # 仍在则强杀，避免带着旧注册表把新配置冲掉
  if pgrep -f "[w]ineserver" >/dev/null 2>&1; then
    pgrep -f "[w]ineserver" | while read -r p; do kill -9 "$p" 2>/dev/null; done
    sleep 1
  fi
fi

# ---------- 设置虚拟桌面尺寸与 DPI（写注册表，幂等） ----------
# 字号大小由 DPI 决定，而不是窗口尺寸：
#   LogPixels=96  原始字号；144 = 1.5 倍；192 = 2 倍。
# Wine 有两处 LogPixels 都要写（Software\Wine\Fonts 与 Control Panel\Desktop），
# 只写一处时 Qt5 的字体度量仍按 96 计算，表现为「窗口变大了但字没变」。
# 画布尺寸需与 DPI 同比例放大，否则字号变大后布局空间不足、控件互相挤压。
python3 - "$PREFIX/user.reg" "${WIDTH}x${HEIGHT}" "$DPI" <<'PY'
import re, sys, time

path, size, dpi = sys.argv[1], sys.argv[2], int(sys.argv[3])
lp = "dword:%08x" % dpi
with open(path, "r", encoding="utf-8", errors="surrogateescape") as f:
    txt = f.read()
stamp = hex(int(time.time()) + 11644473600)[2:]

def upsert(txt, section, key, value):
    """在 [section] 段内写入或替换 key=value。

    按行解析而不是正则跨段匹配 —— 之前的实现用「段头 + 非中括号串」找段，
    目标段不存在时会把键粘到「上一个已有段」内部（曾把 UseXIM 写进
    Explorer\\Desktops 段，导致配置完全没生效且难以发现）。
    """
    hdr = "[" + section + "]"
    lines = txt.split("\n")
    start = None
    for i, ln in enumerate(lines):
        if ln.startswith(hdr):
            start = i
            break

    if start is None:  # 段不存在：文件末尾新建
        while lines and lines[-1].strip() == "":
            lines.pop()
        lines += ["", hdr + " " + stamp, '"' + key + '"=' + value, ""]
        return "\n".join(lines) + "\n"

    end = len(lines)  # 下一个段头即本段结束
    for j in range(start + 1, len(lines)):
        if lines[j].startswith("["):
            end = j
            break

    needle = '"' + key + '"='
    for j in range(start + 1, end):  # 段内已有则替换
        if lines[j].startswith(needle):
            lines[j] = needle + value
            return "\n".join(lines)

    ins = end  # 否则插到本段末尾（跳过尾部空行）
    while ins > start + 1 and lines[ins - 1].strip() == "":
        ins -= 1
    lines.insert(ins, needle + value)
    return "\n".join(lines)


# 1) 虚拟桌面：先删掉旧的父段与 Desktops 子段，避免残留错位键
txt = re.sub(r"\[Software\\\\Wine\\\\Explorer(\][^\[]*|\\\\Desktops\][^\[]*)", "", txt)
txt = re.sub(r"\n{3,}", "\n\n", txt).rstrip("\n") + "\n\n"
txt = upsert(txt, r"Software\\Wine\\Explorer", "Desktop", '"Default"')
txt = upsert(txt, r"Software\\Wine\\Explorer\\Desktops", "Default", '"' + size + '"')

# 2) DPI：两处 LogPixels 都要写（见上文说明）
txt = upsert(txt, r"Software\\Wine\\Fonts", "LogPixels", lp)
txt = upsert(txt, r"Control Panel\\Desktop", "LogPixels", lp)

# 3) 关闭 Wine 的 XIM：Wine 默认（UseXIM=Y）会连上宿主的 ibus XIM，
#    按键先被宿主输入法拦一道再转发远端，两边抢同一组组合键。
#    表现为「必须先把真机输入法切成英文，远端才收得到切换键」。
#    关掉后 Wine 不再介入，按键直通远端虚拟机，由远端自己的输入法处理。
txt = upsert(txt, r"Software\\Wine\\X11 Driver", "UseXIM", '"N"')

# 4) NumLock 初值设为开。客户端会把本机 LED 状态同步给远端
#    （HDPCore.dll: "Send client led flags: CapsLock[%d], Numlock[%d]..."），
#    若 Wine 报告 NumLock=off，远端就会关掉小键盘数字键，按下去只当方向键用。
txt = upsert(txt, r"Control Panel\\Keyboard", "InitialKeyboardIndicators", '"2"')

with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
    f.write(txt)
PY

# ---------- 启动 ----------
# 小键盘键位必须在 Wine 起来之前改好：Wine 初始化键盘时读一次 X 键位表，
# 之后再改虽然会收到 MappingNotify，但客户端早已缓存了自己的映射。
if apply_numpad; then
  echo "小键盘：已映射为普通数字键（0-9 / .），不再依赖 NumLock 状态"
else
  echo "警告：小键盘键位映射失败，进虚拟机后小键盘可能仍不可用。" >&2
  echo "      修复：$PROG numpad" >&2
fi

systemctl --user stop "$UNIT" 2>/dev/null
systemd-run --user --quiet --collect --unit="$UNIT" \
  --setenv=DISPLAY="$DISPLAY_NUM" \
  --setenv=XAUTHORITY="$XAUTH" \
  --setenv=WINEPREFIX="$PREFIX" \
  --setenv=WINEDEBUG=-all \
  --setenv=WINEDLLOVERRIDES="winedevice.exe=d,winedbg.exe=d" \
  --setenv=LIBGL_ALWAYS_SOFTWARE=1 \
  --working-directory="$CLIENT_DIR" \
  -- "$WINE" CloudClient.exe

# ---------- 确认真的起来了 ----------
ok=0
for i in $(seq 1 25); do
  sleep 1
  if ps -eo args --no-headers 2>/dev/null | grep -q "CloudClient\.exe"; then
    ok=1
  fi
  # 进程在且窗口已创建即认为成功
  if [ "$ok" = 1 ] && DISPLAY="$DISPLAY_NUM" XAUTHORITY="$XAUTH" \
       xwininfo -root -tree 2>/dev/null | grep -qi "FusionAccess"; then
    break
  fi
  # 进程已经死了就没必要再等
  if [ "$ok" = 1 ] && ! ps -eo args --no-headers 2>/dev/null | grep -q "CloudClient\.exe"; then
    ok=0; break
  fi
done

if [ "$ok" != 1 ]; then
  echo "启动失败：客户端进程已退出。最近的日志：" >&2
  journalctl --user -u "$UNIT" --no-pager -n 15 2>/dev/null | tail -10 >&2
  notify "启动失败，请检查 X 授权或查看 journalctl --user -u $UNIT"
  exit 1
fi

# ---------- 摆到主屏正中，并强制校正窗口尺寸 ----------
# 必须显式传尺寸：Wine 创建虚拟桌面时偶尔会按「当前显示器」而非注册表里的
# Desktops\Default 取尺寸，结果窗口变成副屏的 3840x2160 并落在副屏。
# 传尺寸后由 place_window 直接 configure 纠正，不再依赖 Wine 自己算对。
# 另外解释器要挑一个真能 import Xlib 的：/usr/bin/python3 与装了 python-xlib
# 的解释器未必是同一个版本，选错会静默失败（窗口就停在错误位置）。
PY=""
for c in "$(command -v python3)" /usr/bin/python3 /usr/bin/python3.14 /usr/bin/python3.13; do
  [ -n "$c" ] && [ -x "$c" ] || continue
  if "$c" -c "import Xlib" >/dev/null 2>&1; then PY="$c"; break; fi
done
if [ -z "$PY" ]; then
  echo "警告：找不到带 python-xlib 的解释器，窗口可能停在错误位置。" >&2
  echo "      修复：cp -r ~/.local/lib/python3.13/site-packages/Xlib* \\" >&2
  echo "            $(/usr/bin/python3 -c 'import site; print(site.USER_SITE)' 2>/dev/null)/" >&2
else
  for _ in $(seq 1 12); do
    if "$PY" "$BASE/place_window.py" "$WIDTH" "$HEIGHT" >/dev/null 2>&1; then break; fi
    sleep 1
  done
fi

# ---------- 守护小键盘映射 ----------
# mutter 在输入法/键盘布局变化时会重新下发 XWayland 的键位表，
# 把 xmodmap 的改动整份冲掉。这里起一个轻量守护进程每 5 秒核对一次，
# 被冲掉就补回来；客户端退出后它自己也退出。
systemctl --user stop "$UNIT-numpad" 2>/dev/null
if [ -x "$BASE/numpad_watch.sh" ]; then
  systemd-run --user --quiet --collect --unit="$UNIT-numpad" \
    --setenv=DISPLAY="$DISPLAY_NUM" \
    --setenv=XAUTHORITY="$XAUTH" \
    -- "$BASE/numpad_watch.sh"
fi

echo "AccessClient 已启动（画布 ${WIDTH}x${HEIGHT}，DPI ${DPI}，字号 $(awk "BEGIN{printf \"%.2g\", $DPI/96}") 倍）"
echo "停止命令：$PROG stop"
notify "已启动（${WIDTH}x${HEIGHT}，字号 $(awk "BEGIN{printf \"%.2g\", $DPI/96}") 倍）"
