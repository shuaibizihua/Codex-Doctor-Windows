# End-to-end CLI checks. Do not open a browser or touch the user's config.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path -Parent $PSScriptRoot
$cli = Join-Path $root 'CodexDoctor.ps1'
$before = Join-Path $root 'samples\before.json'
$after = Join-Path $root 'samples\after.json'
$temp = [IO.Path]::Combine([IO.Path]::GetTempPath(), 'cdw-' + [guid]::NewGuid().ToString('N'))
$output = [IO.Path]::Combine($temp, 'private_fixture reports')
$inputFile = [IO.Path]::Combine($temp, 'private_fixture.json')
$config = [IO.Path]::Combine($temp, 'private_fixture.toml')
$utf8 = [Text.UTF8Encoding]::new($false, $true)

function Assert-CdwIntegration {
    param([bool]$Condition, [string]$Label)
    if (!$Condition) { throw "Integration test failed - $Label" }
}

function Assert-CdwExport {
    param($Result, [string]$Expected)
    foreach ($file in @($Result.files.html, $Result.files.markdown)) {
        Assert-CdwIntegration ([IO.Path]::GetDirectoryName($file) -eq $output) 'output folder'
        Assert-CdwIntegration ([IO.File]::Exists($file)) 'missing file'
    }
    $html = [IO.File]::ReadAllText($Result.files.html, $utf8)
    $md = [IO.File]::ReadAllText($Result.files.markdown, $utf8)
    Assert-CdwIntegration ($html -match '<html\b' -and $html -notmatch '__CDW_REPORT__') 'HTML template'
    Assert-CdwIntegration ($html.Contains($Expected) -and $md.Contains($Expected)) 'expected observation'
    Assert-CdwIntegration ($md.Contains("Mode - $($Result.mode)") -and $md.Contains('Steps to reproduce')) 'issue summary'
    Assert-CdwIntegration ($html -notmatch '(src|href)\s*=\s*["'']https?://') 'external resource in offline report'
    $serializedRows = ConvertTo-Json -InputObject $Result.rows -Depth 6
    Assert-CdwIntegration ("$html $md $serializedRows" -notmatch 'private_fixture|SecretMarker|personal\.invalid|secret_check') 'private input in output'
}

[void][IO.Directory]::CreateDirectory($temp)
try {
    $single = & $cli -After $after -PassThru
    Assert-CdwIntegration ($single.mode -eq 'inspect' -and $single.rows.Count -gt 0) 'inspect mode'
    Assert-CdwIntegration ($null -eq $single.PSObject.Properties['files']) 'pass-through without export'
    $argsCompare = @{ Before = $before; After = $after; OutputDirectory = $output; PassThru = $true }
    $first = & $cli @argsCompare
    Assert-CdwIntegration ($first.mode -eq 'compare' -and $first.from -and $first.to) 'compare versions'
    Assert-CdwExport $first 'network.websocket_reachability'
    $md = [IO.File]::ReadAllText($first.files.markdown, $utf8)
    Assert-CdwIntegration ($md.Contains('| network.websocket_reachability | ok | fail | regressed |')) 'regression'
    Assert-CdwIntegration ($md.Contains('| mcp.config | warning | ok | improved |')) 'improvement'
    $second = & $cli @argsCompare
    Assert-CdwIntegration ($first.files.markdown -ne $second.files.markdown -and $first.files.html -ne $second.files.html) 'unique filenames'
    Assert-CdwIntegration ([IO.File]::ReadAllText($first.files.markdown, $utf8) -ceq $md) 'earlier report preserved'

    $raw = @'
{"schemaVersion":1,"codexVersion":"0.165.0-SecretMarker","checks":[
  {"id":"installation","status":"ok","summary":"</script><script>SecretMarker()</script>","details":["C:\\private_fixture\\tmp"]},
  {"id":"network.env","status":"SecretMarker"},
  {"id":"secret_check","status":"fail"}
]}
'@
    [IO.File]::WriteAllText($inputFile, $raw, $utf8)
    $inspect = & $cli -After $inputFile -OutputDirectory $output -PassThru
    Assert-CdwIntegration ($inspect.skipped -eq 1 -and !$inspect.to -and $inspect.rows.Count -eq 2) 'unknown check excluded'
    Assert-CdwExport $inspect 'network.env'
    $diff = & $cli -Before $inputFile -After $after -OutputDirectory $output -PassThru
    Assert-CdwIntegration ($diff.skipped -eq 1 -and !$diff.from) 'private previous version excluded'
    Assert-CdwExport $diff 'installation'
    Assert-CdwIntegration ([IO.File]::ReadAllText($inputFile) -ceq $raw) 'input report unchanged'

    $toml = @'
[mcp_servers.private_fixture]
url = "https://personal.invalid/SecretMarker"
[mcp_servers.SecretMarker]
enabled = false
command = "private_fixture"
'@
    [IO.File]::WriteAllText($config, $toml, $utf8)
    $local = & $cli -ConfigPath $config -OutputDirectory $output -PassThru
    Assert-CdwIntegration ($local.mode -eq 'local' -and $local.rows.id -contains 'windows.os') 'local mode'
    Assert-CdwIntegration ($local.rows.id -contains 'mcp.server.2') 'specified config used'
    Assert-CdwExport $local 'mcp.server.1'
    Assert-CdwIntegration ([IO.File]::ReadAllText($config) -ceq $toml) 'input config unchanged'

    $count = [IO.Directory]::GetFiles($output).Length
    [IO.File]::WriteAllText($inputFile, '{SecretMarker', $utf8)
    $errorText = ''
    try { $null = & $cli -After $inputFile -OutputDirectory $output -PassThru } catch { $errorText = $_.Exception.Message }
    Assert-CdwIntegration ($errorText -and $errorText -notmatch 'SecretMarker|private_fixture') 'private import failure'
    Assert-CdwIntegration ([IO.Directory]::GetFiles($output).Length -eq $count) 'failed import wrote files'
    Write-Output 'Integration checks passed.'
} finally {
    # Remove only the files in this test's unique temporary directories.
    if ([IO.Directory]::Exists($output)) {
        foreach ($file in [IO.Directory]::GetFiles($output)) { [IO.File]::Delete($file) }
        [IO.Directory]::Delete($output)
    }
    [IO.File]::Delete($inputFile)
    [IO.File]::Delete($config)
    [IO.Directory]::Delete($temp)
}
