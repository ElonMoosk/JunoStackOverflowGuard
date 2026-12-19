# Juno StackOverflowGuard · 设计器崩溃恢复

**当 Juno 每次打开设计器都因栈溢出而闪退时，让你能再次进入设计器。**

守护程序在后台检查崩溃日志。确认游戏已经退出后，它先备份当前编辑器里的载具，再换入游戏自带的 Wasp 3.1。下次打开设计器时，你可以从载具库重新选择设计，或从备份中找回未保存的编辑内容。

**[直接下载 Windows 安装包](https://github.com/ElonMoosk/JunoStackOverflowGuard/releases/latest/download/JunoStackOverflowGuard-Setup.exe)** · [发布记录与校验值](https://github.com/ElonMoosk/JunoStackOverflowGuard/releases/latest)

关闭游戏后双击安装包。安装完成后守护程序会在后台运行，并在登录时自动启动。原版安装包内附旧文档，恢复时请按下方指南确认自己的存档路径。

[安装与恢复指南](dist/README.md) · [守护脚本](dist/StackOverflowGuard.ps1) · [安装器源码](installer/src/Setup.cs) · [MIT](LICENSE)

### 适合哪些情况

- 设计器自动载入上一次的载具，反复崩溃，来不及切换设计。
- 日志中有 `StackOverflowException` 或 Unity 报告的栈溢出。
- 你希望崩溃后能保留一份编辑器文件，再从较轻的载具开始。

**启用前请注意**，其他场景或模组引发的栈溢出也可能触发替换。守护程序默认保留 10 份编辑器备份，单独保存的载具不受影响。若你需要保护整个存档，可使用 [Juno Save Auto Backup](https://github.com/ElonMoosk/JunoBackupSetup)。若要调整游戏的栈预留，请查看 [Stack Expansion](https://github.com/ElonMoosk/Juno-Stack-Expansion)。

### 从源码安装

1. 在 Windows 上运行过一次游戏，确认本机有未修改的原版 `Wasp 3.1.xml`。
2. 下载并解压源码，在项目根目录打开 Windows PowerShell 5.1，运行下方命令。脚本会查找本机载具并核对文件。找不到时，可用第二条命令指定实际路径。
3. 双击输出的 `installer\dist\JunoStackOverflowGuard-Setup.exe`。安装后会在后台运行，并在当前用户登录时自动启动。要停止守护并取消自启动，运行安装目录中的 `uninstall.cmd`。

```powershell
.\Build.ps1
# Optional explicit path
.\Build.ps1 -Craft "D:\Juno\Wasp 3.1.xml"
```

## English

**Get back into the designer when reopening your last craft repeatedly causes a stack overflow.**

After Juno exits, the guard checks the crash logs, saves a copy of the current editor craft and substitutes the stock Wasp 3.1. You can then reopen the designer, choose a saved design or recover edits from a backup. The default limit is ten editor backups. A stack overflow in another scene or a mod may also trigger recovery.

**[Download the Windows installer](https://github.com/ElonMoosk/JunoStackOverflowGuard/releases/latest/download/JunoStackOverflowGuard-Setup.exe)**

Close the game and run the installer. The guard starts in the background and runs at sign-in. The original installer includes older documentation. Use the [current recovery guide](dist/README.md) to locate your own save.

### Build from source

Download and extract the source. Run the first command above from the repository root in Windows PowerShell 5.1. The build uses .NET Framework 4.x and an unmodified local copy of Wasp 3.1. Use the second command with your own path if auto-detection fails. Run the resulting installer to start the guard and enable startup at sign-in. Run `uninstall.cmd` in the installation folder to stop it and remove the startup entry.

[Setup and recovery](dist/README.md) · [Guard script](dist/StackOverflowGuard.ps1) · [Installer source](installer/src/Setup.cs)

The MIT license covers this code and documentation. Source builds require a local copy of the stock recovery craft. The prebuilt installer includes it. This is an independent community project.
