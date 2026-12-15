# Run directly in Windows PowerShell 5.1 or PowerShell 7. No Pester needed.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot '..\src\McpChecks.ps1')

function Assert-CdwMcp {
    param([bool]$Condition, [string]$Label)
    if (!$Condition) { throw "MCP assertion failed - $Label" }
}

$fixture = [IO.Path]::Combine([IO.Path]::GetTempPath(), ('cdw-' + [guid]::NewGuid().ToString('N')))
$config = [IO.Path]::Combine($fixture, 'config.toml')
$executable = [IO.Path]::Combine($fixture, 'Private #run.cmd')
$pathCommand = [IO.Path]::Combine($fixture, 'fakecmd.cmd')
$marker = [IO.Path]::Combine($fixture, 'should-not-exist')
$savedPath = $env:PATH
$savedCodex = $env:CODEX_HOME
[void][IO.Directory]::CreateDirectory($fixture)
try {
    $env:CODEX_HOME = $fixture
    $missing = Get-CdwMcpChecks
    Assert-CdwMcp ($missing.id -eq 'mcp.config' -and $missing.status -eq 'unknown') 'missing config'
    Assert-CdwMcp ((Get-CdwMcpChecks -ConfigPath '\\example.invalid\share\test').status -eq 'unknown') 'UNC config'
    [IO.File]::WriteAllText($executable, "@echo EXECUTED > ""$marker""")
    [IO.File]::WriteAllText($pathCommand, "@echo EXECUTED > ""$marker""")
    $toml = @'
# [mcp_servers.ignored]
[projects.'c:\example']
trust_level = "trusted"
[mcp_servers."Private.one"] # local file, '#' in a path
command = 'LOCALFILE' # "comment"
args = [
    "not a table [mcp_servers.ignored]",
    "escaped \" # quote",
]
[mcp_servers."Private.one".env]
command = "SECRET"
TOKEN = "VERY_PRIVATE_TOKEN"
[mcp_servers.two]
command = "ESCAPED"
[mcp_servers.three]
command = 'MISSINGFILE'
[mcp_servers.four]
enabled = false # intentional
command = 'MISSINGFILE'
[mcp_servers.five]
url = "https://example.invalid/api?token=VERY_PRIVATE_TOKEN"
[mcp_servers.six]
command = '\\example.invalid\share\no.exe'
[mcp_servers.seven]
command = "fakecmd"
[mcp_servers.eight]
command = 'not-on-the-path'
[mcp_servers.nine]
command = './relative.exe'
[mcp_servers.ten]
command = 'C:\%VARIABLE%\unknown.exe'
[mcp_servers.eleven]
command = 'LOCALFILE'
url = "https://example.invalid/"
[mcp_servers.twelve]
args = ["missing command"]
'@
    $toml = $toml.Replace('LOCALFILE',$executable).Replace('ESCAPED',$executable.Replace('\','\\'))
    $toml = $toml.Replace('MISSINGFILE', [IO.Path]::Combine($fixture, 'missing.exe'))
    [IO.File]::WriteAllText($config, $toml, [Text.UTF8Encoding]::new($true))
    $env:PATH = '\\example.invalid\unreachable;' + $fixture
    $results = @(Get-CdwMcpChecks)
    $env:PATH = $savedPath
    Assert-CdwMcp ($results.Count -eq 13) 'one result per explicit table'
    $expected = 'ok,ok,ok,fail,unknown,unknown,unknown,ok,warning,unknown,unknown,warning,warning'
    Assert-CdwMcp (($results.status -join ',') -eq $expected) 'table states'
    for ($i = 1; $i -lt $results.Count; $i++) {
        Assert-CdwMcp ($results[$i].id -eq "mcp.server.$i") 'ordinal ID'
        Assert-CdwMcp ($null -eq $results[$i].version) 'version omitted'
    }
    $json = ConvertTo-Json $results
    Assert-CdwMcp ($json -notmatch 'private|example\.invalid|secret|cdw-|fakecmd|MISSINGFILE') 'redaction'
    Assert-CdwMcp (![IO.File]::Exists($marker)) 'configured commands never launched'
    Assert-CdwMcp ([IO.File]::ReadAllText($config) -ceq $toml) 'source untouched'

    # A valid command can coexist with a missing CLI or Node helper. Test
    # cross-table matching, case, dots and '#' inside names, and literal paths.
    $runtimeConfig = @'
[mcp_servers."Private.one#1"]
command = 'LOCALFILE'
CODEX_CLI_PATH = 'LOCALFILE'  # not under .env
[mcp_servers.'private.one#1'.env] # child before its parent
"CODEX_CLI_PATH" = "ESCAPED" # path includes a literal '#'
NODE_REPL_NODE_PATH = 'MISSINGFILE'
[mcp_servers.'private.one#1']
command = 'LOCALFILE'
[mcp_servers."Private.one#1".env] # child after another server
'NODE_REPL_NODE_PATH' = 'LOCALFILE' # comment
CODEX_CLI_PATH = 'MISSINGFILE'
SOME_TOKEN = "VERY_PRIVATE_TOKEN"
[mcp_servers.third]
"enabled" = false
command = 'LOCALFILE'
[mcp_servers.third.env]
CODEX_CLI_PATH = 'MISSINGFILE'
[mcp_servers.remote]
url = 'https://example.invalid/'
[mcp_servers.remote.env]
NODE_REPL_NODE_PATH = 'MISSINGFILE'
[mcp_servers.orphan.env]
CODEX_CLI_PATH = 'MISSINGFILE'
[mcp_servers.fifth]
command = 'LOCALFILE'
[mcp_servers.fifth.env.other]
NODE_REPL_NODE_PATH = 'MISSINGFILE'
[mcp_servers.fifth.env]
OTHER_KEY = "CODEX_CLI_PATH"
# CODEX_CLI_PATH = 'MISSINGFILE'
args = [
    'NODE_REPL_NODE_PATH = "MISSINGFILE"',
]
[mcp_servers.sixth]
command = 'LOCALFILE'
[mcp_servers.sixth."env"]
NODE_REPL_NODE_PATH = "fakecmd"
CODEX_CLI_PATH = "\\\\example.invalid\\server\\missing.exe"
[mcp_servers.seventh]
command = 'LOCALFILE'
[mcp_servers.seventh.env]
NODE_REPL_NODE_PATH = 'C:\%VARIABLE%\missing.exe'
CODEX_CLI_PATH = 'C:\$HOME\missing.exe'
[mcp_servers.eighth]
command = 'LOCALFILE'
[mcp_servers.eighth.env]
CODEX_CLI_PATH = '/mnt/c/possible-wsl-path'
NODE_REPL_NODE_PATH = "C:\\path\\\u006File.exe"
'@
    $runtimeConfig = $runtimeConfig.Replace('LOCALFILE',$executable).Replace('ESCAPED',$executable.Replace('\','\\'))
    $runtimeConfig = $runtimeConfig.Replace('MISSINGFILE',[IO.Path]::Combine($fixture, 'missing.exe'))
    [IO.File]::WriteAllText($config, $runtimeConfig)
    $results = @(Get-CdwMcpChecks -ConfigPath $config)
    $expected = @(
        'mcp.config:ok',
        'mcp.server.1:ok', 'mcp.server.1.cli_path:fail', 'mcp.server.1.node_path:ok',
        'mcp.server.2:ok', 'mcp.server.2.cli_path:ok', 'mcp.server.2.node_path:fail',
        'mcp.server.3:unknown', 'mcp.server.4:unknown', 'mcp.server.5:ok',
        'mcp.server.6:ok', 'mcp.server.6.cli_path:unknown', 'mcp.server.6.node_path:unknown',
        'mcp.server.7:ok', 'mcp.server.7.cli_path:unknown', 'mcp.server.7.node_path:unknown',
        'mcp.server.8:ok', 'mcp.server.8.cli_path:unknown', 'mcp.server.8.node_path:unknown'
    )
    $actual = $results | ForEach-Object { $_.id + ':' + $_.status }
    Assert-CdwMcp (($actual -join ',') -ceq ($expected -join ',')) 'runtime file states and exact server identity'
    Assert-CdwMcp ((ConvertTo-Json $results) -notmatch 'private|example\.invalid|cdw-|\.exe|\.cmd|VARIABLE|fakecmd|secret|TOKEN|possible-wsl-path') 'runtime path redaction'
    Assert-CdwMcp (![IO.File]::Exists($marker)) 'runtime helpers never launched'
    Assert-CdwMcp ([IO.File]::ReadAllText($config) -ceq $runtimeConfig) 'runtime config unchanged'
    & {
        function Get-CdwMcpFileState { throw 'Unsupported helper paths must not be probed.' }
        foreach ($value in @('\\example.invalid\private\file', '/mnt/c/cli', 'fakecmd', 'C:\%DYNAMIC%\tool', 'C:\$HOME\app')) {
            $item = Get-CdwMcpRuntimeChecks 'mcp.server.1' @{ CODEX_CLI_PATH = $value }
            Assert-CdwMcp ($item.status -eq 'unknown') 'uncertain runtime paths skipped'
        }
    }
    foreach ($bad in @(
        '[mcp_servers.broken',
        "[mcp_servers.bad]`ncommand = 'unterminated",
        "[mcp_servers.bad]`nenabled = maybe",
        "[mcp_servers.bad]`ncommand = 'foo'`ncommand = 'bar'",
        "[mcp_servers.bad]`nargs = [",
        "[mcp_servers.bad]`n[mcp_servers.bad]",
        "[mcp_servers.bad.env]`n[mcp_servers.bad.env]",
        "[mcp_servers.bad.env]`nCODEX_CLI_PATH = 'a'`n'CODEX_CLI_PATH' = 'b'",
        "prompt = '''`n[mcp_servers.fake]`ncommand = 'fakecmd'`n'''",
        "mcp_servers.bad.command = 'fakecmd'"
    )) {
        [IO.File]::WriteAllText($config, $bad)
        $report = @(Get-CdwMcpChecks -ConfigPath $config)
        Assert-CdwMcp ($report.Count -eq 1 -and $report[0].status -eq 'warning') 'unsupported format'
    }
    [IO.File]::WriteAllText($config, '# intentionally empty')
    Assert-CdwMcp ((Get-CdwMcpChecks).status -eq 'unknown') 'no MCP'
    [IO.File]::WriteAllText($config, ('#' * (1MB + 1)))
    Assert-CdwMcp ((Get-CdwMcpChecks).status -eq 'unknown') 'large file'
    Write-Output 'MCP checks passed.'
} finally {
    $env:PATH = $savedPath
    $env:CODEX_HOME = $savedCodex
    foreach ($item in @($config, $executable, $pathCommand, $marker)) {
        [IO.File]::Delete($item)
    }
    [IO.Directory]::Delete($fixture)
}
