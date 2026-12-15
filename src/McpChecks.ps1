# Narrow, read-only MCP inspection for Windows PowerShell 5.1 and PowerShell 7.
# Never run a configured command, expand variables or print raw TOML/errors.

function New-CdwMcpCheck {
    param([string]$Id, [string]$Status, [string]$Summary)
    [pscustomobject]@{ id = $Id; status = $Status; summary = $Summary; version = $null }
}

function Get-CdwMcpFileState {
    param([string]$FilePath)
    # Only inspect absolute files on fixed local drives. Check every parent
    # before descending, so a directory junction cannot point us at a share.
    if ($FilePath.Length -gt 1024 -or $FilePath -notmatch '^[a-z]:[\\/]') { return 'skip' }
    try {
        $drive = [IO.DriveInfo]::new($FilePath.Substring(0, 3))
        if ($drive.DriveType -ne [IO.DriveType]::Fixed) { return 'skip' }
        $current = $drive.Name
        $parts = $FilePath.Substring(3).Split([char[]]'\/')
        foreach ($part in $parts) {
            if (!$part -or $part -match '[<>:"|?*\x00-\x1f]|[. ]$|^(con|aux|prn|nul|com[0-9]|lpt[0-9])(\.|$)') {
                return 'skip'
            }
            $current = [IO.Path]::Combine($current, $part)
            $attrs = [IO.File]::GetAttributes($current)
            if ($attrs -band [IO.FileAttributes]::ReparsePoint) { return 'skip' }
        }
        if ($attrs -band [IO.FileAttributes]::Directory) { return 'skip' }
        return 'exists'
    } catch {
        $cause = $_.Exception.GetBaseException()
        if ($cause -is [IO.FileNotFoundException] -or $cause -is [IO.DirectoryNotFoundException]) {
            return 'missing'
        }
        return 'skip'
    }
}

function Get-CdwMcpCommandState {
    param([string]$Command)
    if (!$Command -or $Command -match '[%$]') { return 'skip' }
    if ($Command -match '^[a-z]:[\\/]') { return Get-CdwMcpFileState $Command }
    # Best effort only. PATH here may differ from the desktop process.
    # Avoid Get-Command, module discovery and network-backed directories.
    if ($Command -notmatch '^[a-z0-9_][a-z0-9_.+-]{0,95}$' -or !$env:PATH) { return 'skip' }
    $suffixes = @('.exe', '.cmd', '.bat', '.com')
    if ($Command -match '\.(exe|cmd|bat|com)$') { $suffixes = @('') }
    $checked = $false
    foreach ($folder in $env:PATH.Split(';')) {
        $folder = $folder.Trim().Trim('"').TrimEnd([char[]]'\/')
        if ($folder -notmatch '^[a-z]:[\\/]' -or $folder -match '[%$]') { continue }
        foreach ($suffix in $suffixes) {
            $state = Get-CdwMcpFileState "$folder\$Command$suffix"
            if ($state -eq 'exists') { return 'onpath' }
            if ($state -eq 'missing') { $checked = $true }
        }
    }
    if ($checked) { return 'offpath' }
    return 'skip'
}

