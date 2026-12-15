# Windows PowerShell 5.1 and PowerShell 7. Offline, read-only checks.
# Never invoke an executable or script found on PATH or in an Appx manifest.

function New-CdwWindowsResult {
    param([string]$Id, [string]$Status, [string]$Summary, $Version = $null)
    if ([string]$Version -cnotmatch '\A[0-9]{1,10}([.-][0-9]{1,10}){1,3}\z') {
        $Version = $null
    }
    [pscustomobject][ordered]@{
        id = $Id
        status = $Status
        summary = $Summary
        version = $Version
    }
}

function Test-CdwLocalDrive {
    param([string]$Path)
    # Skip UNC paths, device paths, relative entries and mapped network drives.
    if ($Path -notmatch '^[a-z]:[\\/]') { return $false }
    try {
        $drive = [IO.DriveInfo]::new($Path.Substring(0, 3))
        return $drive.DriveType -in @('Fixed', 'Removable', 'Ram')
    } catch { return $false }
}

function Test-CdwCliDirectory {
    param([string]$Directory)
    foreach ($leaf in 'codex.exe', 'codex.cmd', 'codex.ps1', 'codex.bat') {
        if ([IO.File]::Exists([IO.Path]::Combine($Directory, $leaf))) { return $true }
    }
    return $false
}

