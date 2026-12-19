# 设计器崩溃恢复指南 · Designer recovery guide

## 中文

如果游戏每次打开设计器都会重新载入上一次的载具，并在载入期间因栈溢出退出，StackOverflowGuard 可以帮你重新进入设计器。它会在游戏退出后备份当前编辑器文件，再将编辑器里的载具换成原版 Wasp 3.1。你之后仍可从载具库打开单独保存的设计。

**启用前请了解**，游戏日志只能说明出现过栈溢出，无法确定原因。即使问题来自模组或其他场景，符合条件的日志也可能触发恢复。脚本不修复载具、不修改游戏程序，也不扩大栈空间。若你只想定期备份整个存档目录，请使用存档备份工具。

### 安装与检查

1. 在 Windows 上至少运行一次游戏，让游戏创建用户数据目录。关闭游戏。
2. [下载 Windows 安装包](https://github.com/ElonMoosk/JunoStackOverflowGuard/releases/latest/download/JunoStackOverflowGuard-Setup.exe)，双击 `JunoStackOverflowGuard-Setup.exe`。安装器默认启用当前用户登录时自启动，并启动后台守护。
3. 默认安装目录为 `%USERPROFILE%\AppData\LocalLow\Jundroo\SimpleRockets 2\StackOverflowGuard`。在该目录打开 Windows PowerShell 5.1，运行下方的状态查询命令。运行记录保存在 `guard.log`。

```powershell
powershell.exe -NoProfile -File .\StackOverflowGuard.ps1 -Status
```

### 恢复之前的编辑内容

1. 退出游戏，双击安装目录的 `uninstall.cmd`。它会停止守护并移除自启动，保留备份和程序文件。
2. 打开 `backups`，按时间选择一份 `editor-crashed-*.xml`。查看同名 JSON 的 `originalPath`，确认它属于需要恢复的存档。切换存档或迁移电脑后，路径可能改变。
3. 另存当前编辑器文件，然后复制备份 XML 到已确认的原位置，使用原文件名。保留备份目录中的副本。
4. 重新打开设计器。若同一载具再次引发崩溃，请换用更早的备份，或先处理载具与模组的兼容问题。需要重新启用守护时，再运行安装器。

### 工作条件与配置

- 守护读取 `Player.log` 和 `Player-prev.log`，匹配行首的 `StackOverflowException:` 或 Unity 的 `The requested operation caused a stack overflow`。普通退出或其他类型的崩溃通常不会触发。
- 它通过 `Settings.xml` 和活动存档定位编辑器文件。已处理的记录会去重。日志明确指向其他存档、游戏仍在运行或校验失败时，不会直接覆盖文件。
- 替换前会校验现有文件的备份及恢复载具。编辑器文件原本不存在时可以直接创建，此时没有旧文件可备份。内容已与恢复载具相同时跳过替换。
- `StackOverflowGuard.config.json` 默认每 2 秒检查一次，保留最近 10 份恢复备份。想长期保留某一版本，请将它复制到其他目录。
- 升级时重新运行安装器即可。要彻底移除，请先运行 `uninstall.cmd`，将需要的备份移出，再删除安装目录。

## English

When the designer keeps reopening a craft that triggers a stack overflow, the guard can help you get back in. Once the game has exited, it backs up the editor copy and substitutes the stock Wasp 3.1. Separately saved designs remain available in the craft library.

**Before enabling it**, remember that a crash log does not identify the cause. A matching stack overflow in a mod or another scene can also trigger recovery. The guard neither repairs a design nor changes the game executable. Use a separate backup utility for full saves.

### Install and check

1. Launch Juno on Windows at least once to create its data folder, then exit.
2. [Download the Windows installer](https://github.com/ElonMoosk/JunoStackOverflowGuard/releases/latest/download/JunoStackOverflowGuard-Setup.exe). Run `JunoStackOverflowGuard-Setup.exe`. By default it starts the guard and enables automatic startup at sign-in for the current user.
3. Open Windows PowerShell 5.1 in `%USERPROFILE%\AppData\LocalLow\Jundroo\SimpleRockets 2\StackOverflowGuard` and run the status command shown above. Check `guard.log` for previous actions.

### Recover your edits

1. Exit the game and run `uninstall.cmd` in the installation folder. This stops the guard and disables startup while retaining files and backups.
2. Pick an `editor-crashed-*.xml` file in `backups` by date. Check `originalPath` in the matching JSON file. Verify the destination belongs to the correct save, especially after moving to another computer.
3. Save a separate copy of the current editor file. Copy the backup to the verified location using the original filename. Keep the backup intact.
4. Reopen the designer. If the crash returns, try an earlier copy or resolve any issue with the design or mods first. Rerun the installer to re-enable the guard.

### Detection and retention

The guard checks the two Unity logs for the stack overflow messages listed above. It resolves the editor file using the active save, skips previously handled crashes and checks that the game has exited. It verifies the backup and recovery craft before replacement. A missing editor file can be created without a backup. A matching recovery craft is left unchanged.

The default configuration in `StackOverflowGuard.config.json` polls every two seconds and retains ten backups. Copy important versions elsewhere. Rerun the installer to update. For complete removal, run `uninstall.cmd`, move any backups you want to keep and remove the installation folder.

## 安装参数 / Installer options

| Flag | 效果 / Effect |
| --- | --- |
| `--self-check` | 仅校验安装包 / Verify embedded files without installing |
| `--user-data=<path>` | 指定游戏数据根目录 / Use a custom game data root |
| `--install-dir=<path>` | 指定守护安装位置 / Override the guard folder |
| `--no-autostart` | 跳过创建登录启动项 / Skip adding a startup entry |
| `--no-start` | 跳过启动和停止进程 / Leave running processes alone |
| `--silent` | 静默安装 / Suppress dialogs |
| `--help` | 查看全部选项 / Show all options |

