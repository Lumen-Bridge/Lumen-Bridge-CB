# Builds the Windows release and the Inno Setup installer.
# Run from the project root or anywhere:
#   .\tools\build_windows_installer.ps1

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$versionLine = Select-String -Path 'pubspec.yaml' -Pattern '^version:\s*(.+)$' |
    Select-Object -First 1
if (-not $versionLine) {
    throw 'Could not read version from pubspec.yaml'
}
$version = $versionLine.Matches[0].Groups[1].Value.Trim().Split('+')[0]

# The tag may be 0.1.1-r1; Windows version info needs four numeric parts.
$numericParts = (($version -split '-')[0] -split '\.')
while ($numericParts.Count -lt 3) { $numericParts += '0' }
$numericVersion = (($numericParts[0..2] -join '.') + '.0')

$publisher = if ($env:LUMEN_BRIDGE_WINDOWS_PUBLISHER) { $env:LUMEN_BRIDGE_WINDOWS_PUBLISHER } else { $env:LMCHAT_WINDOWS_PUBLISHER }
if ($env:LMCHAT_SIGN_CERT -and [string]::IsNullOrWhiteSpace($publisher)) {
    throw 'Set LUMEN_BRIDGE_WINDOWS_PUBLISHER so the updater can pin the signing publisher.'
}

Write-Host "Lumen Bridge ${version}: building Windows release..."
$buildArgs = @('build', 'windows', '--release')
if (-not [string]::IsNullOrWhiteSpace($publisher)) {
    $buildArgs += "--dart-define=LM_CHAT_WINDOWS_PUBLISHER=$publisher"
}
flutter @buildArgs
if ($LASTEXITCODE -ne 0) {
    throw 'flutter build windows failed'
}

$candidates = @(
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
)
$iscc = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) {
    throw 'ISCC.exe not found. Install Inno Setup 6.'
}

Write-Host "Inno Setup: $iscc"
& $iscc "/DMyAppVersion=$version" "/DMyAppVersionNumeric=$numericVersion" 'installer\lm_chat.iss'
if ($LASTEXITCODE -ne 0) {
    throw 'Installer build failed'
}

$installer = "dist\lumen-bridge-setup-$version.exe"
if ($env:LMCHAT_SIGN_CERT) {
    Write-Host "Signing $installer with certificate $env:LMCHAT_SIGN_CERT..."
    & signtool sign /sha1 $env:LMCHAT_SIGN_CERT /fd SHA256 `
        /tr http://timestamp.digicert.com /td SHA256 $installer
    if ($LASTEXITCODE -ne 0) {
        throw 'signtool failed; the installer must not be published unsigned'
    }
} else {
    Write-Warning 'Installer is unsigned: it works for manual installation, but Windows auto-update requires Authenticode.'
}

Write-Host "Done: $installer"
