# Plain PowerShell, no Pester dependency. No files or registry settings are changed.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'src/WindowsChecks.ps1')

function Assert-CdwWindowsTest {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

$rows = @(Get-CdwWindowsChecks)
Assert-CdwWindowsTest ($rows.Count -eq 6) 'Expected six Windows checks.'
foreach ($suffix in 'os', 'powershell', 'cli', 'desktop', 'alias', 'proxy') {
    $row = @($rows | Where-Object { $_.id -eq "windows.$suffix" })
    Assert-CdwWindowsTest ($row.Count -eq 1) "Missing or duplicate check $suffix."
    Assert-CdwWindowsTest (($row[0].PSObject.Properties.Name -join ',') -ceq 'id,status,summary,version') 'Unexpected output fields.'
    Assert-CdwWindowsTest ($row[0].status -cin @('ok','warning','fail','unknown')) 'Invalid status.'
    Assert-CdwWindowsTest ($row[0].summary -cmatch '\A[A-Za-z .,]+\z') 'Unexpected text in a Windows summary.'
    $v = $row[0].version
    Assert-CdwWindowsTest ($null -eq $v -or $v -cmatch '\A[0-9]+([.-][0-9]+){1,3}\z') 'Invalid version format.'
}

Assert-CdwWindowsTest ($null -eq (New-CdwWindowsResult 'test' 'ok' 'Test.' '1.0-secret').version) 'Invalid version escaped filtering.'
Assert-CdwWindowsTest (-not (Test-CdwLocalDrive '\\host\share')) 'UNC paths must be skipped.'
Assert-CdwWindowsTest (-not (Test-CdwLocalDrive '.\relative')) 'Relative PATH entries must be skipped.'
Assert-CdwWindowsTest (-not (Test-CdwLocalDrive '\\?\C:\device')) 'Device paths must be skipped.'
Assert-CdwWindowsTest ((Get-CdwCliCheck '').status -eq 'unknown') 'A missing CLI is optional.'
if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
    & {
        function Test-CdwLocalDrive { param($Path) return $Path -like 'C:\*' }
        function Test-CdwCliDirectory { param($Directory) return $Directory -like 'C:\sample*' }
        $one = Get-CdwCliCheck '"C:\Sample";c:\sample\;C:\other;C:\Sample\.\'
        $many = Get-CdwCliCheck 'C:\Sample;C:\Sample two'
        Assert-CdwWindowsTest ($one.status -eq 'ok') 'Duplicate directory references should count once.'
        Assert-CdwWindowsTest ($many.status -eq 'warning') 'Different installation directories should be flagged.'
        Assert-CdwWindowsTest ($many.summary -notmatch 'Sample') 'PATH must stay private.'
    }
}

& {
    function Read-CdwDesktopPackage { return @{state='found'; version='1.2.3.4'; aliases=@('chatgpt-desktop.exe')} }
    function Test-CdwDesktopAlias { return $false }
    $desktop = @(Get-CdwDesktopChecks)
    Assert-CdwWindowsTest ($desktop[0].status -eq 'ok' -and $desktop[0].version -eq '1.2.3.4') 'Package registration was lost.'
    Assert-CdwWindowsTest ($desktop[1].status -eq 'warning') 'The declared alias should be checked independently.'
}
& {
    function Read-CdwDesktopPackage { return @{state='unavailable'; version=$null; aliases=@()} }
    function Test-CdwDesktopAlias { return $true }
    $desktop = @(Get-CdwDesktopChecks)
    Assert-CdwWindowsTest ($desktop[0].status -eq 'unknown') 'Restricted Appx access is inconclusive.'
    Assert-CdwWindowsTest ($desktop[1].status -eq 'ok') 'A known alias can still be detected.'
}

Assert-CdwWindowsTest ((Get-CdwProxyCheck $true $false $false).status -eq 'warning') 'Process-only setting unreported.'
Assert-CdwWindowsTest ((Get-CdwProxyCheck $false $true $true).status -eq 'warning') 'Manual-only setting unreported.'
Assert-CdwWindowsTest ((Get-CdwProxyCheck $true $true $false).status -eq 'warning') 'Missing server setting unreported.'
Assert-CdwWindowsTest ((Get-CdwProxyCheck $true $true $true).status -eq 'ok') 'Enabled proxy scopes should agree.'
Assert-CdwWindowsTest ((Get-CdwProxyCheck $false $false $true).summary -match 'saved') 'A disabled saved setting should be distinguished.'
Assert-CdwWindowsTest ((Get-CdwProxyCheck $false $false $false).status -eq 'ok') 'Disabled proxy scopes should agree.'
Write-Output 'Windows checks passed.'
