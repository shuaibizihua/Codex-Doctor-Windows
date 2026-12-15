# Offline import of existing Codex Doctor reports. The imported objects contain
# only canonical fields; source summaries, paths, notes and details stay local.

function Get-CdwDoctorLabels {
    # IDs from https://github.com/openai/codex/issues/59087 (schema 1).
    # Keep the labels local even when an upstream check includes a summary.
    [ordered]@{
        'app_server.status'                = 'App server status'
        'auth.credentials'                 = 'Authentication configuration'
        'config.load'                      = 'Configuration loading'
        'desktop.app.version'              = 'Desktop version'
        'desktop.app_server.handshake'     = 'Desktop app server handshake'
        'desktop.security.enforcement'     = 'Desktop security settings'
        'git.environment'                  = 'Git environment'
        'git.worktree.dev_drive'           = 'Git worktree Dev Drive'
        'installation'                     = 'CLI installation'
        'mcp.config'                       = 'MCP configuration'
        'network.env'                      = 'Network environment'
        'network.provider_reachability'    = 'Provider HTTP connection'
        'network.websocket_reachability'   = 'Responses WebSocket connection'
        'runtime.provenance'               = 'Runtime source'
        'runtime.search'                   = 'Runtime lookup'
        'sandbox.filesystem_paths'         = 'Sandbox filesystem paths'
        'sandbox.helpers'                  = 'Sandbox helpers'
        'security.endpoint'                = 'Endpoint security'
        'state.paths'                      = 'State directories'
        'state.rollout_db_parity'          = 'Local history consistency'
        'system.disk'                      = 'Disk space'
        'system.environment'               = 'System environment'
        'terminal.env'                     = 'Terminal environment'
        'terminal.title'                   = 'Terminal title'
        'updates.status'                   = 'Update status'
    }
}

function Read-CdwLocalDoctorJson {
    param([string]$Path)
    # Avoid PowerShell providers, wildcards, UNC, NT device paths and ADS.
    if ([string]::IsNullOrWhiteSpace($Path) -or $Path -match '^[\\/]{2}|^(?![A-Za-z]:[\\/])[^\\/]*:') {
        throw 'Expected a local file.'
    }
    $base = (Get-Location -PSProvider FileSystem).ProviderPath
    $fullPath = [IO.Path]::GetFullPath([IO.Path]::Combine($base, $Path))
    $root = [IO.Path]::GetPathRoot($fullPath)
    if ($root -match '^[\\/]{2}' -or $fullPath.Substring($root.Length).Contains(':')) {
        throw 'Expected a local file.'
    }
    if ([IO.Path]::DirectorySeparatorChar -eq '\') {
        $drive = [IO.DriveInfo]::new($root)
        if ($drive.DriveType -notin @('Fixed', 'Removable', 'Ram')) {
            throw 'Expected a local drive.'
        }
    }
    # Walk from the root down, before opening the file, to exclude junctions.
    $cursor = $root
    foreach ($part in $fullPath.Substring($root.Length).Split([IO.Path]::DirectorySeparatorChar)) {
        $cursor = [IO.Path]::Combine($cursor, $part)
        if ([IO.File]::GetAttributes($cursor) -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Expected a regular local file.'
        }
    }

    $stream = [IO.File]::OpenRead($fullPath)
    try {
        if ($stream.Length -gt 8MB) { throw 'Report exceeds 8 MiB.' }
        # Windows PowerShell writes UTF-16LE when redirecting stdout with >.
        $reader = [IO.StreamReader]::new($stream, [Text.UTF8Encoding]::new($false, $true), $true)
        try { $raw = $reader.ReadToEnd().Trim() } finally { $reader.Dispose() }
    } finally {
        $stream.Dispose()
    }
    if (-not ($raw.StartsWith('{') -and $raw.EndsWith('}'))) {
        throw 'Expected a JSON object.'
    }
    ConvertFrom-Json -InputObject $raw -ErrorAction Stop
}

