<#
.SYNOPSIS
    Run a local Windows check, inspect a Codex doctor JSON file, or compare two files.
.EXAMPLE
    .\CodexDoctor.ps1 -OpenReport
.EXAMPLE
    .\CodexDoctor.ps1 -Before .\samples\before.json -After .\samples\after.json -OpenReport
.EXAMPLE
    .\CodexDoctor.ps1 -After .\samples\after.json -PassThru
#>
[CmdletBinding(DefaultParameterSetName='Local')]
param(
    [Parameter(ParameterSetName='Local')]
    [string]$ConfigPath,
    [Parameter(ParameterSetName='Import')]
    [string]$Before,
    [Parameter(Mandatory=$true,ParameterSetName='Import')]
    [ValidateNotNullOrEmpty()][string]$After,
    [string]$OutputDirectory,
    [switch]$OpenReport,
    [switch]$PassThru
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
. "$PSScriptRoot\src\WindowsChecks.ps1"
. "$PSScriptRoot\src\McpChecks.ps1"
. "$PSScriptRoot\src\CliOverride.ps1"
. "$PSScriptRoot\src\DoctorJson.ps1"
. "$PSScriptRoot\src\Report.ps1"

$toolVersion = '0.2.0'
$mode = 'local'
$previous = $null
$latest = $null
$delta = @()
if ($PSCmdlet.ParameterSetName -eq 'Import') {
    $mode = 'inspect'
    $latest = Read-CdwDoctorReport -Path $After
    if ($PSBoundParameters.ContainsKey('Before')) {
        if ([string]::IsNullOrWhiteSpace($Before)) { throw 'Select a valid before report.' }
        $mode = 'compare'
        $previous = Read-CdwDoctorReport -Path $Before
        $delta = @(Compare-CdwDoctorReports -Before $previous -After $latest)
    }
} else {
    $win = @(Get-CdwWindowsChecks; Get-CdwCliOverrideChecks)
    if ($PSBoundParameters.ContainsKey('ConfigPath')) {
        $mcp = @(Get-CdwMcpChecks -ConfigPath $ConfigPath)
    } else {
        $mcp = @(Get-CdwMcpChecks)
    }
    $latest = [pscustomobject]@{ checks = @($win + $mcp); version = $null; skipped = 0 }
}
$model = New-CdwReportModel -Mode $mode -Current $latest -Previous $previous -Delta $delta -ToolVersion $toolVersion
if (-not $PassThru) {
    Write-Host "Codex Doctor Windows  v$toolVersion  /  $mode" -ForegroundColor Cyan
    foreach ($item in $model.rows) {
        $color = switch ($item.status) {
            'fail' { 'Red' }
            'warning' { 'Yellow' }
            'ok' { 'Green' }
            default { 'DarkGray' }
        }
        $state = $item.status
        if ($mode -eq 'compare') { $state = "$($item.before) -> $state" }
        Write-Host ('{0,-21} {1,-35} {2} {3}' -f $state,$item.id,$item.version,$item.summary) -ForegroundColor $color
    }
    if ($model.skipped -gt 0) { Write-Host "Checks excluded by the allowlist: $($model.skipped)" }
}
if ($OpenReport -or $PSBoundParameters.ContainsKey('OutputDirectory')) {
    if (-not $PSBoundParameters.ContainsKey('OutputDirectory')) {
        $OutputDirectory = [IO.Path]::Combine([IO.Path]::GetTempPath(), 'CodexDoctorWindows')
    }
    $paths = Write-CdwReports -Model $model -Directory $OutputDirectory
    if (-not $PassThru) {
        Write-Host ('HTML      ' + $paths.html)
        Write-Host ('Markdown  ' + $paths.markdown)
    }
    $model | Add-Member -NotePropertyName 'files' -NotePropertyValue $paths
    if ($OpenReport) { Invoke-Item -LiteralPath $paths.html }
}
if ($PassThru) { $model }
