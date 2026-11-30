param(
    [Parameter(Mandatory = $false)]
    [switch] $Install,

    [Parameter(Mandatory = $false)]
    [switch] $Remove
)

$ErrorActionPreference = 'Stop'

function Get-RegistryDefaultValue {
    param(
        [Parameter(Mandatory)]
        [string] $Key
    )

    if (-not (Test-Path -LiteralPath $Key)) {
        return $null
    }

    return (Get-Item -LiteralPath $Key).GetValue('')
}

function Get-ClaudeUrlHandlerDestination {
    $profilesDirectory = Join-Path `
        ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) `
        'Claude-accounts'
    return Join-Path $profilesDirectory 'claude-url-handler.ps1'
}

function Get-ClaudeUrlHandlerMonitorDestination {
    $profilesDirectory = Join-Path `
        ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) `
        'Claude-accounts'
    return Join-Path $profilesDirectory 'claude-url-handler-monitor.ps1'
}

function Get-ClaudeUrlHandlerStateFile {
    $profilesDirectory = Join-Path `
        ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) `
        'Claude-accounts'
    return Join-Path $profilesDirectory 'claude-url-handler-state.json'
}

function Read-ClaudeUrlHandlerState {
    param(
        [Parameter(Mandatory)]
        [string] $StateFile
    )

    if (-not (Test-Path -LiteralPath $StateFile -PathType Leaf)) {
        return $null
    }

    try {
        return Get-Content -LiteralPath $StateFile -Raw -Encoding UTF8 |
            ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw [InvalidOperationException]::new(
            "Could not read Claude URL handler state file: $StateFile"
        )
    }
}

function Save-ClaudeUrlHandlerState {
    param(
        [Parameter(Mandatory)]
        [string] $StateFile,

        [Parameter(Mandatory)]
        [object] $State
    )

    $stateDirectory = Split-Path -Parent $StateFile
    New-Item -ItemType Directory -Force -Path $stateDirectory | Out-Null
    $State | ConvertTo-Json -Depth 5 |
        Set-Content -LiteralPath $StateFile -Encoding UTF8 -Force
}

function Get-RegistryValueExists {
    param(
        [Parameter(Mandatory)]
        [string] $Key,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Name
    )

    if (-not (Test-Path -LiteralPath $Key)) {
        return $false
    }

    $item = Get-Item -LiteralPath $Key
    if ([string]::IsNullOrEmpty($Name)) {
        return $null -ne $item.GetValue('')
    }
    return $item.GetValueNames() -contains $Name
}

function Get-RegistryValue {
    param(
        [Parameter(Mandatory)]
        [string] $Key,

        [Parameter(Mandatory)]
        [string] $Name
    )

    if (-not (Get-RegistryValueExists -Key $Key -Name $Name)) {
        return $null
    }

    return (Get-Item -LiteralPath $Key).GetValue($Name)
}

function Set-RegistryValue {
    param(
        [Parameter(Mandatory)]
        [string] $Key,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Name,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Value
    )

    if (-not (Test-Path -LiteralPath $Key)) {
        New-Item -Path $Key -Force | Out-Null
    }
    $item = Get-Item -LiteralPath $Key
    $item.OpenSubKey('', $true).SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]::String)
}

function Remove-RegistryValue {
    param(
        [Parameter(Mandatory)]
        [string] $Key,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Name
    )

    if (-not (Test-Path -LiteralPath $Key)) {
        return
    }

    $item = Get-Item -LiteralPath $Key
    if ([string]::IsNullOrEmpty($Name)) {
        if ($null -ne $item.GetValue('')) {
            $item.OpenSubKey('', $true).DeleteValue('', $false)
        }
    }
    elseif ($item.GetValueNames() -contains $Name) {
        $item.OpenSubKey('', $true).DeleteValue($Name, $false)
    }
}

function Get-ClaudeDefaultProtocolCommand {
    $registeredCommand = Get-RegistryDefaultValue 'Registry::HKEY_CLASSES_ROOT\claude\shell\open\command'
    if (-not [string]::IsNullOrWhiteSpace($registeredCommand)) {
        return $registeredCommand
    }

    $package = Get-AppxPackage -Name '*Claude*' -ErrorAction SilentlyContinue |
        Sort-Object Version -Descending |
        Select-Object -First 1
    if ($null -ne $package) {
        $claudeExecutable = Join-Path $package.InstallLocation 'app\Claude.exe'
        if (Test-Path -LiteralPath $claudeExecutable -PathType Leaf) {
            return "`"$claudeExecutable`" -- `"%1`""
        }
    }

    return $null
}

