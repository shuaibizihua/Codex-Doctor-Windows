# No package installation or test framework required.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$tests = @(Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter '*.Tests.ps1' | Sort-Object Name)
if (!$tests.Count) { throw 'No tests found.' }
foreach ($test in $tests) {
    Write-Host "Running $($test.Name)"
    # Child scope keeps test fixtures and mocks isolated. Let failures propagate
    # as terminating errors so that powershell.exe -File exits with code 1.
    & $test.FullName
}
Write-Host "Passed $($tests.Count) test suites on PowerShell $($PSVersionTable.PSVersion)."