function Get-CdwDoctorStatus {
    param($Status)
    # Return literals only, including for future status names.
    if ($Status -is [string]) {
        switch -CaseSensitive ($Status) {
            'ok'      { return 'ok' }
            'warning' { return 'warning' }
            'fail'    { return 'fail' }
        }
    }
    return 'unknown'
}

function Read-CdwDoctorReport {
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Path)

    try {
        $data = Read-CdwLocalDoctorJson -Path $Path
        $schema = $data.PSObject.Properties['schemaVersion']
        if ($null -ne $schema -and
            (($schema.Value -isnot [int] -and $schema.Value -isnot [long]) -or $schema.Value -ne 1)) {
            throw 'Unsupported schema.'
        }
        $version = $null
        $sourceVersion = $data.PSObject.Properties['codexVersion']
        if ($null -ne $sourceVersion -and $sourceVersion.Value -is [string] -and
            $sourceVersion.Value -cmatch '\A[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}\z') {
            $version = $sourceVersion.Value
        }

        $labels = Get-CdwDoctorLabels
        $checks = [Collections.Generic.List[object]]::new()
        $seen = @{}
        $skipped = 0
        $source = $data.checks
        $isMap = $source -is [System.Management.Automation.PSCustomObject]
        if ($isMap) {
            $entries = $source.PSObject.Properties
        } elseif ($source -is [array]) {
            $entries = $source
        } else {
            throw 'Invalid checks collection.'
        }
        foreach ($entry in $entries) {
            if ($isMap) {
                $row = $entry.Value
                $id = $entry.Name
            } else {
                $row = $entry
                $id = $row.id
            }
            if ($id -isnot [string] -or $id -cnotmatch '\A[a-z][a-z0-9._]{0,63}\z' -or
                -not $labels.Contains($id)) {
                $skipped++
                continue
            }
            if ($row -isnot [System.Management.Automation.PSCustomObject] -or
                $seen.ContainsKey($id) -or $row.status -isnot [string]) {
                throw 'Invalid or duplicate check.'
            }
            $rowId = $row.PSObject.Properties['id']
            if ($isMap -and $null -ne $rowId -and
                ($rowId.Value -isnot [string] -or $rowId.Value -cne $id)) {
                throw 'Mismatched check ID.'
            }
            $seen[$id] = $true
            $checks.Add([pscustomobject]@{
                id = $id
                status = Get-CdwDoctorStatus -Status $row.status
                summary = $labels[$id]
                version = $null
            })
        }
        if ($checks.Count -eq 0) { throw 'No recognized checks.' }
        [pscustomobject]@{ version = $version; checks = $checks.ToArray(); skipped = $skipped }
    } catch {
        # JSON parser exceptions may include source text or local file paths.
        throw 'Cannot import report. Use a local Codex Doctor JSON file (schema 1, up to 8 MiB) with recognized checks.'
    }
}

function Compare-CdwDoctorReports {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Before,
        [Parameter(Mandatory)]$After
    )
    $old = @{}
    $new = @{}
    foreach ($row in $Before.checks) { $old[$row.id] = Get-CdwDoctorStatus -Status $row.status }
    foreach ($row in $After.checks)  { $new[$row.id] = Get-CdwDoctorStatus -Status $row.status }
    $rank = @{ ok = 0; warning = 1; fail = 2 }
    foreach ($id in (Get-CdwDoctorLabels).Keys) {
        if (-not $old.ContainsKey($id) -and -not $new.ContainsKey($id)) { continue }
        $a = if ($old.ContainsKey($id)) { $old[$id] } else { 'missing' }
        $b = if ($new.ContainsKey($id)) { $new[$id] } else { 'missing' }
        $change = if ($a -eq 'missing') { 'added' }
            elseif ($b -eq 'missing') { 'removed' }
            elseif ($a -eq 'unknown' -or $b -eq 'unknown') { 'unknown' }
            elseif ($a -eq $b) { 'unchanged' }
            elseif ($rank[$a] -lt $rank[$b]) { 'regressed' }
            else { 'improved' }
        [pscustomobject]@{ id = $id; before = $a; after = $b; change = $change }
    }
}
