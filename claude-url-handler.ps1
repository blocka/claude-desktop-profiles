$ErrorActionPreference = 'Stop'

function Get-ClaudeProfileDirectoriesFromCommandLines {
    param(
        [AllowEmptyCollection()]
        [AllowNull()]
        [string[]] $CommandLines,

        [string] $ProfilesRoot = $null
    )

    $profiles = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $profilesRootPrefix = $null
    if (-not [string]::IsNullOrWhiteSpace($ProfilesRoot)) {
        $profilesRootPrefix = $ProfilesRoot.TrimEnd('\') + '\'
    }

    foreach ($commandLine in @($CommandLines)) {
        if ([string]::IsNullOrWhiteSpace($commandLine)) {
            continue
        }

        $matches = [regex]::Matches(
            $commandLine,
            '--user-data-dir=(?:"([^"]*)"|([^\s]+))',
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )

        foreach ($match in $matches) {
            $profileDirectory = $match.Groups[1].Value
            if ([string]::IsNullOrWhiteSpace($profileDirectory)) {
                $profileDirectory = $match.Groups[2].Value
            }

            $profileDirectory = $profileDirectory.Trim('"').TrimEnd('\')
            if (-not [string]::IsNullOrWhiteSpace($profileDirectory) -and
                ($null -eq $profilesRootPrefix -or
                 $profileDirectory.StartsWith($profilesRootPrefix, [System.StringComparison]::OrdinalIgnoreCase))) {
                [void]$profiles.Add($profileDirectory)
            }
        }
    }

    return @($profiles)
}

function Get-OnlyRunningClaudeProfileDirectory {
    param(
        [AllowEmptyCollection()]
        [AllowNull()]
        [string[]] $CommandLines
    )

    $profileDirectories = @(Get-ClaudeProfileDirectoriesFromCommandLines -CommandLines $CommandLines)
    if ($profileDirectories.Count -eq 1) {
        return $profileDirectories[0]
    }

    return $null
}

function Get-RunningClaudeProfileDirectories {
    $processes = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ieq 'claude.exe' }

    $commandLines = @($processes | Select-Object -ExpandProperty CommandLine)
    $profilesRoot = Join-Path `
        ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) `
        'Claude-accounts'
    return @(Get-ClaudeProfileDirectoriesFromCommandLines `
        -CommandLines $commandLines `
        -ProfilesRoot $profilesRoot)
}

function Resolve-ClaudeExecutableForUrlHandler {
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\claude-desktop-msstore.exe'
    if (Test-Path -LiteralPath $alias -PathType Leaf) {
        return (Resolve-Path -LiteralPath $alias).ProviderPath
    }

    $appPathKeys = @(
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\claude.exe',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\claude.exe',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\claude.exe'
    )

    foreach ($key in $appPathKeys) {
        if (Test-Path -LiteralPath $key) {
            $candidate = (Get-Item -LiteralPath $key).GetValue('')
            if (-not [string]::IsNullOrWhiteSpace($candidate) -and
                (Test-Path -LiteralPath $candidate -PathType Leaf)) {
                return (Resolve-Path -LiteralPath $candidate).ProviderPath
            }
        }
    }

    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\claude-desktop\Claude.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Claude\Claude.exe'),
        (Join-Path $env:LOCALAPPDATA 'AnthropicClaude\Claude.exe'),
        (Join-Path $env:LOCALAPPDATA 'Claude\Claude.exe'),
        (Join-Path $env:PROGRAMFILES 'Claude\Claude.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Claude\Claude.exe')
    )

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).ProviderPath
        }
    }

    return $null
}

function Show-ClaudeUrlRoutingMessage {
    param(
        [Parameter(Mandatory)]
        [string] $Message
    )

    Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
    [System.Windows.Forms.MessageBox]::Show(
        $Message,
        'Claude Profile Callback',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Warning
    ) | Out-Null
}

function Invoke-ClaudeUrlHandler {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Url
    )

    $profileDirectories = @(Get-RunningClaudeProfileDirectories)
    if ($profileDirectories.Count -eq 0) {
        Show-ClaudeUrlRoutingMessage 'No Claude profile is running. Open one profile shortcut, then open the sign-in link again.'
        return
    }
    if ($profileDirectories.Count -gt 1) {
        Show-ClaudeUrlRoutingMessage 'More than one Claude profile is running. Close all but one profile, then open the sign-in link again.'
        return
    }

    $profileDirectory = $profileDirectories[0]
    $claudeExecutable = Resolve-ClaudeExecutableForUrlHandler
    if ([string]::IsNullOrWhiteSpace($claudeExecutable)) {
        Show-ClaudeUrlRoutingMessage 'Claude Desktop could not be found. Install or update Claude Desktop, then open the sign-in link again.'
        return
    }

    $argumentString = "--user-data-dir=`"$profileDirectory`" -- `"$Url`""
    Start-Process -FilePath $claudeExecutable -ArgumentList $argumentString
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($args.Count -ne 1) {
        throw 'Usage: .\claude-url-handler.ps1 "<claude:// URL>"'
    }

    Invoke-ClaudeUrlHandler -Url ([string]$args[0])
}
