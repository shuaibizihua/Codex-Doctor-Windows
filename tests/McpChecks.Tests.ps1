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
    foreach ($bad in @(
        '[mcp_servers.broken',
        "[mcp_servers.bad]`ncommand = 'unterminated",
        "[mcp_servers.bad]`nenabled = maybe",
        "[mcp_servers.bad]`ncommand = 'foo'`ncommand = 'bar'",
        "[mcp_servers.bad]`nargs = [",
        "[mcp_servers.bad]`n[mcp_servers.bad]",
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