function Read-CdwMcpTables {
    param([string[]]$Lines)
    # Not a TOML validator. Scan explicit [mcp_servers.name] tables only.
    # Mask quoted text before counting multiline array brackets. Refuse
    # ambiguous syntax rather than treating strings or nested keys as commands.
    $quoted = '"(?:[^"\\]|\\.)*"|''[^'']*'''
    $field = '(?:[a-zA-Z0-9_-]+|''[^'']+''|"[^"\\]+")'
    $header = '^\[\s*mcp_servers\s*\.\s*(' + $field + ')\s*\]\s*(?:#.*)?$'
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $tables = [Collections.Generic.List[object]]::new()
    $table = $null
    $depth = 0
    foreach ($row in $Lines) {
        $line = $row.Trim()
        if (!$line -or $line.StartsWith('#')) { continue }
        if ($line.Length -gt 16384 -or $line.Contains('"""') -or $line.Contains("'''")) { throw 'Unsupported line' }
        $flat = (($line -creplace $quoted, 'x') -split '#', 2)[0].Trim()
        if ($flat -match '["'']') { throw 'Unterminated string' }
        if (!$depth -and $flat.StartsWith('[')) {
            $table = $null
            if ($line -cmatch $header) {
                if (!$seen.Add($Matches[1].Trim([char[]]'"''')) -or $tables.Count -ge 128) {
                    throw 'Duplicate or excessive tables'
                }
                $table = @{}
                $tables.Add($table)
            } elseif ($flat -cnotmatch '^\[\s*[\w-]+(\s*\.\s*[\w-]+)*\s*\]$|^\[\[\s*[\w-]+(\s*\.\s*[\w-]+)*\s*\]\]$' -or
                $flat -cmatch '^\[+\s*mcp_servers\s*(?:\]|$)' -or $flat -cmatch '^\[\[\s*mcp_servers\b') {
                throw 'Unsupported table'
            }
            continue
        }
        if (!$depth) {
            if ($flat -cnotmatch '^[\w-]+(\s*\.\s*[\w-]+)*\s*=\s*\S' -or
                $flat -cmatch '^mcp_servers\s*[.=]') { throw 'Unsupported assignment' }
            if ($null -ne $table -and $line -cmatch '^(command|enabled|url)\s*=\s*(.+)$') {
                $key = $Matches[1]
                $value = $Matches[2]
                if ($table.ContainsKey($key)) { throw 'Duplicate field' }
                if ($key -eq 'enabled') {
                    if ($value -cnotmatch '^(true|false)\s*(?:#.*)?$') { throw 'Invalid enabled flag' }
                    $table.enabled = $Matches[1] -ceq 'true'
                } elseif ($value -cmatch "^'([^']*)'\s*(?:#.*)?$") {
                    $table[$key] = $Matches[1]
                } elseif ($value -cmatch '^"((?:[^"\\]|\\\\)*)"\s*(?:#.*)?$') {
                    $table[$key] = $Matches[1].Replace('\\', '\')
                } else {
                    throw 'Unsupported command or URL'
                }
            }
        }
        $depth += [regex]::Matches($flat, '\[').Count - [regex]::Matches($flat, '\]').Count
        if ($depth -lt 0) { throw 'Unbalanced array' }
    }
    if ($depth) { throw 'Unterminated array' }
    return $tables
}

function Get-CdwMcpChecks {
    param([string]$ConfigPath)
    try {
        if (!$ConfigPath) {
            $base = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { [IO.Path]::Combine($HOME, '.codex') }
            $ConfigPath = [IO.Path]::Combine($base, 'config.toml')
        } elseif ($ConfigPath -notmatch '^[\\/]|:') {
            $ConfigPath = [IO.Path]::GetFullPath([IO.Path]::Combine($PWD.Path, $ConfigPath))
        }
        $state = Get-CdwMcpFileState $ConfigPath
        if ($state -eq 'missing') {
            return New-CdwMcpCheck 'mcp.config' 'unknown' 'No configuration file found. MCP checks skipped.'
        }
        if ($state -ne 'exists' -or [IO.FileInfo]::new($ConfigPath).Length -gt 1MB) {
            return New-CdwMcpCheck 'mcp.config' 'unknown' 'Only regular files up to 1 MiB on fixed local drives are inspected.'
        }
        $lines = [IO.File]::ReadAllLines($ConfigPath, [Text.UTF8Encoding]::new($false, $true))
        $tables = @(Read-CdwMcpTables $lines)
    } catch {
        return New-CdwMcpCheck 'mcp.config' 'warning' 'Cannot safely scan this configuration. Check access, TOML syntax and supported table format.'
    }
    if (!$tables.Count) {
        return New-CdwMcpCheck 'mcp.config' 'unknown' 'No explicit MCP server tables recognized in this file.'
    }
    New-CdwMcpCheck 'mcp.config' 'ok' 'Read explicit MCP server tables. This scan does not validate all TOML settings.'
    $index = 0
    $cache = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($table in $tables) {
        $index++
        $id = "mcp.server.$index"
        if ($table.ContainsKey('enabled') -and !$table.enabled) {
            New-CdwMcpCheck $id 'unknown' 'Disabled server. Check skipped.'
        } elseif ($table.ContainsKey('url') -and $table.ContainsKey('command')) {
            New-CdwMcpCheck $id 'warning' 'Both URL and command are set. Verify the transport.'
        } elseif ($table['url']) {
            New-CdwMcpCheck $id 'unknown' 'URL server. No network request made.'
        } elseif (!$table['command']) {
            New-CdwMcpCheck $id 'warning' 'No supported command or URL found. Verify this server table.'
        } else {
            if (!$cache.ContainsKey($table.command)) {
                $cache[$table.command] = Get-CdwMcpCommandState $table.command
            }
            switch ($cache[$table.command]) {
                'exists'  { New-CdwMcpCheck $id 'ok' 'Local command file exists. Launch not tested.' }
                'missing' { New-CdwMcpCheck $id 'fail' 'Local command file missing. Check for a stale runtime path.' }
                'onpath'  { New-CdwMcpCheck $id 'ok' 'Matching command file found on the local PATH. Launch not tested.' }
                'offpath' { New-CdwMcpCheck $id 'warning' 'No match on the checked local PATH entries. The app environment may differ.' }
                default   { New-CdwMcpCheck $id 'unknown' 'Command location not verified. Only local paths and simple command names are checked.' }
            }
        }
    }
}
