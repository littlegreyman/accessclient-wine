# accessclient-wine

在 Linux（Wine）上运行**华为 FusionAccess HDP 客户端**（`AccessClient`）的一键启动器与调优脚本。

`accessclient.sh` 把这套「能跑起来」的零散经验固化成一条命令：固定虚拟桌面尺寸与字号、修鼠标错位、修小键盘、开机即用、桌面图标一点就走。

> **非官方项目**：与华为技术有限公司无任何关联，未获其授权或背书。
> 仓库不含华为的任何安装包、二进制或图标资源，你需要自备合法的 `AccessClient_Win.msi`。
> 客户端本身是专有软件，请遵守你所在组织的授权协议。

## 它解决什么问题

HDP 客户端只有 Windows 版。用 Wine 直接跑能启动，但有四个必踩的坑：

| 坑 | 表现 | 本项目的处理 |
|---|---|---|
| 按主屏物理像素铺窗口 | 字小到看不清；客户区与窗口框架坐标错位，鼠标点不准 | 用 Wine 虚拟桌面锁定画布尺寸，再用 `_NET_WM_STATE_ABOVE` + `_NET_ACTIVE_WINDOW` 摆到主屏正中并置顶 |
| 新窗口被铺满屏的应用压住 | 「显示已启动，但什么都看不到」 | 同上，启动后主动请求激活 |
| 小键盘在虚拟机里失灵 | 登录页能打数字，连上远端后数字键只当方向键 | 把 X 侧小键盘键位映射成普通数字键，绕开 NumLock |
| 中文字号偏小 | 2K 画布下正文只有 10px 左右 | 写两处 `LogPixels` 提 DPI，字号与画布同比放大 |

另外内置了 `stop` / `restart` / `toggle`（给桌面图标用）等子命令，以及一个只读的 `led` 自检。

## 环境要求

| 项 | 要求 |
|---|---|
| 系统 | Ubuntu 22.04+ / GNOME（X11 或 Wayland 均可，Wayland 下走 XWayland） |
| 会话 | 需要可用的 `systemd --user`（启动靠它拉起独立单元，见下） |
| Wine | 便携版 [Kron4ek][kron4ek] **11.23 x86（纯 32 位）**，解压到 `.wine-portable/wine-11.23-x86/` |
| Python | 3.9+，且装了 `python-xlib`（摆位脚本用） |
| 命令行工具 | `x11-utils`（`xdpyinfo`/`xwininfo`）、`x11-xserver-utils`（`xset`/`xmodmap`）、`xrandr` |
| 可选 | `libnotify-bin`（`notify-send`，无终端启动时弹提示） |

为什么必须是纯 32 位构建：华为客户端只提供 32 位二进制，而 WoW64 构建在本场景下会撞上 4 GB 虚拟内存上限并崩溃；纯 32 位构建反而稳定。

## 安装

```bash
git clone https://github.com/littlegreyman/accessclient-wine.git
cd accessclient-wine

# 1) 放好便携版 Wine（以 Kron4ek wine-11.23-x86 为例）
mkdir -p .wine-portable
tar -xJf wine-11.23-x86.tar.xz -C .wine-portable     # 解出 .wine-portable/wine-11.23-x86/

# 2) 建 32 位前缀并安装客户端（WINEARCH 只在建前缀这一次用）
export WINEPREFIX="$PWD/.wine-accessclient"
WINEARCH=win32 .wine-portable/wine-11.23-x86/bin/wineboot -u
.wine-portable/wine-11.23-x86/bin/wine msiexec /i AccessClient_Win.msi

# 3) 装完务必清掉它 —— 运行时带 WINEARCH=win32 会让 Wine 在 user32 初始化时崩溃
unset WINEARCH

chmod +x accessclient.sh
```

装好后客户端位于前缀内 `drive_c/Program Files/Huawei/HDPClient/`。

## 用法

```bash
./accessclient.sh            # 启动并置顶（默认 5120x2880 画布、2 倍字号）
./accessclient.sh --help     # 全部命令与选项
```

```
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

选项:
  -h, --help            显示本帮助并退出
  -V, --version         显示版本并退出
  -w, --width <像素>    虚拟桌面宽度，默认 5120
      --height <像素>   虚拟桌面高度，默认 2880
  -d, --dpi <数值>      字号 DPI：96 原始 / 144 1.5 倍 / 192 2 倍（默认）
  -q, --quiet           不弹桌面通知
```

旧写法 `./accessclient.sh 3840 2160 144`（宽度 高度 DPI）仍然支持。

## 桌面图标（可选）

新建 `~/.local/share/applications/accessclient.desktop`，把路径换成你的克隆位置：

