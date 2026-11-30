$ErrorActionPreference = 'Stop'

function Get-ClaudeProfileNameValidation {
    param(
        [AllowEmptyString()]
        [AllowNull()]
        [string] $Name
    )

    if ([string]::IsNullOrEmpty($Name)) {
        return $false
    }

    if (-not [regex]::IsMatch($Name, '\A[A-Za-z0-9_-]+\z', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
        return $false
    }

    $reservedNames = @(
        'CON', 'PRN', 'AUX', 'NUL',
        'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
        'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9'
    )

    return $reservedNames -notcontains $Name.ToUpperInvariant()
}

function Get-ClaudeProfileDirectory {
    param(
        [Parameter(Mandatory)]
        [string] $Name
    )

    if (-not (Get-ClaudeProfileNameValidation $Name)) {
        throw [ArgumentException]::new("Invalid Claude profile name: $Name")
    }

    $applicationData = [Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
    return Join-Path (Join-Path $applicationData 'Claude-accounts') $Name
}

function Test-SupportedClaudeExecutableCandidate {
    param(
        [AllowEmptyString()]
        [AllowNull()]
        [string] $Candidate
    )

    if ([string]::IsNullOrWhiteSpace($Candidate)) {
        return $false
    }

    $candidateLower = $Candidate.ToLowerInvariant()
    return -not (
        $candidateLower.StartsWith('c:\program files\windowsapps\', [System.StringComparison]::Ordinal) -or
        $candidateLower.StartsWith('c:\program files (x86)\windowsapps\', [System.StringComparison]::Ordinal)
    )
}

function Resolve-ClaudeExecutable {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\claude-desktop-msstore.exe')
    )

    $appPathKeys = @(
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\claude.exe',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\claude.exe',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\claude.exe'
    )

    foreach ($key in $appPathKeys) {
        if (Test-Path -LiteralPath $key) {
            $value = (Get-Item -LiteralPath $key).GetValue('')
            if (-not [string]::IsNullOrWhiteSpace($value)) {
                $candidates += $value
            }
        }
    }

    $candidates += @(
        (Join-Path $env:LOCALAPPDATA 'Programs\claude-desktop\Claude.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Claude\Claude.exe'),
        (Join-Path $env:LOCALAPPDATA 'AnthropicClaude\Claude.exe'),
        (Join-Path $env:LOCALAPPDATA 'Claude\Claude.exe'),
        (Join-Path $env:PROGRAMFILES 'Claude\Claude.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Claude\Claude.exe')
    )

    foreach ($candidate in $candidates) {
        if ((Test-SupportedClaudeExecutableCandidate $candidate) -and
            (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return (Resolve-Path -LiteralPath $candidate).ProviderPath
        }
    }

    throw [InvalidOperationException]::new(
        'Claude Desktop executable not found. Install or update Claude Desktop, then retry.'
    )
}

function Resolve-ClaudeIconLocation {
    param(
        [Parameter(Mandatory)]
        [string] $ClaudeExecutable,

        [string[]] $IconSearchDirectories = $null
    )

    if ($null -eq $IconSearchDirectories) {
        $IconSearchDirectories = @(
            (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu'),
            (Join-Path $env:PROGRAMDATA 'Microsoft\Windows\Start Menu'),
            (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch'),
            (Join-Path $env:PUBLIC 'Desktop'),
            (Join-Path $env:USERPROFILE 'Desktop')
        )
    }

    $shell = New-Object -ComObject WScript.Shell
    foreach ($directory in $IconSearchDirectories) {
        if ([string]::IsNullOrWhiteSpace($directory) -or
            -not (Test-Path -LiteralPath $directory)) {
            continue
        }

        foreach ($lnk in Get-ChildItem -LiteralPath $directory -Recurse -File -Filter '*.lnk' -ErrorAction SilentlyContinue) {
            if ($lnk.FullName -match 'Claude Profiles') {
                continue
            }

            $original = $shell.CreateShortcut($lnk.FullName)
            $targetMatches = [string]::Equals(
                $original.TargetPath,
                $ClaudeExecutable,
                [System.StringComparison]::OrdinalIgnoreCase
            )
            $nameMatches = $lnk.Name -match '^Claude(?: Desktop)?(?:\.lnk)?$'
            $targetIsClaudeAlias = $original.TargetPath -match 'claude-desktop-msstore\.exe$'

            if (($targetMatches -or $nameMatches -or $targetIsClaudeAlias) -and
                -not [string]::IsNullOrWhiteSpace($original.IconLocation)) {
                return $original.IconLocation
            }
        }
    }

    return "$ClaudeExecutable,0"
}

function New-ClaudeProfileShortcut {
    param(
        [Parameter(Mandatory)]
        [string] $Name,

        [string] $ShortcutDirectory = $null,

        [string] $ClaudeExecutable = $null,

        [string[]] $IconSearchDirectories = $null
    )

    if (-not (Get-ClaudeProfileNameValidation $Name)) {
        throw [ArgumentException]::new("Invalid Claude profile name: $Name")
    }

    if ([string]::IsNullOrWhiteSpace($ClaudeExecutable)) {
        $ClaudeExecutable = Resolve-ClaudeExecutable
    }
    elseif (-not (Test-Path -LiteralPath $ClaudeExecutable -PathType Leaf)) {
        throw [InvalidOperationException]::new(
            'Claude Desktop executable not found. Install or update Claude Desktop, then retry.'
        )
    }
    else {
        $ClaudeExecutable = (Resolve-Path -LiteralPath $ClaudeExecutable).ProviderPath
    }

    if ([string]::IsNullOrWhiteSpace($ShortcutDirectory)) {
        $ShortcutDirectory = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Claude Profiles'
    }

    $profileDirectory = Get-ClaudeProfileDirectory $Name
    New-Item -ItemType Directory -Force -Path $profileDirectory | Out-Null
    New-Item -ItemType Directory -Force -Path $ShortcutDirectory | Out-Null

    $shortcutPath = Join-Path $ShortcutDirectory "Claude ($Name).lnk"
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = $ClaudeExecutable
    $shortcut.Arguments = "--user-data-dir=`"$profileDirectory`""
    $shortcut.WorkingDirectory = Split-Path -Parent $ClaudeExecutable
    $shortcut.IconLocation = Resolve-ClaudeIconLocation -ClaudeExecutable $ClaudeExecutable -IconSearchDirectories $IconSearchDirectories
    $shortcut.Save()

    return $shortcutPath
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($args.Count -ne 1) {
        throw 'Usage: .\make-profile.ps1 <name>'
    }

    $profileName = [string]$args[0]
    $shortcutPath = New-ClaudeProfileShortcut -Name $profileName
    Write-Host "Created: $shortcutPath"
    Write-Host "Profile: $(Get-ClaudeProfileDirectory $profileName)"
}
