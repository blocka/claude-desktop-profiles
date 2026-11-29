$ErrorActionPreference = 'Stop'

function Get-ClaudeCallbackUrlFromCommandLine {
    param(
        [AllowEmptyString()]
        [AllowNull()]
        [string] $CommandLine
    )

    if ([string]::IsNullOrWhiteSpace($CommandLine)) {
        return $null
    }

    $quotedMatch = [regex]::Match(
        $CommandLine,
        '(?i)"(claude://[^"]+)"',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    )
    if ($quotedMatch.Success) {
        return $quotedMatch.Groups[1].Value
    }

    $plainMatch = [regex]::Match(
        $CommandLine,
        '(?i)claude://[^\s"]+',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    )
    if ($plainMatch.Success) {
        return $plainMatch.Value.TrimEnd('"')
    }

    return $null
}

function Get-ClaudeProfileDirectoriesFromMonitorCommandLines {
    param(
        [AllowEmptyCollection()]
        [AllowNull()]
        [string[]] $CommandLines
    )

    $profiles = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $profilesRoot = Join-Path `
        ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) `
        'Claude-accounts'
    $profilesRootPrefix = $profilesRoot.TrimEnd('\') + '\'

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
                $profileDirectory.StartsWith($profilesRootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                [void]$profiles.Add($profileDirectory)
            }
        }
    }

    return @($profiles)
}

function Resolve-ClaudeExecutableForMonitor {
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\claude-desktop-msstore.exe'
    if (Test-Path -LiteralPath $alias -PathType Leaf) {
        return (Resolve-Path -LiteralPath $alias).ProviderPath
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

function Show-ClaudeUrlMonitorMessage {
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

function Invoke-ClaudeCallbackRelayOnce {
    $processes = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ieq 'claude.exe' }

    $profileCommandLines = @(
        $processes |
            Where-Object { $_.CommandLine -match '--user-data-dir=' } |
            Select-Object -ExpandProperty CommandLine
    )
    $profileDirectories = @(Get-ClaudeProfileDirectoriesFromMonitorCommandLines -CommandLines $profileCommandLines)
    if ($profileDirectories.Count -ne 1) {
        $callbackProcesses = @(
            $processes |
                Where-Object {
                    $_.CommandLine -notmatch '--user-data-dir=' -and
                    $_.CommandLine -match '(?i)claude://'
                }
        )

        if ($callbackProcesses.Count -gt 0) {
            foreach ($callbackProcess in $callbackProcesses) {
                Stop-Process -Id $callbackProcess.ProcessId -Force -ErrorAction SilentlyContinue
            }

            if ($profileDirectories.Count -eq 0) {
                Show-ClaudeUrlMonitorMessage 'No Claude profile is running. Open one profile shortcut, then open the sign-in link again.'
            }
            elseif ($profileDirectories.Count -gt 1) {
                Show-ClaudeUrlMonitorMessage 'More than one Claude profile is running. Close all but one profile, then open the sign-in link again.'
            }
        }
        return $false
    }

    $callbackProcesses = @(
        $processes |
            Where-Object {
                $_.CommandLine -notmatch '--user-data-dir=' -and
                $_.CommandLine -match '(?i)claude://'
            }
    )
    if ($callbackProcesses.Count -eq 0) {
        return $false
    }

    $callbackUrl = Get-ClaudeCallbackUrlFromCommandLine $callbackProcesses[0].CommandLine
    if ([string]::IsNullOrWhiteSpace($callbackUrl)) {
        return $false
    }

    $claudeExecutable = Resolve-ClaudeExecutableForMonitor
    if ([string]::IsNullOrWhiteSpace($claudeExecutable)) {
        return $false
    }

    $profileDirectory = $profileDirectories[0]
    $normalProcesses = @(
        Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Name -ieq 'claude.exe' -and
                $_.CommandLine -notmatch '--user-data-dir='
            }
    )

    foreach ($normalProcess in $normalProcesses) {
        Stop-Process -Id $normalProcess.ProcessId -Force -ErrorAction SilentlyContinue
    }

    $argumentString = "--user-data-dir=`"$profileDirectory`" -- `"$callbackUrl`""
    Start-Process -FilePath $claudeExecutable -ArgumentList $argumentString
    return $true
}

if ($MyInvocation.InvocationName -ne '.') {
    $mutex = [System.Threading.Mutex]::new($false, 'Local\ClaudeDesktopProfiles.UrlCallbackMonitor')
    $acquired = $false

    try {
        $acquired = $mutex.WaitOne(0, $false)
        if (-not $acquired) {
            exit
        }

        while ($true) {
            [void](Invoke-ClaudeCallbackRelayOnce)
            Start-Sleep -Milliseconds 500
        }
    }
    finally {
        if ($acquired) {
            $mutex.ReleaseMutex()
        }
        $mutex.Dispose()
    }
}