function Test-ClaudeUrlMonitorProcessRunning {
    param(
        [AllowEmptyString()]
        [AllowNull()]
        [string] $ProcessId,

        [AllowEmptyString()]
        [AllowNull()]
        [string] $MonitorScriptDestination
    )

    if ([string]::IsNullOrWhiteSpace($ProcessId) -or
        -not ($ProcessId -match '^[0-9]+$')) {
        return $false
    }

    $process = Get-CimInstance Win32_Process `
        -Filter ("ProcessId = " + $ProcessId) `
        -ErrorAction SilentlyContinue
    if ($null -eq $process) {
        return $false
    }

    if ([string]::IsNullOrWhiteSpace($MonitorScriptDestination)) {
        return $true
    }

    return $process.CommandLine -match [regex]::Escape($MonitorScriptDestination)
}

function Install-ClaudeUrlHandler {
    param(
        [string] $ProtocolKey = 'HKCU:\Software\Classes\claude',
        [string] $StateFile = $null,
        [string] $HandlerScriptSource = $null,
        [string] $HandlerScriptDestination = $null,
        [string] $MonitorScriptSource = $null,
        [string] $MonitorScriptDestination = $null,
        [bool] $StartMonitor = $true
    )

    if ([string]::IsNullOrWhiteSpace($HandlerScriptSource)) {
        $HandlerScriptSource = Join-Path $PSScriptRoot 'claude-url-handler.ps1'
    }
    if (-not (Test-Path -LiteralPath $HandlerScriptSource -PathType Leaf)) {
        throw [InvalidOperationException]::new("Claude URL handler script not found: $HandlerScriptSource")
    }

    if ([string]::IsNullOrWhiteSpace($HandlerScriptDestination)) {
        $HandlerScriptDestination = Get-ClaudeUrlHandlerDestination
    }
    if ([string]::IsNullOrWhiteSpace($MonitorScriptSource)) {
        $MonitorScriptSource = Join-Path $PSScriptRoot 'claude-url-handler-monitor.ps1'
    }
    if (-not (Test-Path -LiteralPath $MonitorScriptSource -PathType Leaf)) {
        throw [InvalidOperationException]::new("Claude URL callback monitor script not found: $MonitorScriptSource")
    }
    if ([string]::IsNullOrWhiteSpace($MonitorScriptDestination)) {
        $MonitorScriptDestination = Get-ClaudeUrlHandlerMonitorDestination
    }
    if ([string]::IsNullOrWhiteSpace($StateFile)) {
        $StateFile = Get-ClaudeUrlHandlerStateFile
    }

    $handlerDirectory = Split-Path -Parent $HandlerScriptDestination
    New-Item -ItemType Directory -Force -Path $handlerDirectory | Out-Null
    Copy-Item -LiteralPath $HandlerScriptSource -Destination $HandlerScriptDestination -Force
    Copy-Item -LiteralPath $MonitorScriptSource -Destination $MonitorScriptDestination -Force

    if (-not (Test-Path -LiteralPath $ProtocolKey)) {
        New-Item -Path $ProtocolKey -Force | Out-Null
    }
    $commandKey = $ProtocolKey + '\shell\open\command'
    if (-not (Test-Path -LiteralPath $commandKey)) {
        New-Item -Path $commandKey -Force | Out-Null
    }

    $currentCommand = Get-RegistryDefaultValue $commandKey
    $protocolDefaultExists = Get-RegistryValueExists -Key $ProtocolKey -Name ''
    $protocolDefault = Get-RegistryDefaultValue $ProtocolKey
    $urlProtocolExists = Get-RegistryValueExists -Key $ProtocolKey -Name 'URL Protocol'
    $urlProtocolValue = Get-RegistryValue -Key $ProtocolKey -Name 'URL Protocol'

    $state = Read-ClaudeUrlHandlerState -StateFile $StateFile
    $legacyStateKey = 'HKCU:\Software\ClaudeDesktopProfiles\UrlHandler'

    if ($null -eq $state) {
        $savedCommand = $null
        $legacyState = $null
        if (Test-Path -LiteralPath $legacyStateKey) {
            $legacyState = Get-ItemProperty -LiteralPath $legacyStateKey -ErrorAction SilentlyContinue
            $savedCommand = $legacyState.OriginalCommand
        }

        $currentCommandIsHandler = $currentCommand -match 'claude-url-handler\.ps1'
        if ([string]::IsNullOrWhiteSpace($savedCommand) -and -not $currentCommandIsHandler) {
            $savedCommand = $currentCommand
        }
        elseif ([string]::IsNullOrWhiteSpace($savedCommand) -and $currentCommandIsHandler) {
            $savedCommand = Get-ClaudeDefaultProtocolCommand
        }
        if ([string]::IsNullOrWhiteSpace($savedCommand)) {
            $savedCommand = Get-ClaudeDefaultProtocolCommand
        }

        $state = [PSCustomObject]@{
            OriginalCommand = [string]$savedCommand
            OriginalProtocolDefaultExists = [bool]$protocolDefaultExists
            OriginalProtocolDefault = [string]$protocolDefault
            OriginalUrlProtocolExists = [bool]$urlProtocolExists
            OriginalUrlProtocol = [string]$urlProtocolValue
            HandlerScriptDestination = [string]$HandlerScriptDestination
            MonitorScriptDestination = [string]$MonitorScriptDestination
            MonitorProcessId = $null
        }

        if ($null -ne $legacyState) {
            if (-not [string]::IsNullOrWhiteSpace($legacyState.OriginalCommand)) {
                $state.OriginalCommand = [string]$legacyState.OriginalCommand
            }
            $state.OriginalProtocolDefaultExists = [bool]([string]$legacyState.OriginalProtocolDefaultExists -eq 'True')
            $state.OriginalProtocolDefault = [string]$legacyState.OriginalProtocolDefault
            $state.OriginalUrlProtocolExists = [bool]([string]$legacyState.OriginalUrlProtocolExists -eq 'True')
            $state.OriginalUrlProtocol = [string]$legacyState.OriginalUrlProtocol
        }
    }
    else {
        $state.HandlerScriptDestination = [string]$HandlerScriptDestination
        $state.MonitorScriptDestination = [string]$MonitorScriptDestination
    }

    Save-ClaudeUrlHandlerState -StateFile $StateFile -State $state

    $powershellExecutable = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $handlerCommand = "`"$powershellExecutable`" -NoLogo -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$HandlerScriptDestination`" `"%1`""

    Set-RegistryValue -Key $ProtocolKey -Name 'URL Protocol' -Value ''
    Set-RegistryValue -Key $commandKey -Name '' -Value $handlerCommand

    if ($StartMonitor) {
        $savedMonitorProcessId = $state.MonitorProcessId
        $monitorProcessRunning = Test-ClaudeUrlMonitorProcessRunning `
            -ProcessId $savedMonitorProcessId `
            -MonitorScriptDestination $MonitorScriptDestination

        if (-not $monitorProcessRunning) {
            $monitorArguments = "-NoLogo -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$MonitorScriptDestination`""
            $monitorProcess = Start-Process `
                -FilePath $powershellExecutable `
                -ArgumentList $monitorArguments `
                -WindowStyle Hidden `
                -PassThru
            $state.MonitorProcessId = [int]$monitorProcess.Id
            Save-ClaudeUrlHandlerState -StateFile $StateFile -State $state
        }
    }

    if (Test-Path -LiteralPath $legacyStateKey) {
        Remove-Item -LiteralPath $legacyStateKey -Recurse -Force
    }
    Remove-RegistryValue `
        -Key 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' `
        -Name 'ClaudeProfileUrlMonitor'

    Write-Host "Installed: $ProtocolKey"
    Write-Host "Callback handler: $HandlerScriptDestination"
    Write-Host "Callback monitor: $MonitorScriptDestination"
}

