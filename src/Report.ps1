function New-CdwReportModel {
    param([string]$Mode, $Current, $Previous, $Delta, [string]$ToolVersion)
    $skipped = [int]$Current.skipped
    $oldVersion = ''
    $rows = @()
    if ($Mode -eq 'compare') {
        $oldVersion = [string]$Previous.version
        $skipped += [int]$Previous.skipped
        $rows = @(foreach ($d in $Delta) {
            [pscustomobject][ordered]@{
                id = $d.id; before = $d.before; status = $d.after
                change = $d.change; version = ''; summary = ''
            }
        })
    } else {
        $rows = @(foreach ($c in $Current.checks) {
            [pscustomobject][ordered]@{
                id = $c.id; before = ''; status = $c.status; change = ''
                version = [string]$c.version
                summary = if ($Mode -eq 'local') { $c.summary } else { '' }
            }
        })
    }
    [pscustomobject][ordered]@{
        tool = $ToolVersion; mode = $Mode; from = $oldVersion
        to = [string]$Current.version; skipped = $skipped; rows = $rows
    }
}

function ConvertTo-CdwMarkdown {
    param($Model)
    $lines = @(
        "## Codex Doctor Windows v$($Model.tool)"
        ''
        "Mode - $($Model.mode)"
        if ($Model.from) { "  Previous Codex version - $($Model.from)" }
        if ($Model.to) { "  Current Codex version - $($Model.to)" }
        if ($Model.skipped) { "  Unrecognized entries omitted - $($Model.skipped)" }
        ''
        if ($Model.mode -eq 'compare') {
            '| Check | Before | After | Change |'
            '| --- | --- | --- | --- |'
            foreach ($r in $Model.rows) { "| $($r.id) | $($r.before) | $($r.status) | $($r.change) |" }
            ''
            'Missing or unknown results are inconclusive. Changes alone do not establish the cause.'
        } else {
            '| Check | Status | Version | Observation |'
            '| --- | --- | --- | --- |'
            foreach ($r in $Model.rows) { "| $($r.id) | $($r.status) | $($r.version) | $($r.summary) |" }
        }
        ''
        '### Steps to reproduce'
        ''
        '1. [Describe how to reproduce without personal data.]'
        ''
        '**Expected**  '
        '[What should happen?]'
        ''
        '**Observed**  '
        '[What happened? Omit private paths, credentials and raw logs.]'
    )
    ($lines -join [Environment]::NewLine) + [Environment]::NewLine
}

function Resolve-CdwReportDirectory {
    param([string]$Directory)
    # Require a local filesystem target. Reject reparse points in every existing ancestor.
    try {
        if ([string]::IsNullOrWhiteSpace($Directory) -or $Directory -match '^[\\/]{2}|::') { throw }
        $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Directory)
        $full = [IO.Path]::GetFullPath($full)
        if ($full -notmatch '^[a-zA-Z]:\\' -or $full.Substring(2).Contains(':')) { throw }
        $drive = [IO.DriveInfo]::new($full.Substring(0,3))
        if ($drive.DriveType -ne [IO.DriveType]::Fixed) { throw }
        $target = $full.Substring(0,3)
        foreach ($part in $full.Substring(3).Split('\')) {
            if (-not $part) { continue }
            $target = [IO.Path]::Combine($target,$part)
            if (-not [IO.Directory]::Exists($target)) { $null = [IO.Directory]::CreateDirectory($target) }
            if ([IO.File]::GetAttributes($target) -band [IO.FileAttributes]::ReparsePoint) { throw }
        }
        return $target
    } catch { throw 'Choose a writable folder on a local fixed drive without junctions or symlinks.' }
}

function Write-CdwReports {
    param($Model, [string]$Directory)
    $dir = Resolve-CdwReportDirectory $Directory
    $stem = 'cdw-' + $Model.mode + '-' + [DateTime]::Now.ToString('yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0,8)
    $htmlFile = [IO.Path]::Combine($dir, $stem + '.html')
    $mdFile = [IO.Path]::Combine($dir, $stem + '.md')
    $utf8 = [Text.UTF8Encoding]::new($false)
    $template = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'report.html'),$utf8)
    $md = ConvertTo-CdwMarkdown -Model $Model
    $bundle = @{ report = $Model; markdown = $md } | ConvertTo-Json -Depth 8 -Compress
    # The inline payload cannot close its script element, even if a future label contains markup.
    $bundle = $bundle.Replace('<','\u003c').Replace('>','\u003e').Replace('&','\u0026')
    $html = $template.Replace('__CDW_REPORT__',$bundle)
    foreach ($path in @($mdFile,$htmlFile)) {
        $body = if ($path -eq $htmlFile) { $html } else { $md }
        $stream = [IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try {
            $data = $utf8.GetBytes($body)
            $stream.Write($data,0,$data.Length)
        } finally { $stream.Dispose() }
    }
    [pscustomobject]@{ html = $htmlFile; markdown = $mdFile }
}