function Get-CdwCliCheck {
    param([string]$SearchPath)
    # npm often creates both codex.ps1 and codex.cmd for a single installation.
    $visited = @{}
    $hits = 0
    foreach ($entry in ($SearchPath -split ';')) {
        $dir = $entry.Trim().Trim('"')
        if (-not (Test-CdwLocalDrive $dir)) { continue }
        try { $dir = [IO.Path]::GetFullPath($dir).TrimEnd('\', '/') } catch { continue }
        if ($dir.Length -eq 2) { $dir += '\' }
        if ($visited.ContainsKey($dir)) { continue }
        $visited[$dir] = $true
        if (Test-CdwCliDirectory $dir) { $hits++ }
    }
    if ($hits -gt 1) {
        New-CdwWindowsResult 'windows.cli' 'warning' 'Multiple local PATH directories contain Codex launchers. Check PATH order.'
    } elseif ($hits -eq 1) {
        New-CdwWindowsResult 'windows.cli' 'ok' 'One local PATH directory contains a Codex launcher. It was not run.'
    } else {
        New-CdwWindowsResult 'windows.cli' 'unknown' 'No CLI launcher found on local PATH. Desktop can work independently.'
    }
}

function Read-CdwDesktopPackage {
    # Keep all package paths internal. Appx may be unavailable in restricted shells.
    $info = @{
        state = 'unavailable'
        version = $null
        family = ''
        aliases = @()
    }
    try {
        $packages = @(Appx\Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction Stop -WarningAction SilentlyContinue)
        if (-not $packages.Count) {
            $info.state = 'absent'
            return $info
        }
        $app = $packages | Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1
        $info.state = 'registered'
        $info.version = [string]$app.Version
        $info.family = [string]$app.PackageFamilyName
        $xml = Appx\Get-AppxPackageManifest -Package $app.PackageFullName -ErrorAction Stop -WarningAction SilentlyContinue
        foreach ($aliasNode in $xml.SelectNodes("//*[local-name()='ExecutionAlias']")) {
            $name = $aliasNode.GetAttribute('Alias')
            if ($name -match '\A(?:chatgpt|codex)[a-z0-9._-]*\.exe\z' -and $name -ne 'codex.exe') {
                $info.aliases += $name
            }
        }
        $root = [string]$app.InstallLocation
        if (-not (Test-CdwLocalDrive $root)) { return $info }
        $root = [IO.Path]::GetFullPath($root).TrimEnd('\') + '\'
        foreach ($node in $xml.SelectNodes("//*[local-name()='Application']")) {
            $rel = $node.GetAttribute('Executable')
            if ($rel -notmatch '(?:^|[\\/])(?:ChatGPT|Codex)\.exe$' -or [IO.Path]::IsPathRooted($rel)) { continue }
            $path = [IO.Path]::GetFullPath([IO.Path]::Combine($root, $rel))
            if (-not $path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { continue }
            $info.state = 'missing'
            if ([IO.File]::Exists($path)) {
                $info.state = 'found'
                break
            }
        }
    } catch {
        # Never print localized errors, account details or raw paths.
    }
    return $info
}

function Test-CdwDesktopAlias {
    param([hashtable]$Package)
    try {
        $local = [Environment]::GetFolderPath('LocalApplicationData')
        if (-not (Test-CdwLocalDrive $local)) { return $false }
        $root = [IO.Path]::Combine($local, 'Microsoft\WindowsApps')
        $dirs = @($root)
        if ($Package.family -match '\AOpenAI\.Codex_[a-z0-9]+\z') {
            $dirs += [IO.Path]::Combine($root, $Package.family)
        }
        foreach ($dir in $dirs) {
            foreach ($name in (@('chatgpt-desktop.exe', 'codex-desktop.exe') + $Package.aliases)) {
                if ([IO.File]::Exists([IO.Path]::Combine($dir, $name))) { return $true }
            }
        }
    } catch {}
    return $false
}

function Get-CdwDesktopChecks {
    $package = Read-CdwDesktopPackage
    switch ($package.state) {
        'found' { New-CdwWindowsResult 'windows.desktop' 'ok' 'Store package registered and desktop entry file present.' $package.version }
        'missing' { New-CdwWindowsResult 'windows.desktop' 'warning' 'Registered desktop entry file is missing or inaccessible.' $package.version }
        'registered' { New-CdwWindowsResult 'windows.desktop' 'unknown' 'Store package registered. Desktop entry could not be verified.' $package.version }
        'absent' { New-CdwWindowsResult 'windows.desktop' 'unknown' 'No OpenAI.Codex Store package registered for this user.' }
        default { New-CdwWindowsResult 'windows.desktop' 'unknown' 'Store package lookup unavailable in this shell.' }
    }
    if (Test-CdwDesktopAlias $package) {
        New-CdwWindowsResult 'windows.alias' 'ok' 'A desktop app alias file is present. Launch was not tested.'
    } elseif ($package.aliases.Count) {
        New-CdwWindowsResult 'windows.alias' 'warning' 'Declared desktop alias not found. Check Windows App execution aliases.'
    } else {
        New-CdwWindowsResult 'windows.alias' 'unknown' 'No desktop alias could be confirmed for this user.'
    }
}

function Get-CdwProxyCheck {
    param([bool]$ProcessProxy, [bool]$ManualProxy, [bool]$SavedServer)
    # Different scopes can be intentional. Never infer connectivity or compare URLs.
    if ($ProcessProxy -ne $ManualProxy) {
        if ($ProcessProxy) {
            New-CdwWindowsResult 'windows.proxy' 'warning' 'Process proxy variables are set while WinINET manual proxy is off. Verify intent.'
        } else {
            New-CdwWindowsResult 'windows.proxy' 'warning' 'WinINET manual proxy is on without process proxy variables. Verify intent.'
        }
    } elseif ($ManualProxy -and -not $SavedServer) {
        New-CdwWindowsResult 'windows.proxy' 'warning' 'WinINET manual proxy is enabled without a server setting.'
    } elseif ($ManualProxy) {
        New-CdwWindowsResult 'windows.proxy' 'ok' 'Process and WinINET manual proxy settings are enabled. Endpoints were not compared.'
    } elseif ($SavedServer) {
        New-CdwWindowsResult 'windows.proxy' 'ok' 'Manual proxy is off. A saved WinINET server setting remains.'
    } else {
        New-CdwWindowsResult 'windows.proxy' 'ok' 'Process proxy variables and WinINET manual proxy are off. PAC was not checked.'
    }
}

function Get-CdwWindowsChecks {
    New-CdwWindowsResult 'windows.powershell' 'ok' 'PowerShell host version detected.' $PSVersionTable.PSVersion.ToString()
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
        foreach ($id in 'windows.os', 'windows.cli', 'windows.desktop', 'windows.alias', 'windows.proxy') {
            New-CdwWindowsResult $id 'unknown' 'This check requires Windows.'
        }
        return
    }
    New-CdwWindowsResult 'windows.os' 'ok' 'Windows kernel version detected.' ([Environment]::OSVersion.Version.ToString())
    Get-CdwCliCheck $env:PATH
    Get-CdwDesktopChecks
    $internet = $null
    try {
        $hasProxy = $false
        foreach ($name in 'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY') {
            if (-not [string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($name))) {
                $hasProxy = $true
                break
            }
        }
        $internet = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Internet Settings', $false)
        if ($null -eq $internet) { throw 'Unavailable' }
        $manual = $internet.GetValue('ProxyEnable', 0) -eq 1
        # The server value may contain credentials. Check only the value name.
        $hasServer = $internet.GetValueNames() -contains 'ProxyServer'
        Get-CdwProxyCheck $hasProxy $manual $hasServer
    } catch {
        New-CdwWindowsResult 'windows.proxy' 'unknown' 'Process and WinINET proxy settings could not be compared.'
    } finally {
        if ($null -ne $internet) { $internet.Dispose() }
    }
}