function Remove-ClaudeUrlHandler {
    param(
        [string] $ProtocolKey = 'HKCU:\Software\Classes\claude',
        [string] $StateFile = $null,
        [string] $HandlerScriptDestination = $null,
        [string] $MonitorScriptDestination = $null
    )

    $commandKey = $ProtocolKey + '\shell\open\command'

    if ([string]::IsNullOrWhiteSpace($StateFile)) {
        $StateFile = Get-ClaudeUrlHandlerStateFile
    }

    $state = Read-ClaudeUrlHandlerState -StateFile $StateFile
    if ($null -eq $state) {
        $legacyStateKey = 'HKCU:\Software\ClaudeDesktopProfiles\UrlHandler'
        if (Test-Path -LiteralPath $legacyStateKey) {
            $state = Get-ItemProperty -LiteralPath $legacyStateKey -ErrorAction SilentlyContinue
        }
    }

    if ([string]::IsNullOrWhiteSpace($HandlerScriptDestination) -and
        $null -ne $state -and
        -not [string]::IsNullOrWhiteSpace($state.HandlerScriptDestination)) {
        $HandlerScriptDestination = [string]$state.HandlerScriptDestination
    }
    if ([string]::IsNullOrWhiteSpace($HandlerScriptDestination)) {
        $HandlerScriptDestination = Get-ClaudeUrlHandlerDestination
    }

    if ([string]::IsNullOrWhiteSpace($MonitorScriptDestination) -and
        $null -ne $state -and
        -not [string]::IsNullOrWhiteSpace($state.MonitorScriptDestination)) {
        $MonitorScriptDestination = [string]$state.MonitorScriptDestination
    }
    if ([string]::IsNullOrWhiteSpace($MonitorScriptDestination)) {
        $MonitorScriptDestination = Get-ClaudeUrlHandlerMonitorDestination
    }

    $monitorProcessId = $null
    if ($null -ne $state) {
        $monitorProcessId = $state.MonitorProcessId
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$monitorProcessId) -and
        (Test-ClaudeUrlMonitorProcessRunning `
            -ProcessId ([string]$monitorProcessId) `
            -MonitorScriptDestination $MonitorScriptDestination)) {
        Stop-Process -Id ([int]$monitorProcessId) -Force -ErrorAction SilentlyContinue
    }

    $originalCommand = $null
    if ($null -ne $state) {
        $originalCommand = $state.OriginalCommand
    }

    if ([string]::IsNullOrWhiteSpace($originalCommand)) {
        $originalCommand = Get-ClaudeDefaultProtocolCommand
    }

    if (-not [string]::IsNullOrWhiteSpace($originalCommand)) {
        Set-RegistryValue -Key $commandKey -Name '' -Value $originalCommand
    }
    else {
        if (Test-Path -LiteralPath $commandKey) {
            Remove-Item -LiteralPath $commandKey -Recurse -Force
        }
    }

    if ($null -ne $state) {
        $protocolDefaultExists = [bool]$state.OriginalProtocolDefaultExists
        $protocolDefault = [string]$state.OriginalProtocolDefault
        $urlProtocolExists = [bool]$state.OriginalUrlProtocolExists
        $urlProtocolValue = [string]$state.OriginalUrlProtocol

        if ($protocolDefaultExists) {
            Set-RegistryValue -Key $ProtocolKey -Name '' -Value ([string]$protocolDefault)
        }
        else {
            Remove-RegistryValue -Key $ProtocolKey -Name ''
        }

        if ($urlProtocolExists) {
            Set-RegistryValue -Key $ProtocolKey -Name 'URL Protocol' -Value ([string]$urlProtocolValue)
        }
        else {
            Remove-RegistryValue -Key $ProtocolKey -Name 'URL Protocol'
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($HandlerScriptDestination) -and
        (Test-Path -LiteralPath $HandlerScriptDestination -PathType Leaf)) {
        Remove-Item -LiteralPath $HandlerScriptDestination -Force
    }

    if (-not [string]::IsNullOrWhiteSpace($MonitorScriptDestination) -and
        (Test-Path -LiteralPath $MonitorScriptDestination -PathType Leaf)) {
        Remove-Item -LiteralPath $MonitorScriptDestination -Force
    }

    if (Test-Path -LiteralPath $StateFile -PathType Leaf) {
        Remove-Item -LiteralPath $StateFile -Force
    }

    $legacyStateKey = 'HKCU:\Software\ClaudeDesktopProfiles\UrlHandler'
    if (Test-Path -LiteralPath $legacyStateKey) {
        Remove-Item -LiteralPath $legacyStateKey -Recurse -Force
    }

    Remove-RegistryValue `
        -Key 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' `
        -Name 'ClaudeProfileUrlMonitor'

    Write-Host "Removed: $ProtocolKey"
}

if ($MyInvocation.InvocationName -ne '.') {
    $actionCount = @($Install, $Remove) | Where-Object { $_ } | Measure-Object
    if ($actionCount.Count -gt 1) {
        throw 'Use only one of -Install or -Remove.'
    }
    if ($Remove) {
        Remove-ClaudeUrlHandler
    }
    else {
        Install-ClaudeUrlHandler
    }
}
