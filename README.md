# Codex Doctor Windows

English · [简体中文](README.zh-CN.md)

Check a Windows setup, compare two Codex diagnostic snapshots, and prepare a Markdown bug report. This independent community tool runs locally and has no affiliation with OpenAI.

## Try it

Use Windows PowerShell 5.1 or PowerShell 7 on Windows. Download and extract the [project](https://github.com/shuaibizihua/Codex-Doctor-Windows), keeping the folders together. No additional modules are required.

1. Double-click **Demo.cmd** to compare two synthetic reports. This mode skips the local system and MCP checks.
2. Double-click **Start.cmd** to inspect your own Windows setup.
3. In the HTML report, switch between English and Chinese, filter the checks, or copy the Markdown draft. Review the draft before sharing.

Both launchers save HTML and Markdown to `%TEMP%\CodexDoctorWindows` and open the HTML file. If scripts are blocked, follow your organization's PowerShell policy and use an approved installation method.

### What changed in the demo?

| Check | Before | After | Interpretation |
| --- | --- | --- | --- |
| Provider HTTP | ok | ok | HTTP still works |
| WebSocket | ok | fail | Investigate the WebSocket connection |
| MCP configuration | warning | ok | The previous warning cleared |
| Runtime lookup | ok | missing | No result in the later snapshot |

The WebSocket result gives you a place to start. A change alone cannot establish its cause.

## After an update, Codex or MCP fails to start

If `node_repl` reports `os error 3` after an update, a configured path may still point to a removed folder, as reported in [openai/codex#26011](https://github.com/openai/codex/issues/26011). A saved CLI override can also affect desktop startup ([#59179](https://github.com/openai/codex/issues/59179)). Run **Start.cmd** for the local checks added in v0.2.0.

| Report row | What to check locally |
| --- | --- |
| `windows.cli_override.process` | `CODEX_CLI_PATH` visible to the PowerShell process running this check |
| `windows.cli_override.user` | `CODEX_CLI_PATH` saved in the current user's Windows environment |
| `mcp.server.N.cli_path` | `CODEX_CLI_PATH` in the explicit `[mcp_servers.<name>.env]` table |
| `mcp.server.N.node_path` | `NODE_REPL_NODE_PATH` in the same table |

`N` counts explicit server tables in file order, starting at 1. For example, if `mcp.server.1` passes but `mcp.server.1.cli_path` fails, the command file exists but the configured CLI executable is missing. Compare that setting with the current installation and back up the configuration before editing. Avoid copying a versioned path from someone else's machine.

- `fail` means the local file or a parent directory is missing. `unknown` means the path could not be verified. The checks skip variable expansion, network paths and reparse points.
- `ok` only confirms file presence. An older CLI can still exist and cause setup errors ([#54635](https://github.com/openai/codex/issues/54635)). The tool does not test launches, inspect plugin caches or infer age from a folder name.
- A row appears only for a detected setting. A restricted shell may hide the saved user value. The two Windows scopes are independent. Disabled and URL-based servers have no runtime path checks.

To reproduce the missing-file case with synthetic inputs, run [`.\tests\Repro.Tests.ps1`](tests/Repro.Tests.ps1) from the project folder.

## PowerShell

Run these commands from the project folder. By default the script prints results to the console and writes no reports.

```powershell
# Local checks, optionally with a specific MCP configuration
.\CodexDoctor.ps1
.\CodexDoctor.ps1 -ConfigPath .\config.toml

# Inspect one file or compare two files
.\CodexDoctor.ps1 -After .\samples\after.json
.\CodexDoctor.ps1 -Before .\samples\before.json -After .\samples\after.json -OpenReport

# Save a pair of files without opening a browser
.\CodexDoctor.ps1 -OutputDirectory .\reports

# Work with structured results
$result = .\CodexDoctor.ps1 -Before .\samples\before.json -After .\samples\after.json -PassThru
$result.rows | Where-Object { $_.change -eq 'regressed' }
```

`-OpenReport` uses the temporary folder unless you also set `-OutputDirectory`. Choose a writable folder on a fixed local drive without junctions or symbolic links. Each run creates a new pair of files. With `-PassThru`, the saved paths are available as `$result.files.html` and `$result.files.markdown` when saving is enabled.

### Bring your own JSON

If your installed Codex CLI supports `codex doctor --json`, you can capture a report separately with `codex doctor --json > before.json`. Repeat after an update with a different filename. The CLI may perform network checks. This tool only imports the files you select.

The importer accepts local JSON files up to 8 MiB. The [before](samples/before.json) and [after](samples/after.json) examples show both supported shapes for `checks`, an array and an object keyed by check ID. A minimal report looks like this.

```json
{
  "schemaVersion": 1,
  "codexVersion": "0.167.0",
  "checks": [
    { "id": "network.websocket_reachability", "status": "fail" }
  ]
}
```

At least one [recognized check](src/DoctorJson.ps1) is required. Unrecognized IDs are counted and omitted. Status comparisons use `ok`, `warning`, and `fail` in increasing severity. A check present in only one file is marked `added` or `removed`. Unknown status values are inconclusive.

## Scope and privacy

- **Windows.** Checks OS and PowerShell versions, local CLI launchers on PATH, Store package registration, desktop entry and app alias files. Restricted package access can produce `unknown`. The desktop app can work without a standalone CLI.
- **Proxy.** Compares process proxy variable presence with the WinINET manual switch. Differences may be intentional. The scanner does not compare endpoints, evaluate PAC scripts or test connectivity.
- **MCP.** Reads `config.toml` under `CODEX_HOME` or `$HOME\.codex`. It checks explicit `[mcp_servers.name]` tables and local command locations. Server numbers follow file order. The scanner supports a subset of TOML and regular files up to 1 MiB on a fixed local drive. Disabled and URL-based servers are skipped. The desktop process may have a different PATH.
- **Sharing.** Checks leave settings untouched, never launch discovered commands and never upload reports. Imported free text, raw logs, URLs and paths are excluded from generated reports. Versions, check statuses and server counts can still reveal setup details. Keep raw JSON and configuration private. Review the Markdown, add reproduction steps and remove any sensitive information before posting.

## Development

Run `.\tests\Run.ps1` from the project folder. The tests use plain PowerShell. For a [bug report](https://github.com/shuaibizihua/Codex-Doctor-Windows/issues), include the relevant checks and what you expected to happen.

[MIT license](LICENSE)
