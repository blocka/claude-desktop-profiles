$ErrorActionPreference = 'Stop'

$makeProfileScript = Join-Path $PSScriptRoot 'make-profile.ps1'
if (Test-Path -LiteralPath $makeProfileScript -PathType Leaf) {
    . $makeProfileScript
}
else {
    throw "Claude profile helper script not found: $makeProfileScript"
}

function Remove-ClaudeProfile {
    param(
        [Parameter(Mandatory)]
        [string] $Name,

        [string] $ShortcutDirectory = $null,

        [string] $ProfileDirectory = $null
    )

    if (-not (Get-ClaudeProfileNameValidation $Name)) {
        throw [ArgumentException]::new("Invalid Claude profile name: $Name")
    }

    if ([string]::IsNullOrWhiteSpace($ShortcutDirectory)) {
        $ShortcutDirectory = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Claude Profiles'
    }

    if ([string]::IsNullOrWhiteSpace($ProfileDirectory)) {
        $ProfileDirectory = Get-ClaudeProfileDirectory $Name
    }

    $shortcutPath = Join-Path $ShortcutDirectory "Claude ($Name).lnk"
    if (Test-Path -LiteralPath $shortcutPath -PathType Leaf) {
        Remove-Item -LiteralPath $shortcutPath -Force
    }

    if (Test-Path -LiteralPath $ProfileDirectory) {
        Remove-Item -LiteralPath $ProfileDirectory -Recurse -Force
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($args.Count -ne 1) {
        throw 'Usage: .\remove-profile.ps1 <name>'
    }

    $profileName = [string]$args[0]
    if (-not (Get-ClaudeProfileNameValidation $profileName)) {
        throw [ArgumentException]::new("Invalid Claude profile name: $profileName")
    }

    Remove-ClaudeProfile -Name $profileName
    Write-Host "Removed: $profileName"
}
