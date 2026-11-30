$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$makeProfileScript = Join-Path $repositoryRoot 'make-profile.ps1'
$removeProfileScript = Join-Path $repositoryRoot 'remove-profile.ps1'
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

if (-not (Test-Path -LiteralPath $makeProfileScript -PathType Leaf)) {
    Write-Error "Production script not found: $makeProfileScript"
    exit 1
}
if (-not (Test-Path -LiteralPath $removeProfileScript -PathType Leaf)) {
    Write-Error "Production script not found: $removeProfileScript"
    exit 1
}

. $makeProfileScript
. $removeProfileScript

Assert-True (Get-ClaudeProfileNameValidation 'work') 'work must be valid'
Assert-True (Get-ClaudeProfileNameValidation 'work_2026') 'work_2026 must be valid'
Assert-True (Get-ClaudeProfileNameValidation 'work-2') 'work-2 must be valid'
Assert-False (Get-ClaudeProfileNameValidation 'work/test') 'work/test must be invalid'
Assert-False (Get-ClaudeProfileNameValidation 'work 2') 'work 2 must be invalid'
Assert-False (Get-ClaudeProfileNameValidation '') 'An empty profile name must be invalid'
Assert-False (Get-ClaudeProfileNameValidation "work`n") 'A trailing newline must be invalid'
Assert-False (Get-ClaudeProfileNameValidation 'CON') 'A Windows reserved device name must be invalid'

$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('claude-profile-tests-' + [guid]::NewGuid().ToString('N'))
$shortcutDirectory = Join-Path $testRoot 'Claude Profiles'
$fakeExecutable = Join-Path $testRoot 'Claude.exe'
$profileDirectory = Get-ClaudeProfileDirectory 'work'

try {
    New-Item -ItemType Directory -Force -Path $testRoot | Out-Null
    Set-Content -LiteralPath $fakeExecutable -Value 'test executable' -NoNewline

    $originalIcon = Join-Path $testRoot 'Original Claude.ico'
    Set-Content -LiteralPath $originalIcon -Value 'test icon' -NoNewline
    $shell = New-Object -ComObject WScript.Shell
    $originalLink = $shell.CreateShortcut((Join-Path $testRoot 'Claude.lnk'))
    $originalLink.TargetPath = $fakeExecutable
    $originalLink.IconLocation = "$originalIcon,0"
    $originalLink.Save()

    $shortcutPath = New-ClaudeProfileShortcut -Name 'work' -ShortcutDirectory $shortcutDirectory -ClaudeExecutable $fakeExecutable -IconSearchDirectories @($testRoot)
    $expectedShortcut = Join-Path $shortcutDirectory 'Claude (work).lnk'
    Assert-Equal $shortcutPath $expectedShortcut 'The profile shortcut must use the profile name'
    Assert-True (Test-Path -LiteralPath $expectedShortcut -PathType Leaf) 'Profile shortcut creation must create the .lnk file'

    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($expectedShortcut)
    Assert-Equal $shortcut.TargetPath $fakeExecutable 'The shortcut must target Claude directly'
    Assert-False ($shortcut.TargetPath -match 'powershell\.exe$') 'The shortcut must not launch through a PowerShell wrapper'
    Assert-Equal $shortcut.Arguments "--user-data-dir=`"$profileDirectory`"" 'The shortcut must pass the quoted profile directory'
    Assert-Equal $shortcut.IconLocation "$originalIcon,0" 'The shortcut must copy the original Claude shortcut icon'

    $replacement = New-ClaudeProfileShortcut -Name 'work' -ShortcutDirectory $shortcutDirectory -ClaudeExecutable $fakeExecutable
    Assert-Equal $replacement $expectedShortcut 'Repeated creation must replace the same shortcut'
    Assert-True (@(Get-ChildItem -LiteralPath $shortcutDirectory -Filter '*.lnk' -File).Count -eq 1) 'Repeated creation must not create duplicates'

    $profileDirectoryToRemove = Join-Path $testRoot 'Claude-accounts\work'
    New-Item -ItemType Directory -Force -Path $profileDirectoryToRemove | Out-Null
    Remove-ClaudeProfile -Name 'work' -ShortcutDirectory $shortcutDirectory -ProfileDirectory $profileDirectoryToRemove
    Assert-False (Test-Path -LiteralPath $expectedShortcut) 'Removal must delete the matching shortcut'
    Assert-False (Test-Path -LiteralPath $profileDirectoryToRemove) 'Removal must delete the matching profile directory'

    $protectedDirectory = Join-Path $testRoot 'protected'
    New-Item -ItemType Directory -Force -Path $protectedDirectory | Out-Null
    $invalidRemovalFailed = $false
    try {
        Remove-ClaudeProfile -Name 'work/test' -ShortcutDirectory $shortcutDirectory -ProfileDirectory $protectedDirectory
    }
    catch {
        $invalidRemovalFailed = $true
    }
    Assert-True $invalidRemovalFailed 'Invalid names must stop removal'
    Assert-True (Test-Path -LiteralPath $protectedDirectory -PathType Container) 'Invalid names must not delete unrelated directories'
}
finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}

if ($failures.Count -gt 0) {
    Write-Host 'FAIL:'
    $failures | ForEach-Object { Write-Host " - $_" }
    exit 1
}

Write-Host 'PASS: direct Windows profile shortcuts'
