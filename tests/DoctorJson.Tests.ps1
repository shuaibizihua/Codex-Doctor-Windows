Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../src/DoctorJson.ps1')

function Assert-CdwJson {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "Doctor JSON test failed: $Message" }
}

function Assert-CdwRejectedFile {
    param([string]$Path)
    $message = ''
    try { $null = Read-CdwDoctorReport -Path $Path } catch { $message = $_.Exception.Message }
    Assert-CdwJson ($message -eq 'Cannot import report. Use a local Codex Doctor JSON file (schema 1, up to 8 MiB) with recognized checks.') 'unsafe error message or missing rejection'
}

$testPath = [IO.Path]::GetTempFileName()
try {
    $jsonA = @'
{
    "schemaVersion": 1, "codexVersion": "0.166.0",
    "checks": [
        {"id":"network.provider_reachability","status":"ok","summary":"SECRET","details":["SECRET"]},
        {"id":"network.websocket_reachability","status":"ok"},
        {"id":"installation","status":"fail","issues":[{"cause":"SECRET"}]},
        {"id":"state.paths","status":"warning"},
        {"id":"runtime.search","status":"SECRET"},
        {"id":"auth.credentials","status":"ok"},
        {"id":"system.disk","status":"warning"},
        {"id":"SECRET","status":"ok"},
        {"id":"mcp.config\nSECRET","status":"ok"}
    ]
}
'@
    [IO.File]::WriteAllText($testPath, $jsonA, [Text.UTF8Encoding]::new($false))
    $before = Read-CdwDoctorReport -Path $testPath
    Assert-CdwJson ($before.version -ceq '0.166.0' -and $before.skipped -eq 2) 'numeric version and skipped count'
    Assert-CdwJson ($before.checks.Count -eq 7 -and $before.checks[4].status -ceq 'unknown') 'array shape and unknown status'
    $jsonB = @'
{
    "schemaVersion": 1, "codexVersion": "0.166.0-alpha.5.1",
    "checks": {
        "network.provider_reachability": {"status":"ok","details":{"url":"SECRET"}},
        "network.websocket_reachability": {"id":"network.websocket_reachability","status":"fail"},
        "installation": {"status":"warning"},
        "mcp.config": {"status":"ok","summary":"SECRET"},
        "runtime.search": {"status":"ok"},
        "auth.credentials": {"status":"warning"},
        "system.disk": {"status":"ok"},
        "SECRET": {"status":"ok"}
    }
}
'@
    [IO.File]::WriteAllText($testPath, $jsonB, [Text.Encoding]::Unicode)
    $after = Read-CdwDoctorReport -Path $testPath
    Assert-CdwJson ($null -eq $after.version -and $after.skipped -eq 1) 'non-numeric version and skipped object keys'
    Assert-CdwJson ($after.checks.Count -eq 7) 'object checks and UTF-16LE'
    $diff = @(Compare-CdwDoctorReports -Before $before -After $after)
    $wire = ConvertTo-Json -InputObject @($before, $after, $diff) -Depth 8
    Assert-CdwJson ($wire -notmatch 'SECRET|alpha|details|issues') 'source fields leaked'
    Assert-CdwJson ($diff.Count -eq 8) 'expected union of recognized IDs'
    $observed = @{}
    foreach ($row in $diff) { $observed[$row.id] = $row }
    Assert-CdwJson ($observed['network.provider_reachability'].change -eq 'unchanged') 'same status'
    Assert-CdwJson ($observed['network.websocket_reachability'].change -eq 'regressed') 'ok to fail'
    Assert-CdwJson ($observed['installation'].change -eq 'improved') 'fail to warning'
    Assert-CdwJson ($observed['auth.credentials'].change -eq 'regressed') 'ok to warning'
    Assert-CdwJson ($observed['system.disk'].change -eq 'improved') 'warning to ok'
    Assert-CdwJson ($observed['runtime.search'].change -eq 'unknown') 'unknown to ok'
    Assert-CdwJson ($observed['mcp.config'].change -eq 'added' -and $observed['mcp.config'].before -eq 'missing') 'added'
    Assert-CdwJson ($observed['state.paths'].change -eq 'removed' -and $observed['state.paths'].after -eq 'missing') 'removed'

    [IO.File]::WriteAllText($testPath, '{"checks":[{"id":"config.load","status":"ok"}]}')
    $one = Read-CdwDoctorReport -Path $testPath
    Assert-CdwJson ($one.checks -is [array] -and $one.checks.Count -eq 1 -and $null -eq $one.version) 'single check without version'
    foreach ($bad in @(
        'SECRET',
        '{"checks":{SECRET}}',
        '{}',
        '[{"checks":{"installation":{"status":"ok"}}}]',
        '{"schemaVersion":2,"checks":{"installation":{"status":"ok"}}}',
        '{"checks":[]}',
        '{"checks":{"SECRET":{"status":"ok"}}}',
        '{"checks":{"installation":{"status":["SECRET"]}}}',
        '{"checks":{"installation":{"status":"ok","id":"mcp.config"}}}',
        '{"checks":[{"id":"mcp.config","status":"ok"},{"id":"mcp.config","status":"fail"}]}'
    )) {
        [IO.File]::WriteAllText($testPath, $bad)
        Assert-CdwRejectedFile $testPath
    }
    # Exercise the size guard without allocating the contents in memory.
    $handle = [IO.File]::OpenWrite($testPath)
    try { $handle.SetLength(8MB + 1) } finally { $handle.Dispose() }
    Assert-CdwRejectedFile $testPath
    Assert-CdwRejectedFile ($testPath + '.SECRET')
    Assert-CdwRejectedFile 'Env:SECRET'
    Assert-CdwRejectedFile '\\invalid.example\SECRET\sample.json'
    Write-Host 'Doctor JSON tests passed.'
} finally {
    Remove-Item -LiteralPath $testPath -Force -ErrorAction SilentlyContinue
}
