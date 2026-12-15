# Codex Doctor Windows

[English](README.md) · 简体中文

在 Windows 上检查 Codex 运行环境，对比两次诊断结果，生成可用于 GitHub Issue 的 Markdown 草稿。这是一个独立的社区工具，在本地运行，与 OpenAI 无隶属关系。

## 快速开始

需要 Windows PowerShell 5.1 或 Windows 版 PowerShell 7。下载并完整解压[项目](https://github.com/shuaibizihua/Codex-Doctor-Windows)，保留原有目录结构，无需另装模块。

1. 双击 **Demo.cmd** 对比两份模拟报告。演示模式会跳过本机环境和 MCP 检查。
2. 双击 **Start.cmd** 检查本机 Windows 环境。
3. 在 HTML 报告中切换中英文、筛选检查项，或复制 Markdown 草稿。分享前请先检查内容。

两个启动器都会把 HTML 和 Markdown 保存到 `%TEMP%\CodexDoctorWindows`，然后打开 HTML 文件。如果系统阻止脚本运行，请遵循所在组织的 PowerShell 策略，使用获准的安装方式。

### 怎样看演示结果

| 检查项 | 之前 | 之后 | 如何理解 |
| --- | --- | --- | --- |
| 服务端 HTTP 连接 | ok | ok | HTTP 连接仍然正常 |
| WebSocket 连接 | ok | fail | 可优先排查 WebSocket 连接 |
| MCP 配置 | warning | ok | 原有警告已消失 |
| 运行时查找 | ok | missing | 后一份报告缺少该项结果 |

这组结果可以帮助缩小排查范围。仅凭两次报告的差异，仍无法确定故障原因。

## 更新后 Codex 或 MCP 无法启动

更新后，如果 `node_repl` 报 `os error 3`，可能是配置仍指向已经移除的目录，见 [openai/codex#26011](https://github.com/openai/codex/issues/26011)。用户环境中保存的 CLI 路径也可能影响桌面端启动，见 [#59179](https://github.com/openai/codex/issues/59179)。双击 **Start.cmd**，查看 v0.2.0 新增的本机检查结果。

| 报告中的检查项 | 在本机核对的位置 |
| --- | --- |
| `windows.cli_override.process` | 运行检查的 PowerShell 进程中可见的 `CODEX_CLI_PATH` |
| `windows.cli_override.user` | Windows 当前用户环境变量中保存的 `CODEX_CLI_PATH` |
| `mcp.server.N.cli_path` | 显式配置段 `[mcp_servers.<name>.env]` 中的 `CODEX_CLI_PATH` |
| `mcp.server.N.node_path` | 同一配置段中的 `NODE_REPL_NODE_PATH` |

`N` 按文件中显式服务配置段的顺序从 1 开始编号。例如，`mcp.server.1` 通过，但 `mcp.server.1.cli_path` 失败，说明服务的启动命令文件存在，配置指定的 CLI 可执行文件却找不到了。请对照本机当前安装位置核对该项，修改前先备份配置。避免直接照抄别人电脑上带版本号的路径。

- `fail` 表示本地文件或上级目录缺失。`unknown` 表示路径无法核实。工具不展开变量，跳过网络路径和重解析点。
- `ok` 仅表示文件存在。旧版 CLI 即使仍在，也可能引发初始化错误，见 [#54635](https://github.com/openai/codex/issues/54635)。工具不启动程序、不检查插件缓存，也不凭目录名判断版本是否过期。
- 只有识别到对应设置才会出现检查项。权限受限的终端可能读不到用户级变量。进程和用户环境分别显示，已禁用的服务和 URL 服务跳过运行时路径检查。

要用模拟数据复现文件缺失的情况，可在项目根目录运行 [`.\tests\Repro.Tests.ps1`](tests/Repro.Tests.ps1)。

## PowerShell 用法

在项目根目录运行以下命令。脚本默认仅在控制台显示结果，不写入报告文件。

```powershell
# 检查本机，或指定一份 MCP 配置
.\CodexDoctor.ps1
.\CodexDoctor.ps1 -ConfigPath .\config.toml

# 查看单份报告，或对比两份报告
.\CodexDoctor.ps1 -After .\samples\after.json
.\CodexDoctor.ps1 -Before .\samples\before.json -After .\samples\after.json -OpenReport

# 保存两种格式的报告，不打开浏览器
.\CodexDoctor.ps1 -OutputDirectory .\reports

# 取出状态变差的检查项
$result = .\CodexDoctor.ps1 -Before .\samples\before.json -After .\samples\after.json -PassThru
$result.rows | Where-Object { $_.change -eq 'regressed' }
```

单独使用 `-OpenReport` 会保存到临时目录。也可以配合 `-OutputDirectory` 指定本机固定磁盘上的可写文件夹，路径中不能有目录联接或符号链接。每次保存都会产生一对新文件。保存时搭配 `-PassThru`，可从 `$result.files.html` 和 `$result.files.markdown` 取得文件路径。

### 导入自己的 JSON

如果已安装的 Codex CLI 支持 `codex doctor --json`，可另行运行 `codex doctor --json > before.json`，更新后换个文件名再次采集。CLI 可能执行联网检查。本工具导入时只读取所选文件。

支持最大 8 MiB 的本地 JSON 文件。`checks` 可以是[数组](samples/before.json)，也可以是[以检查项 ID 为键的对象](samples/after.json)。下面是一份最小示例。

```json
{
  "schemaVersion": 1,
  "codexVersion": "0.167.0",
  "checks": [
    { "id": "network.websocket_reachability", "status": "fail" }
  ]
}
```

文件须包含至少一个[支持的检查项](src/DoctorJson.ps1)。无法识别的 ID 只统计数量，不写入报告。状态从轻到重依次为 `ok`、`warning`、`fail`。仅出现在一份文件中的项目会标为 `added` 或 `removed`。遇到未知状态时，工具不会判断好坏变化。

## 检查范围与隐私

- **Windows**。检查系统和 PowerShell 版本、当前 PATH 下的本地 CLI 启动文件、商店应用注册信息、桌面入口和应用别名文件。读取应用包受限时可能显示 `unknown`。没有独立安装 CLI 也可能正常使用桌面应用。
- **代理**。比较当前进程是否设置代理环境变量，以及 WinINET 手动代理开关是否启用。两者不同可能是预期配置。工具不会比较代理地址、执行 PAC 脚本或测试网络连通性。
- **MCP**。默认读取 `CODEX_HOME` 或 `$HOME\.codex` 下的 `config.toml`。按文件顺序为显式的 `[mcp_servers.name]` 配置段编号，检查本地命令位置。仅支持部分 TOML 写法，配置文件须为本机固定磁盘上的普通文件，最大 1 MiB。已禁用的服务和 URL 服务会跳过。桌面应用的 PATH 可能与当前终端不同。
- **分享**。检查期间不改设置、不执行发现的命令、不上传报告。生成的报告会排除导入文件中的自由文本、原始日志、网址和路径。版本、检查状态和服务数量仍可能透露环境信息。请妥善保管原始 JSON 和配置，发布前检查 Markdown 内容、补充复现步骤并删除敏感信息。

## 开发与反馈

在项目根目录执行 `.\tests\Run.ps1`，测试仅依赖 PowerShell。提交 [Issue](https://github.com/shuaibizihua/Codex-Doctor-Windows/issues) 时，请写明相关检查结果以及预期行为。

[MIT 许可证](LICENSE)