```ini
[Desktop Entry]
Type=Application
Name=AccessClient
Comment=Huawei FusionAccess HDP client (Wine)
Exec=/绝对路径/accessclient-wine/accessclient.sh toggle
Icon=/绝对路径/accessclient-wine/icons/accessclient.png
Terminal=false
Categories=Network;RemoteAccess;
Actions=Stop;Restart;

[Desktop Action Stop]
Name=Stop
Exec=/绝对路径/accessclient-wine/accessclient.sh stop

[Desktop Action Restart]
Name=Restart
Exec=/绝对路径/accessclient-wine/accessclient.sh restart
```

`toggle` 让图标点一下就能开关，右键菜单里是停止/重启。图标资源默认不入库（取自客户端安装包，属华为资产），可自行从 MSI 里取或用任意图标代替。

## 配置项

全部写在 `WINEPREFIX/user.reg`，由 `accessclient.sh` 在每次启动时幂等写入：

| 注册表键 | 值 | 作用 |
|---|---|---|
| `Software\Wine\Explorer` → `Desktop` | `"Default"` | 启用虚拟桌面（否则 Win32 窗口按物理像素铺满） |
| `Software\Wine\Explorer\Desktops` → `Default` | `"5120x2880"` | 画布尺寸，随 `--width/--height` 变化 |
| `Software\Wine\Fonts` → `LogPixels` | `dword:000000c0` | 字号 DPI。**两处都要写** |
| `Control Panel\Desktop` → `LogPixels` | `dword:000000c0` | 同上，只写一处时 Qt 仍按 96 算，表现为「窗口大了字没大」 |
| `Software\Wine\X11 Driver` → `UseXIM` | `"N"` | 不让 Wine 接管宿主 ibus XIM，否则输入法互相抢组合键 |

## 排错

| 现象 | 原因 | 处理 |
|---|---|---|
| 启动命令返回成功，但看不到窗口 | 窗口被别的窗口压住，或 X 授权文件失效 | 先 `./accessclient.sh`（已在运行会自动切前台）；看 `journalctl --user -u ac-client` |
| `Authorization required, but no authorization protocol specified` | XWayland 的授权文件名每次登录都变，写死路径必失效 | 脚本已自动探测；仍失败则确认在图形会话内执行，且 `DISPLAY` 正确 |
| 客户端进程秒退 | 带了 `WINEARCH=win32`，或 `winedevice.exe` 崩溃 | 清掉 `WINEARCH`；脚本已用 `WINEDLLOVERRIDES` 屏蔽 `winedevice.exe` / `winedbg.exe` |
| 字太小 / 字变大但控件挤在一起 | DPI 与画布尺寸没同步改 | 两者按比例一起调：`96→2560x1440`、`144→3840x2160`、`192→5120x2880` |
| 小键盘只当方向键 | 远端 NumLock 状态被客户端上报为关闭 | 执行 `./accessclient.sh numpad`；切过输入法后失灵也用它 |
| 需要把小键盘还原成方向键 | 重映射是全局的，客户端运行期间一直生效 | `./accessclient.sh numpad off` |

## 已知限制

- **USB 重定向、智能卡等内核级驱动不可用**：客户端自带的这类驱动会让 `winedevice.exe` 稳定崩溃，脚本把它屏蔽了。
- **小键盘不能再当方向键用**：这是重映射的代价，`numpad off` 可还原。
- **视频播放、摄像头、双向音频**：未验证，取决于 Wine 的解码与设备支持。
- 仅在 Ubuntu + GNOME（Wayland 会话，XWayland）下、客户端 `1.8.10002.0` + Wine `11.23 x86` 实测通过；其他发行版/版本可能还要额外调。

## 项目结构

```
accessclient.sh              # 唯一入口：CLI、注册表、启动、摆位、小键盘
.wine-portable/
├── env.sh                   # Wine 运行环境变量（供 source）
├── run-cloudclient.sh       # 前台直启，调试用
├── place_window.py          # 取主屏几何、摆位、置顶
├── focus_wine.py            # 注入按键前抢焦点
├── uinput_key.py            # 经 /dev/uinput 注入真实按键（仅 numlock 子命令用）
├── numpad_watch.sh          # 小键盘映射守护：被输入法切换冲掉后自动补回
└── test_numpad_keysym.py    # 自检：验证小键盘键位映射是否生效
```

`.wine-accessclient/`（Wine 前缀）、`.wine-portable/wine-*/`（Wine 本体）、`*.msi`、`icons/` 均已 `.gitignore`，不入库。

## 卸载

```bash
./accessclient.sh stop          # 停进程并还原小键盘键位
rm -rf .wine-accessclient .wine-portable
rm -f ~/.local/share/applications/accessclient.desktop
```

## 许可

代码以 [MIT](LICENSE) 许可发布。
Wine 遵循 LGPL，华为 FusionAccess 客户端为其权利人所有，均不在此许可范围内。

[kron4ek]: https://github.com/Kron4ek/Wine-Builds
