# Type To Remote

作者：GitHub [LouiShark](https://github.com/LouiShark)  
小红书：`Sassy_as_Tommo`

把 Windows 本机上的文本通过“键盘输入”的方式逐字符打进远程窗口。

它不是粘贴，也不是传文件，而是模拟真实按键。所以只要目标环境能接收键盘输入，就可以用在远程 Linux 服务器、虚拟机、堡垒机、远程桌面，或者其他操作系统窗口里。

服务器端不需要安装任何东西。

## V2 更新亮点

相比初版逐字符发键与固定倒计时，V2 在速度与易用性上做了重构：

- **更快的批量发送**：将输入循环迁入编译好的 C#，改用批量 `SendInput` 系统调用（按档位每批发送 4 / 16 / 64 个字符，大幅减少逐字符调用开销），首次运行后缓存编译模块到 `%LOCALAPPDATA%\TypeToRemote`，后续秒启。
- **一键启动 + 自动等焦点切换**：双击 `Type To Remote.bat` 后直接切到目标窗口即可（焦点离开原窗口并稳定约 0.4 秒后自动开始，不再死等固定倒计时），发送完自动关闭窗口；保留 `Type To Remote (menu).bat` 给手动选档使用。
- **更稳的兼容性与保护**：新增 `-Mode auto`（自动识别中日韩输入法切换 Unicode，避免乱码）、UTF-8 `-File` 读取、Esc 中断与切窗自动停止，以及供外部工具栏/热键调用的 `-NoWait` 与 `-FromWindow`。

## 怎么用

1. 在 Windows 本机 OCR 图片，或者准备一段文本。
2. 检查文本内容，把它复制到 Windows 剪贴板。
3. 双击 `Type To Remote.bat`。
4. 切到目标窗口，光标放在要输入的位置。脚本检测到你切过去并稳定约半秒后自动开始，不再有固定倒计时。
5. 等它打完即可。

输入过程中按 `Esc` 可以停止。如果输入中途前台窗口变了，脚本会立即停下，避免把内容打进错误的窗口。

## 入口

- `Type To Remote.bat`：一键，自动速度，成功后自动关闭窗口。
- `Type To Remote (menu).bat`：旧版菜单。
- `type-slow.bat`：慢速，远程卡顿或丢字符时用。
- `type-fast.bat`：快速，远端响应好时用。
- `type-from-file.bat`：从本地文本文件输入。

## 速度

按“每批字符数 / 批间停顿”发送，一批一次系统调用，换行会结束当前批：

| 档位 | 字符数 / 停顿 |
| --- | --- |
| slow | 4 / 60 ms |
| auto | 16 / 25 ms |
| fast | 64 / 40 ms |

这些数值是起点，没有在真实远程环境里标定（本机 12,083 字符样本在 `slow`/`auto`/`fast` 三档均逐字一致，实际远端吞吐取决于目标窗口响应）。丢字符就降一档，或用 `-Chunk`、`-ChunkDelayMs` 自己调。

## 输入模式

- `-Mode auto`（默认）：目标窗口用中日韩输入法时自动改用 Unicode，否则用扫描码。
- `-Mode scan`：按键盘布局发送扫描码，兼容大多数远程桌面和虚拟机控制台。扫描码会被本机输入法拦截成乱码，**用它时要把键盘切成纯英文（Win+Space 选 ENG）**。
- `-Mode unicode`：发送 Unicode 字符，不受本机输入法影响，能直接打中文，但部分 VNC、虚拟机控制台不接收这种输入。

## 常用建议

- 如果远程窗口丢字符，用慢速。
- 如果用 `vim`，先执行 `:set paste`，再按 `i` 进入插入模式。
- OCR 结果请先人工检查，工具不会自动修改中英文符号或代码内容。
- 目标窗口若以管理员身份运行，本脚本也要以管理员身份运行，否则系统会拦截输入（退出码 132）。
- 文本文件按 UTF-8 读取。

## 命令行

从剪贴板输入（等待你切换窗口）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\type-to-remote.ps1 -Clipboard -Speed auto
```

从文件输入：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\type-to-remote.ps1 -File C:\path\to\text.txt -Speed fast
```

不等待、对当前前台窗口立刻输入（供工具栏、热键等外部程序调用；调用方要保证焦点已在目标窗口）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\type-to-remote.ps1 -Clipboard -NoWait
```

`-FromWindow <句柄>`：等待切换时，以这个窗口为“出发点”，焦点离开它才算切换（工作台按钮用它避免把浏览器本身当目标）。`-NoWait` 路径会先等 Ctrl/Alt/Shift/Win 和字母键松开再开始，所以可以直接绑热键。

其他参数：`-StartDelaySec N` 改回固定倒计时，`-WaitTimeoutSec` 设置等待切换的上限，`-DryRun` 只检查不输入。

退出码：`0` 完成，`1` 无文本或等待超时，`130` 被 Esc 中断，`131` 焦点离开目标窗口，`132` 输入被系统拦截。

首次运行会把编译好的输入模块缓存到 `%LOCALAPPDATA%\TypeToRemote`，之后启动不再重新编译。

## English (V2)

Author: GitHub [LouiShark](https://github.com/LouiShark)  
Xiaohongshu: `Sassy_as_Tommo`

Send local Windows text into a remote window via simulated keyboard input — faster in V2 with compiled C# batch `SendInput` and automatic focus-switch detection.

This is not clipboard paste or file transfer. It simulates real keystrokes, so it works with remote Linux servers, virtual machines, bastion hosts, remote desktops, or other OS windows as long as the target accepts keyboard input. No server-side installation is required.

### What's New in V2

- **Faster batch typing**: Moves the typing loop into compiled C# using batched `SendInput` calls (4 / 16 / 64 characters per batch depending on speed preset) and caches the compiled assembly in `%LOCALAPPDATA%\TypeToRemote` after the first run.
- **One-click + auto focus detection**: Double-click `Type To Remote.bat` and switch to your target window — typing starts automatically once focus settles for ~400 ms (no fixed countdown wait) and closes on completion. `Type To Remote (menu).bat` remains available for interactive preset selection.
- **Better IME & safety handling**: `-Mode auto` switches between scan codes and Unicode when a CJK IME is active, `-File` reads UTF-8 cleanly, and typing stops on `Esc` or focus loss. Added `-NoWait` and `-FromWindow` for external toolbars/hotkeys.

### Quick Use

1. OCR an image or prepare text on Windows, then copy it to the Windows clipboard.
2. Double-click `Type To Remote.bat`.
3. Switch to the target window and place the cursor at the input position — typing begins automatically after focus stabilizes (~0.4 s).
4. Wait for completion. Press `Esc` anytime to abort; switching focus away from the target window also stops typing immediately.

### Speed Presets

| Preset | Batch size / pause |
| --- | --- |
| `slow` | 4 chars / 60 ms |
| `auto` | 16 chars / 25 ms |
| `fast` | 64 chars / 40 ms |

*(Starting defaults, not yet calibrated on live remote targets; 12,083-char local consistency verified across all three presets. Override with `-Chunk` and `-ChunkDelayMs`.)*

### Tips & CLI

- **Input modes (`-Mode auto|scan|unicode`)**: `auto` is default; if forcing `scan`, switch Windows keyboard to English (`ENG`) first. `unicode` handles non-ASCII text directly but some VNC/VM consoles ignore Unicode key events.
- For `vim`, run `:set paste`, then press `i`.
- If the target window runs as Administrator, run the script as Administrator too (otherwise OS blocks input with exit code `132`).
- CLI examples:
  - Clipboard (wait for window switch): `powershell -NoProfile -ExecutionPolicy Bypass -File .\type-to-remote.ps1 -Clipboard -Speed auto`
  - From UTF-8 file: `powershell -NoProfile -ExecutionPolicy Bypass -File .\type-to-remote.ps1 -File C:\path\to\text.txt -Speed fast`
  - Immediate (`-NoWait` / `-FromWindow <hwnd>`): `powershell -NoProfile -ExecutionPolicy Bypass -File .\type-to-remote.ps1 -Clipboard -NoWait`
- Exit codes: `0` done, `1` no text or wait timeout, `130` aborted via `Esc`, `131` target focus lost, `132` input blocked.
