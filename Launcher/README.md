# PureTune 单文件发布

在 Windows x64 安装 .NET 10 SDK、Python 3.10 或更高版本和 Zig 0.13。仓库根目录执行以下命令。

```powershell
python .\Launcher\publish.py --zig C:\tools\zig\zig.exe --output .\dist
```

可直接分发生成的 `dist\PureTune.exe`。开发时仍可直接编译和运行 WPF 项目。常规的 `dotnet publish` 只生成一种运行方式。

## 启动选择

社区反馈的特定故障发生在 [CoreCLR 初始化线程支持时](https://github.com/dotnet/runtime/blob/release/10.0/src/coreclr/vm/threads.cpp)，早于 WPF 入口。启动器先检查系统是否导出 `QueueUserAPC2`。缺少该接口时使用兼容构建。其余情况使用常规构建。如系统导出了该接口但支持不完整，也可以退出托盘中的程序后用 `PureTune.exe --compat` 单次指定兼容构建。兼容构建按 [微软的 CET 说明](https://learn.microsoft.com/en-us/dotnet/core/compatibility/interop/9.0/cet-support) 关闭该程序的 CET 兼容标记，不调整系统配置。启动器不捕获无关异常或循环重启。

发布脚本对相同源码执行两次独立的 SDK 单文件构建。构建结果需要长度一致且只有一个标记位不同。若 SDK 发生变化，先检查差异再发布。相同部分只存一份。启动时在主程序旁的 `Data\Runtime\Standard` 或 `Data\Runtime\Compatible` 校验并缓存所选播放器，随后启动器退出。日志、曲库、队列及设置仍在入口旁的 `Data` 里。需要可写目录和足够的磁盘空间，建议保留至少 250 MB。打开 `Data\logs\app.log` 可查看最近启动记录中的 `Host` 字段。

## 验证

1. 在空目录运行，检查窗口、日志中的 Host、播放器文件 SHA-256 与发布脚本输出。再次打开应恢复已有实例。
2. 退出后以 `--compat` 启动，检查设置、登录和队列路径。新建的兼容缓存应与发布脚本输出的兼容 SHA-256 一致。
3. 在缺少接口的系统上验证自动选择。开发时可在隔离构建中用不存在的导出名模拟缺失。模拟测试不能代替精简系统实测。
4. 在支持接口的系统上，退出后重新双击，应回到常规模式。测试 `--background` 时应进入托盘。开机启动和安装快捷方式应指向入口文件。
5. 在仓库根目录运行 `dotnet run --project tests/QueueChecks -c Release` 做两个音源的离线收藏和播放队列回归测试。
