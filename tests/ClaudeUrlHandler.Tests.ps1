$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$configureScript = Join-Path $repositoryRoot 'configure-claude-url-handler.ps1'
$handlerScript = Join-Path $repositoryRoot 'claude-url-handler.ps1'
$monitorScript = Join-Path $repositoryRoot 'claude-url-handler-monitor.ps1'
$failures = @()

function Assert-True {
    param(
        [Parameter(Mandatory)]
        [bool] $Actual,
        [Parameter(Mandatory)]
        [string] $Message
    )

    if (-not $Actual) {
        $script:failures += $Message
    }
}

function Assert-False {
    param(
        [Parameter(Mandatory)]
        [bool] $Actual,
        [Parameter(Mandatory)]
        [string] $Message
    )

    if ($Actual) {
        $script:failures += $Message
    }
}

function Assert-Equal {
    param(
        [AllowEmptyString()]
        [AllowNull()]
        [string] $Actual,
        [AllowEmptyString()]
        [AllowNull()]
        [string] $Expected,
        [Parameter(Mandatory)]
        [string] $Message
    )

    if (-not [string]::Equals($Actual, $Expected, [System.StringComparison]::Ordinal)) {
        $script:failures += "$Message. Expected: [$Expected]. Actual: [$Actual]."
    }
}

if (-not (Test-Path -LiteralPath $configureScript -PathType Leaf)) {
    Write-Error "Production script not found: $configureScript"
    exit 1
}
if (-not (Test-Path -LiteralPath $handlerScript -PathType Leaf)) {
    Write-Error "Production script not found: $handlerScript"
    exit 1
}
if (-not (Test-Path -LiteralPath $monitorScript -PathType Leaf)) {
    Write-Error "Production script not found: $monitorScript"
    exit 1
}

. $configureScript
. $handlerScript
. $monitorScript

