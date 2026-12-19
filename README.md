# Juno StackOverflowGuard · 朱诺栈溢出恢复守护

Windows PowerShell 5.1 · .NET Framework 4.x · [MIT](LICENSE)

游戏退出后，守护脚本检查 Unity 崩溃日志。检测到栈溢出时，它先备份设计器当前载具，再用 Wasp 3.1 替换编辑器临时文件，让你能重新打开设计器。独立保存的载具文件保持原样。它不会调整游戏的栈大小。

After Juno exits, the guard checks Unity logs for a stack overflow. It backs up the editor craft and replaces the editor copy with Wasp 3.1 so the designer can reopen. It leaves named designs and stack settings alone.

[使用、恢复及卸载说明 / Operation, recovery and uninstall](dist/README.md) · [守护脚本 / Guard](dist/StackOverflowGuard.ps1) · [安装器源码 / Installer](installer/src/Setup.cs)

## 构建 / Build

在 Windows PowerShell 中，从仓库根目录运行以下命令。构建脚本会查找本机原版 Wasp 3.1，校验其 SHA-256，编译安装器并自检 8 个内嵌文件。构建过程不会安装守护程序。

Run from the repository root in Windows PowerShell. The build locates your local stock craft, verifies its hash against the [configuration](dist/StackOverflowGuard.config.json), compiles the installer and checks all eight embedded files. Building does not install the guard.

```powershell
.\Build.ps1
# Optional explicit path
.\Build.ps1 -Craft "D:\Juno\Wasp 3.1.xml"
```

输出文件为 `installer\dist\JunoStackOverflowGuard-Setup.exe`。双击后才会安装。安装前请阅读[操作说明](dist/README.md)，了解备份位置和自动启动设置。

Run the resulting installer to install. See the [guide](dist/README.md) for backup locations and startup settings. The MIT license covers the code and documentation here. The game's stock craft is supplied locally and is excluded from this repository.
