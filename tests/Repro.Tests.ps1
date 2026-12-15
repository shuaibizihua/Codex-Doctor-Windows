# Offline regression for openai/codex #26011 and #59179.
# The launcher survives an update, but its helper lives under a removed build.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path -Parent $PSScriptRoot
. "$root\src\McpChecks.ps1"
. "$root\src\CliOverride.ps1"
. "$root\src\Report.ps1"

$fixture = [IO.Path]::Combine([IO.Path]::GetTempPath(), 'syntheticCdw-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($fixture)
$entry = [IO.Path]::Combine($fixture,'mock-launcher.exe')
$helper = [IO.Path]::Combine($fixture,'mock-node.exe')
$gone = [IO.Path]::Combine($fixture,'gone-build','mock-codex.exe')
$config = [IO.Path]::Combine($fixture,'config.toml')
function Read-CdwCliOverrideValue {
    param($Scope)
    if ($Scope -eq 'user') { return $gone }
}
try {
    [IO.File]::WriteAllText($entry, 'inert placeholder')
    [IO.File]::WriteAllText($helper, 'inert placeholder')
    $text = @"
[mcp_servers.synthetic_demo]
command = "$($entry.Replace('\','/').Replace('"','\"'))"
[mcp_servers.synthetic_demo.env]
CODEX_CLI_PATH = "$($gone.Replace('\','/').Replace('"','\"'))"
NODE_REPL_NODE_PATH = "$($helper.Replace('\','/').Replace('"','\"'))"
UNRELATED_VALUE = "private_fixture"
"@
    [IO.File]::WriteAllText($config,$text)
    $observed = @(Get-CdwCliOverrideChecks; Get-CdwMcpChecks -ConfigPath $config)
    $expected = @('windows.cli_override.user=fail','mcp.config=ok','mcp.server.1=ok','mcp.server.1.cli_path=fail','mcp.server.1.node_path=ok')
    $states = @($observed | ForEach-Object { "$($_.id)=$($_.status)" })
    if (($states -join ',') -cne ($expected -join ',')) { throw 'Incorrect result for a stale CLI path.' }
    $current = [pscustomobject]@{ checks=$observed; version=$null; skipped=0 }
    $model = New-CdwReportModel -Mode local -Current $current -ToolVersion '0.2.0'
    $markdown = ConvertTo-CdwMarkdown -Model $model
    if ($markdown -match 'gone-build|syntheticCdw|mock-|private_fixture|synthetic_demo') { throw 'Fixture data leaked.' }
    if ([IO.File]::ReadAllText($config) -cne $text) { throw 'Configuration changed.' }
    Write-Output 'Synthetic update scenario passed.'
    Write-Output $states
} finally {
    foreach ($file in @($entry,$helper,$config)) { [IO.File]::Delete($file) }
    [IO.Directory]::Delete($fixture)
}