$applicationData = [Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
$expectedHandlerDestination = Join-Path (Join-Path $applicationData 'Claude-accounts') 'claude-url-handler.ps1'
Assert-Equal (Get-ClaudeUrlHandlerDestination) $expectedHandlerDestination 'The URL handler must live in the existing Claude-accounts directory'
$expectedMonitorDestination = Join-Path (Join-Path $applicationData 'Claude-accounts') 'claude-url-handler-monitor.ps1'
Assert-Equal (Get-ClaudeUrlHandlerMonitorDestination) $expectedMonitorDestination 'The URL callback monitor must live in the existing Claude-accounts directory'
$expectedStateFile = Join-Path (Join-Path $applicationData 'Claude-accounts') 'claude-url-handler-state.json'
Assert-Equal (Get-ClaudeUrlHandlerStateFile) $expectedStateFile 'Reversible protocol state must live in the Claude-accounts directory'

$callbackUrl = Get-ClaudeCallbackUrlFromCommandLine '"C:\Program Files\WindowsApps\Claude.exe" -- "claude://claude.ai/sso-callback?code=abc&state=xyz"'
Assert-Equal $callbackUrl 'claude://claude.ai/sso-callback?code=abc&state=xyz' 'The monitor must extract the callback URL from a normal Claude process'

$workProfile = 'C:\Users\Test\AppData\Roaming\Claude-accounts\work'
$personalProfile = 'C:\Users\Test\AppData\Roaming\Claude-accounts\personal'

$oneProfileDirectories = @(Get-ClaudeProfileDirectoriesFromCommandLines @(
    ('"Claude.exe" --user-data-dir="' + $workProfile + '"'),
    ('"Claude.exe" --type=gpu --user-data-dir="' + $workProfile + '"')
))
Assert-True ($oneProfileDirectories.Count -eq 1) 'Duplicate helper processes must collapse to one profile'
Assert-Equal $oneProfileDirectories[0] $workProfile 'The only running profile must be returned'

$twoProfileDirectories = Get-ClaudeProfileDirectoriesFromCommandLines @(
    ('"Claude.exe" --user-data-dir="' + $workProfile + '"'),
    ('"Claude.exe" --user-data-dir="' + $personalProfile + '"')
)
Assert-True ($twoProfileDirectories.Count -eq 2) 'Two profile directories must remain distinct'

$monitorProfilesRoot = Join-Path $applicationData 'Claude-accounts'
$monitorProfileDirectories = @(Get-ClaudeProfileDirectoriesFromMonitorCommandLines @(
    ('"Claude.exe" --user-data-dir="' + (Join-Path $applicationData 'Claude') + '"'),
    ('"Claude.exe" --user-data-dir="' + (Join-Path $monitorProfilesRoot 'OU') + '"')
))
Assert-True ($monitorProfileDirectories.Count -eq 1) 'Monitor routing must ignore the normal Claude profile directory'
Assert-Equal $monitorProfileDirectories[0] (Join-Path $monitorProfilesRoot 'OU') 'Monitor routing must select only the profile under Claude-accounts'

$filteredProfileDirectories = @(Get-ClaudeProfileDirectoriesFromCommandLines `
    -CommandLines @(
        ('"Claude.exe" --user-data-dir="' + (Join-Path $applicationData 'Claude') + '"'),
        ('"Claude.exe" --user-data-dir="' + (Join-Path $monitorProfilesRoot 'OU') + '"')
    ) `
    -ProfilesRoot $monitorProfilesRoot)
Assert-True ($filteredProfileDirectories.Count -eq 1) 'Protocol handler routing must ignore the normal Claude profile directory'
Assert-Equal $filteredProfileDirectories[0] (Join-Path $monitorProfilesRoot 'OU') 'Protocol handler routing must select only Claude-accounts'

$onlyProfile = Get-OnlyRunningClaudeProfileDirectory @(
    ('"Claude.exe" --user-data-dir="' + $workProfile + '"'),
    ('"Claude.exe" --type=gpu --user-data-dir="' + $workProfile + '"')
)
Assert-Equal $onlyProfile $workProfile 'Exactly one running profile must be selected'

$noProfile = Get-OnlyRunningClaudeProfileDirectory @()
Assert-False ($null -ne $noProfile) 'Zero running profiles must not produce a routing target'

$twoProfiles = Get-OnlyRunningClaudeProfileDirectory @(
    ('"Claude.exe" --user-data-dir="' + $workProfile + '"'),
    ('"Claude.exe" --user-data-dir="' + $personalProfile + '"')
)
Assert-False ($null -ne $twoProfiles) 'Multiple running profiles must not produce an ambiguous routing target'

$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('claude-url-handler-tests-' + [guid]::NewGuid().ToString('N'))
$sourceHandler = Join-Path $testRoot 'source-handler.ps1'
$destinationHandler = Join-Path $testRoot 'installed-handler.ps1'
$sourceMonitor = Join-Path $testRoot 'source-monitor.ps1'
$destinationMonitor = Join-Path $testRoot 'installed-monitor.ps1'
$stateFile = Join-Path $testRoot 'claude-url-handler-state.json'
$protocolKey = 'HKCU:\Software\ClaudeDesktopProfiles\Tests\' + [guid]::NewGuid().ToString('N') + '\claude'
$commandKey = $protocolKey + '\shell\open\command'
$originalCommand = '"C:\Original Claude\Claude.exe" -- "%1"'
$originalProtocolDefault = 'URL:claude'

try {
    New-Item -ItemType Directory -Force -Path $testRoot | Out-Null
    Set-Content -LiteralPath $sourceHandler -Value 'param([string] $Url)' -NoNewline
    Set-Content -LiteralPath $sourceMonitor -Value '$ErrorActionPreference = "Stop"' -NoNewline

    New-Item -Path $protocolKey -Force | Out-Null
    $protocolItem = Get-Item -LiteralPath $protocolKey
    $protocolItem.OpenSubKey('', $true).SetValue('', $originalProtocolDefault, [Microsoft.Win32.RegistryValueKind]::String)
    $protocolItem.OpenSubKey('', $true).SetValue('URL Protocol', 'stored-value', [Microsoft.Win32.RegistryValueKind]::String)

    New-Item -Path $commandKey -Force | Out-Null
    $commandItem = Get-Item -LiteralPath $commandKey
    $commandItem.OpenSubKey('', $true).SetValue('', $originalCommand, [Microsoft.Win32.RegistryValueKind]::String)

    Install-ClaudeUrlHandler `
        -ProtocolKey $protocolKey `
        -StateFile $stateFile `
        -HandlerScriptSource $sourceHandler `
        -HandlerScriptDestination $destinationHandler `
        -MonitorScriptSource $sourceMonitor `
        -MonitorScriptDestination $destinationMonitor `
        -StartMonitor:$false

    Assert-True (Test-Path -LiteralPath $destinationHandler -PathType Leaf) 'Install must copy the callback handler'
    Assert-True (Test-Path -LiteralPath $destinationMonitor -PathType Leaf) 'Install must copy the callback monitor'
    Assert-True (Test-Path -LiteralPath $stateFile -PathType Leaf) 'Install must write reversible state to the Claude-accounts state file'
    $savedState = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json
    Assert-Equal $savedState.OriginalCommand $originalCommand 'Install must save the original protocol command in the state file'
    Assert-True ([bool]$savedState.OriginalProtocolDefaultExists) 'Install must save whether the original protocol default exists'
    Assert-Equal $savedState.OriginalProtocolDefault $originalProtocolDefault 'Install must save the original protocol default in the state file'
    Assert-True ([bool]$savedState.OriginalUrlProtocolExists) 'Install must save whether the original URL Protocol value exists'
    Assert-Equal $savedState.OriginalUrlProtocol 'stored-value' 'Install must save the original URL Protocol value'
    Assert-False (Get-RegistryValueExists -Key 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'ClaudeProfileUrlMonitor') 'Install must not add a Windows startup entry'

    $installedCommand = (Get-Item -LiteralPath $commandKey).GetValue('')
    Assert-True ($installedCommand -like "*$destinationHandler*") 'The protocol command must execute the installed handler'
    Assert-True ($installedCommand -like '*"%1"*') 'The protocol command must forward the callback URL'

    $savedOriginal = $savedState.OriginalCommand
    Assert-Equal $savedOriginal $originalCommand 'Install must save the original protocol command'

    Install-ClaudeUrlHandler `
        -ProtocolKey $protocolKey `
        -StateFile $stateFile `
        -HandlerScriptSource $sourceHandler `
        -HandlerScriptDestination $destinationHandler `
        -MonitorScriptSource $sourceMonitor `
        -MonitorScriptDestination $destinationMonitor `
        -StartMonitor:$false

    $savedOriginalAfterSecondInstall = (Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json).OriginalCommand
    Assert-Equal $savedOriginalAfterSecondInstall $originalCommand 'Repeated install must preserve the original command'

    Remove-ClaudeUrlHandler `
        -ProtocolKey $protocolKey `
        -StateFile $stateFile `
        -HandlerScriptDestination $destinationHandler `
        -MonitorScriptDestination $destinationMonitor

    $revertedCommand = (Get-Item -LiteralPath $commandKey).GetValue('')
    Assert-Equal $revertedCommand $originalCommand 'Remove must restore the exact original protocol command'
    Assert-False (Test-Path -LiteralPath $destinationHandler -PathType Leaf) 'Remove must remove the copied handler'
    Assert-False (Test-Path -LiteralPath $destinationMonitor -PathType Leaf) 'Remove must remove the copied monitor'
    Assert-False (Test-Path -LiteralPath $stateFile -PathType Leaf) 'Remove must remove the state file'
    Assert-False (Get-RegistryValueExists -Key 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'ClaudeProfileUrlMonitor') 'Remove must not leave a Windows startup entry'

    $revertedUrlProtocol = (Get-Item -LiteralPath $protocolKey).GetValue('URL Protocol')
    Assert-Equal $revertedUrlProtocol 'stored-value' 'Remove must restore the original URL Protocol value'
    $revertedProtocolDefault = (Get-Item -LiteralPath $protocolKey).GetValue('')
    Assert-Equal $revertedProtocolDefault $originalProtocolDefault 'Remove must restore the original protocol default'
}
finally {
    if (Test-Path -LiteralPath $stateFile) {
        Remove-Item -LiteralPath $stateFile -Force
    }
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
    $testProtocolParent = Split-Path -Parent $protocolKey
    if (Test-Path -LiteralPath $testProtocolParent) {
        Remove-Item -LiteralPath $testProtocolParent -Recurse -Force
    }
}

if ($failures.Count -gt 0) {
    Write-Host 'FAIL:'
    $failures | ForEach-Object { Write-Host " - $_" }
    exit 1
}

Write-Host 'PASS: Claude URL callback routing install and remove'
