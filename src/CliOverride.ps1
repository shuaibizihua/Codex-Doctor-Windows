# A desktop update can replace the versioned directory referenced by CODEX_CLI_PATH.
# Process and saved user values can differ. Neither proves which CLI the app uses.

function Read-CdwCliOverrideValue {
    param([ValidateSet('process', 'user')][string]$Scope)
    $key = $null
    try {
        if ($Scope -eq 'process') {
            return [Environment]::GetEnvironmentVariable('CODEX_CLI_PATH', [EnvironmentVariableTarget]::Process)
        }
        # A saved REG_EXPAND_SZ value may refer to another launch environment.
        # Never resolve its placeholders against this process.
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $false)
        if ($null -ne $key) {
            $value = $key.GetValue('CODEX_CLI_PATH', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($value -is [string]) { return $value }
        }
    } catch {
        # A restricted shell may not expose a scope. Never emit registry errors.
    } finally {
        if ($null -ne $key) { $key.Dispose() }
    }
}

function Get-CdwCliOverrideChecks {
    foreach ($scope in 'process', 'user') {
        $value = Read-CdwCliOverrideValue $scope
        if ([string]::IsNullOrWhiteSpace($value)) { continue }
        $state = 'skip'
        # Only probe a single literal, local path. A bare name is not a PATH lookup.
        if ($value -match '^[a-z]:[\\/]' -and $value.Substring(2) -notmatch '[%$<>:"|?*\x00-\x1f]|[. ]([\\/]|$)|[\\/]$') {
            $state = Get-CdwMcpFileState -FilePath $value
        }
        switch ($state) {
            'exists' {
                $status = 'ok'
                $summary = 'CLI override file exists. Version and launch not verified.'
            }
            'missing' {
                $status = 'fail'
                $summary = 'CLI override file missing. Check CODEX_CLI_PATH after updates.'
            }
            default {
                $status = 'unknown'
                $summary = 'CLI override not verified. Only absolute local files are checked.'
            }
        }
        [pscustomobject][ordered]@{
            id = "windows.cli_override.$scope"
            status = $status
            summary = $summary
            version = $null
        }
    }
}
