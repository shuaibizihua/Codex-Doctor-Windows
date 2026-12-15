# The reader is stubbed throughout. No changes to the registry or environment.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot '..\src\McpChecks.ps1')
. (Join-Path $PSScriptRoot '..\src\CliOverride.ps1')

function Assert-CdwOverride {
    param([bool]$Test, [string]$Label)
    if (!$Test) { throw "CLI override check failed - $Label" }
}

function Get-CdwOverrideFixture {
    param($ProcessValue, $UserValue)
    function Read-CdwCliOverrideValue {
        param($Scope)
        if ($Scope -eq 'process') { return $ProcessValue }
        if ($Scope -eq 'user') { return $UserValue }
        throw 'Unexpected scope'
    }
    Get-CdwCliOverrideChecks
}

Assert-CdwOverride (@(Get-CdwOverrideFixture $null ' ').Count -eq 0) 'empty overrides'
& {
    function Get-CdwMcpFileState { throw 'Unsupported path must not be probed' }
    foreach ($bad in @(
        'codex.exe', '..\codex.exe', 'C:relative.exe', '\\host\share\codex.exe',
        '\\?\C:\codex.exe', '/mnt/c/bin/codex.exe', 'C:\%APPDATA%\codex.exe',
        'C:\$USER\codex.exe', 'C:\test\..\file.exe', 'C:\x\app.exe:stream',
        'C:\bin\*.exe', '"C:\Program Files\codex.exe"'
    )) {
        $rows = @(Get-CdwOverrideFixture $null $bad)
        Assert-CdwOverride ($rows.Count -eq 1 -and $rows[0].status -eq 'unknown') 'unverifiable override'
        Assert-CdwOverride ($rows[0].id -eq 'windows.cli_override.user') 'user scope'
    }
}
& {
    function Get-CdwMcpFileState { param($FilePath) return 'skip' }
    $row = Get-CdwOverrideFixture 'C:\inaccessible\codex.exe' $null
    Assert-CdwOverride ($row.status -eq 'unknown') 'unreadable file or reparse point'
}

$folder = [IO.Path]::Combine([IO.Path]::GetTempPath(), 'cdw-override-' + [guid]::NewGuid().ToString('N'))
$existing = [IO.Path]::Combine($folder, 'f00dba5e private-marker.exe')
$missing = [IO.Path]::Combine($folder, 'old-build', 'missing.exe')
[void][IO.Directory]::CreateDirectory($folder)
try {
    [IO.File]::WriteAllText($existing, 'Not an executable')
    $rows = @(Get-CdwOverrideFixture $existing $missing)
    Assert-CdwOverride ($rows.Count -eq 2) 'both scopes'
    Assert-CdwOverride ($rows[0].id -ceq 'windows.cli_override.process' -and $rows[0].status -ceq 'ok') 'file present'
    Assert-CdwOverride ($rows[1].id -ceq 'windows.cli_override.user' -and $rows[1].status -ceq 'fail') 'missing user override'
    Assert-CdwOverride ($rows[0].summary -match 'not verified' -and $rows[1].summary -match 'missing') 'file health only'
    Assert-CdwOverride ((ConvertTo-Json $rows) -notmatch 'private-marker|cdw-override|old-build|f00dba5e|missing\.exe') 'raw path leakage'
    foreach ($row in $rows) {
        Assert-CdwOverride (($row.PSObject.Properties.Name -join ',') -ceq 'id,status,summary,version') 'result shape'
        Assert-CdwOverride ($null -eq $row.version) 'no inferred version'
    }
    $same = @(Get-CdwOverrideFixture $existing $existing)
    Assert-CdwOverride ($same.Count -eq 2 -and ($same.status -join ',') -ceq 'ok,ok') 'same file in both scopes'
    $dir = Get-CdwOverrideFixture $folder $null
    Assert-CdwOverride ($dir.status -ceq 'unknown') 'directory instead of file'
} finally {
    [IO.File]::Delete($existing)
    [IO.Directory]::Delete($folder)
}
Write-Output 'CLI override checks passed.'
