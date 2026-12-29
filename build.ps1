<#
.SYNOPSIS
Builds, deploys and packages VR Media Player.

.DESCRIPTION
With no parameters, builds a debug export for the host platform under
build/<platform>/debug/. Packages and device deployments are opt-in.

.PARAMETER Platform
Target platform:
  windows      Windows x86_64 desktop build
  linux        Linux x86_64 desktop build
  macos        macOS universal desktop build (best on macOS)
  android      Regular Android APK (alias: cardboard; flat phone/Cardboard-viewer app)
  quest        Meta Quest 3 / 3S OpenXR APK
  pico         Pico OpenXR APK (existing preset)
  steamframe   Steam Frame Linux ARM64 build
  web          Web/WASM static site (alias: wasm)
Defaults to the host platform.

.PARAMETER Clean
Remove build outputs and generated caches before building.

.PARAMETER Release
Build an optimized release export instead of a debug build.

.PARAMETER Deploy
Deploy to a connected device (adb install for android, quest and pico).
Not applicable to the other platforms; those print a skip message.

.PARAMETER Package
Create the platform installer/package in build/artifacts/.

.EXAMPLE
.\build.ps1
Build the debug export for the host platform.

.EXAMPLE
.\build.ps1 -Platform quest -Clean -Release -Deploy -Package
Clean, build a release Quest APK, install it on the connected headset, and
copy the versioned APK into build/artifacts/.

.NOTES
Set the GODOT_BIN environment variable to choose the Godot 4.8 editor binary.
Set ANDROID_SERIAL to pick a device when several are connected over adb.
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Platform = '',

    [switch]$Clean,

    [switch]$Release,

    [switch]$Deploy,

    [switch]$Package
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location -LiteralPath $Root

$GodotVersion = '4.8'
$TemplatesVersion = '4.8.stable'
$VendorsVersion = '5.2.1-stable'
$VendorsUrl = "https://github.com/GodotVR/godot_openxr_vendors/releases/download/$VendorsVersion/godotopenxrvendorsaddon.zip"
$VendorsSha256 = 'feeac18cae3274b007607ddd032bdf4aaf3f1f60cba13619b7d7e02019dee2f8'
$BuildDir = Join-Path $Root 'build'
$ArtifactDir = Join-Path $BuildDir 'artifacts'

$Mode = if ($Release) { 'release' } else { 'debug' }
$DebugSuffix = if ($Release) { '' } else { '-debug' }

$script:Godot = $null
$script:Version = 'dev'
$script:BuiltOutputs = @()
$script:BuiltArtifacts = @()

function Write-Step([string]$Message) { Write-Host "==> $Message" }
function Write-Warn([string]$Message) { Write-Warning $Message }

function Invoke-Native {
    # Runs a native command without letting stderr abort the script (PS 5.1).
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments = @()
    )
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $FilePath @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previous
    }
    return [pscustomobject]@{
        ExitCode = $code
        Output   = @($output | ForEach-Object { "$_" })
    }
}

function Get-HostPlatformName {
    if ($env:OS -eq 'Windows_NT' -or $IsWindows) { return 'windows' }
    if ($IsMacOS) { return 'macos' }
    return 'linux'
}

function Resolve-PlatformName([string]$Name) {
    $n = $Name.Trim().ToLowerInvariant()
    switch -Regex ($n) {
        '^(web|wasm)$' { return 'web' }
        '^(android|cardboard)$' { return 'android' }
        '^(quest|quest3|quest3s|quest-3|quest-3s|quest 3|quest 3s)$' { return 'quest' }
        '^pico$' { return 'pico' }
        '^(steamframe|steam-frame|steam_frame|steam frame|linux-arm|linux-arm64)$' { return 'steamframe' }
        '^(windows|win)$' { return 'windows' }
        '^linux$' { return 'linux' }
        '^(macos|mac|osx)$' { return 'macos' }
        default {
            throw "invalid platform: $Name (expected windows, linux, macos, android/cardboard, quest, pico, steamframe or web/wasm)"
        }
    }
}

$Platform = Resolve-PlatformName $(if ($Platform) { $Platform } else { Get-HostPlatformName })

# ---------------------------------------------------------------------------
# Godot binary, version and export templates
# ---------------------------------------------------------------------------
function Find-Godot {
    $candidates = @()
    if ($env:GODOT_BIN) {
        if (Test-Path -LiteralPath $env:GODOT_BIN -PathType Leaf) {
            $candidates += (Resolve-Path -LiteralPath $env:GODOT_BIN).Path
        } else {
            $cmd = Get-Command $env:GODOT_BIN -ErrorAction SilentlyContinue
            if ($cmd) { $candidates += $cmd.Source }
            else { throw "GODOT_BIN is set to '$env:GODOT_BIN' but no such executable exists" }
        }
    }
    foreach ($name in @('godot', 'godot4', 'godot.exe', 'godot4.exe')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { $candidates += $cmd.Source }
    }
    $searchDirs = @('C:\Godot', 'C:\Program Files\Godot')
    if ($env:LOCALAPPDATA) { $searchDirs += (Join-Path $env:LOCALAPPDATA 'Programs') }
    $userHome = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
    if ($userHome) {
        $searchDirs += (Join-Path $userHome 'scoop\shims')
        $searchDirs += (Join-Path $userHome 'Downloads')
    }
    foreach ($dir in $searchDirs) {
        if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
        $candidates += Get-ChildItem -LiteralPath $dir -Filter "Godot_v$GodotVersion*-stable_win64_console.exe" -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | ForEach-Object { $_.FullName }
        $candidates += Get-ChildItem -LiteralPath $dir -Filter "Godot_v$GodotVersion*-stable_win64.exe" -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | ForEach-Object { $_.FullName }
    }
    foreach ($candidate in $candidates) {
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
        # Prefer the console wrapper so that output and exit codes are captured reliably.
        if ($candidate -notmatch '_console\.exe$') {
            $console = $candidate -replace '\.exe$', '_console.exe'
            if (Test-Path -LiteralPath $console -PathType Leaf) { return $console }
        }
        return $candidate
    }
    throw "Godot $GodotVersion not found. Set GODOT_BIN to the Godot $GodotVersion editor binary."
}

function Get-TemplatesDir {
    if ($env:OS -eq 'Windows_NT' -or $IsWindows) {
        return (Join-Path $env:APPDATA "Godot\export_templates\$TemplatesVersion")
    }
    if ($IsMacOS) {
        return (Join-Path $HOME "Library/Application Support/Godot/export_templates/$TemplatesVersion")
    }
    $dataHome = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $HOME '.local/share' }
    return (Join-Path $dataHome "godot/export_templates/$TemplatesVersion")
}

function Get-TemplateFileFor([string]$TargetPlatform) {
    switch ($TargetPlatform) {
        'windows' { if ($Release) { return 'windows_release_x86_64.exe' } else { return 'windows_debug_x86_64.exe' } }
        'linux' { if ($Release) { return 'linux_release.x86_64' } else { return 'linux_debug.x86_64' } }
        'macos' { return 'macos.zip' }
        'android' { if ($Release) { return 'android_release.apk' } else { return 'android_debug.apk' } }
        'quest' { if ($Release) { return 'android_release.apk' } else { return 'android_debug.apk' } }
        'pico' { if ($Release) { return 'android_release.apk' } else { return 'android_debug.apk' } }
        'steamframe' { if ($Release) { return 'linux_release.arm64' } else { return 'linux_debug.arm64' } }
        'web' { if ($Release) { return 'web_nothreads_release.zip' } else { return 'web_nothreads_debug.zip' } }
    }
    return $null
}

function Assert-Templates {
    $tdir = Get-TemplatesDir
    $missing = $false
    $file = Get-TemplateFileFor $Platform
    if ($file -and -not (Test-Path -LiteralPath (Join-Path $tdir $file))) {
        Write-Host "ERROR: missing Godot $TemplatesVersion export template: $(Join-Path $tdir $file)" -ForegroundColor Red
        $missing = $true
    }
    if (($Platform -eq 'quest' -or $Platform -eq 'pico') -and -not (Test-Path -LiteralPath (Join-Path $tdir 'android_source.zip'))) {
        Write-Host "ERROR: missing Godot $TemplatesVersion export template: $(Join-Path $tdir 'android_source.zip') (needed for the Gradle based OpenXR Android builds)" -ForegroundColor Red
        $missing = $true
    }
    if ($missing) {
        Write-Host ''
        Write-Host 'Install the Godot 4.8 export templates:'
        Write-Host '  1. Download https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_export_templates.tpz'
        Write-Host '     (or use Editor > Manage Export Templates in the Godot editor).'
        Write-Host '  2. Extract the "templates" folder into:'
        Write-Host "     $tdir"
        exit 1
    }
}

function Resolve-GodotBinary {
    $script:Godot = Find-Godot
    $result = Invoke-Native -FilePath $script:Godot -Arguments @('--version')
    $ver = ($result.Output | Select-Object -First 1)
    if ($null -eq $ver) { $ver = '' }
    $ver = $ver.Trim()
    Write-Step "Using Godot: $($script:Godot) ($ver)"
    if ($ver -notmatch "^$([regex]::Escape($GodotVersion))\.") {
        Write-Warn "Godot $GodotVersion is expected, but the binary reports '$ver'"
    }
}

# ---------------------------------------------------------------------------
# Common build helpers
# ---------------------------------------------------------------------------
function Resolve-Version {
    $v = ''
    if (Get-Command git -ErrorAction SilentlyContinue) {
        $inside = Invoke-Native -FilePath 'git' -Arguments @('-C', $Root, 'rev-parse', '--is-inside-work-tree')
        if ($inside.ExitCode -eq 0) {
            $descResult = Invoke-Native -FilePath 'git' -Arguments @('-C', $Root, 'describe', '--tags', '--always', '--dirty')
            if ($descResult.ExitCode -eq 0) { $v = ($descResult.Output | Select-Object -First 1) }
        }
    }
    $raw = if ($v) { $v } else { 'dev' }
    $script:Version = ($raw -replace '[^A-Za-z0-9._-]', '')
    if (-not $script:Version) { $script:Version = 'dev' }
}

function Invoke-GodotImport {
    Write-Step 'Importing project'
    $log = Join-Path $BuildDir 'import.log'
    New-Item -ItemType Directory -Force -Path $BuildDir | Out-Null
    New-Item -ItemType File -Force -Path (Join-Path $BuildDir ".gdignore") | Out-Null
    $result = Invoke-Native -FilePath $script:Godot -Arguments @('--headless', '--xr-mode', 'off', '--path', $Root, '--import')
    $result.Output | Set-Content -LiteralPath $log
    if ($result.ExitCode -ne 0) {
        Write-Warn 'import failed, retrying once'
        $result = Invoke-Native -FilePath $script:Godot -Arguments @('--headless', '--xr-mode', 'off', '--path', $Root, '--import')
        $result.Output | Set-Content -LiteralPath $log
    }
    if ($result.ExitCode -ne 0) {
        $result.Output | Select-Object -Last 30 | ForEach-Object { Write-Host $_ }
        throw "Godot import failed (see $log)"
    }
    $scriptErrors = $result.Output | Where-Object { $_ -match 'SCRIPT ERROR' }
    if ($scriptErrors) {
        $scriptErrors | Select-Object -First 10 | ForEach-Object { Write-Host $_ }
        throw "script errors during import (see $log)"
    }
}

function Invoke-Export {
    param(
        [Parameter(Mandatory = $true)][string]$Preset,
        [Parameter(Mandatory = $true)][string]$OutPath
    )
    $modeFlag = if ($Release) { '--export-release' } else { '--export-debug' }
    $outDir = Split-Path -Parent $OutPath
    if ($outDir -and -not (Test-Path -LiteralPath $outDir)) {
        New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    }
    Write-Step "Exporting '$Preset' ($Mode)"
    $log = Join-Path $BuildDir ('export-' + ($Preset -replace '[ /()]', '_') + '.log')
    $options = @('--headless', '--xr-mode', 'off', '--path', $Root)
    if ($Platform -in 'quest', 'pico' -and -not (Test-Path -LiteralPath (Join-Path $Root 'android/build/gradlew'))) {
        $options += '--install-android-build-template'
    }
    $result = Invoke-Native -FilePath $script:Godot -Arguments ($options + @($modeFlag, $Preset, $OutPath))
    $result.Output | Set-Content -LiteralPath $log
    if ($result.ExitCode -ne 0) {
        $result.Output | Select-Object -Last 40 | ForEach-Object { Write-Host $_ }
        throw "export of '$Preset' failed (see $log)"
    }
    $scriptErrors = $result.Output | Where-Object { $_ -match 'SCRIPT ERROR' }
    if ($scriptErrors) {
        $scriptErrors | Select-Object -First 10 | ForEach-Object { Write-Host $_ }
        throw "script errors while exporting '$Preset' (see $log)"
    }
    if (-not (Test-Path -LiteralPath $OutPath)) {
        throw "export of '$Preset' did not produce $OutPath"
    }
}

function New-ZipFromDirectory {
    param(
        [Parameter(Mandatory = $true)][string]$SourceDir,
        [Parameter(Mandatory = $true)][string]$ZipPath
    )
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if (Test-Path -LiteralPath $ZipPath) { Remove-Item -Force -LiteralPath $ZipPath }
    $zipDir = Split-Path -Parent $ZipPath
    if ($zipDir -and -not (Test-Path -LiteralPath $zipDir)) {
        New-Item -ItemType Directory -Force -Path $zipDir | Out-Null
    }
    [System.IO.Compression.ZipFile]::CreateFromDirectory($SourceDir, $ZipPath, [System.IO.Compression.CompressionLevel]::Optimal, $false)
}

function Find-Iscc {
    if ($env:ISCC_PATH -and (Test-Path -LiteralPath $env:ISCC_PATH -PathType Leaf)) {
        return (Resolve-Path -LiteralPath $env:ISCC_PATH).Path
    }
    $cmd = Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @()
    $regPaths = @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1'
    )
    foreach ($rp in $regPaths) {
        if (Test-Path $rp) {
            $loc = (Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue).InstallLocation
            if ($loc) { $candidates += (Join-Path $loc 'ISCC.exe') }
        }
    }
    if ($env:OS -eq 'Windows_NT' -or $IsWindows) {
        foreach ($drive in (Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Root -match '^[A-Za-z]:\\$' })) {
            $candidates += Join-Path $drive.Root 'Program Files (x86)\Inno Setup 6\ISCC.exe'
            $candidates += Join-Path $drive.Root 'Program Files\Inno Setup 6\ISCC.exe'
        }
        if ($env:LOCALAPPDATA) {
            $candidates += Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'
        }
    }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c }
    }
    return $null
}

function ConvertTo-NumericVersion([string]$VersionText) {
    $v = $VersionText.TrimStart('v', 'V')
    if ($v -match '^(\d+)\.(\d+)(?:\.(\d+))?(?:\.(\d+))?') {
        $parts = @($Matches[1], $Matches[2], $Matches[3], $Matches[4]) | ForEach-Object {
            if ($null -eq $_ -or $_ -eq '') { return '0' }
            $value = [double]$_
            if ($value -gt 65535) { $value = 65535 }
            return ([int]$value).ToString()
        }
        return ($parts -join '.')
    }
    return '0.0.0.0'
}

function New-WindowsInstaller {
    param([Parameter(Mandatory = $true)][string]$SourceDir)
    $iscc = Find-Iscc
    if (-not $iscc) {
        Write-Warn 'Inno Setup 6 (ISCC.exe) not found - skipping the Windows installer. Install Inno Setup 6 or set ISCC_PATH.'
        return
    }
    $baseName = "vr-media-player-$($script:Version)-windows-x86_64-setup$DebugSuffix"
    $outFile = Join-Path $ArtifactDir "$baseName.exe"
    $numeric = ConvertTo-NumericVersion $script:Version
    $display = $script:Version
    if (-not $Release) { $display = "$display (debug)" }
    $iss = Join-Path $Root 'installers\windows\vr-media-player.iss'
    Write-Step "Building Windows installer ($baseName.exe)"
    $result = Invoke-Native -FilePath $iscc -Arguments @(
        "/DSourceDir=$SourceDir",
        "/DOutputDir=$ArtifactDir",
        "/DOutputBaseName=$baseName",
        "/DDisplayVersion=$display",
        "/DNumericVersion=$numeric",
        $iss
    )
    if ($result.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $outFile)) {
        $result.Output | Select-Object -Last 20 | ForEach-Object { Write-Host $_ }
        throw "Inno Setup failed to build $outFile"
    }
    $script:BuiltArtifacts += $outFile
    Write-Step "Packaged $outFile"
}

function New-LinuxDeb {
    param([Parameter(Mandatory = $true)][string]$SourceDir)
    $dpkg = Get-Command 'dpkg-deb' -ErrorAction SilentlyContinue
    if (-not $dpkg) {
        Write-Warn 'dpkg-deb not found - skipping the .deb package (portable .zip was still created)'
        return
    }
    $debver = ConvertTo-NumericVersion $script:Version
    $debver = $debver -replace '^(\d+)\.(\d+)\.(\d+)\.(\d+)$', '$1.$2.$3'
    if (-not $Release) { $debver = "$debver~debug" }
    $debroot = Join-Path $BuildDir "linux\$Mode-deb"
    if (Test-Path -LiteralPath $debroot) { Remove-Item -Recurse -Force -LiteralPath $debroot }
    $libDir = Join-Path $debroot 'usr/lib/vr-media-player'
    $binDir = Join-Path $debroot 'usr/bin'
    $appsDir = Join-Path $debroot 'usr/share/applications'
    $iconDir = Join-Path $debroot 'usr/share/icons/hicolor/256x256/apps'
    $docDir = Join-Path $debroot 'usr/share/doc/vr-media-player'
    foreach ($d in @((Join-Path $debroot 'DEBIAN'), $libDir, $binDir, $appsDir, $iconDir, $docDir)) {
        New-Item -ItemType Directory -Force -Path $d | Out-Null
    }
    Get-ChildItem -LiteralPath $SourceDir -Force | Copy-Item -Destination $libDir -Recurse -Force
    $link = Join-Path $binDir 'vr-media-player'
    try {
        New-Item -ItemType SymbolicLink -Path $link -Target '../lib/vr-media-player/vr-media-player.x86_64' | Out-Null
    } catch {
        $warnMsg = "could not create symlink for .deb: $($_.Exception.Message)"
        Write-Warn $warnMsg
        return
    }
    Copy-Item -Force -LiteralPath (Join-Path $Root 'icon.png') -Destination (Join-Path $iconDir 'vr-media-player.png')
    Copy-Item -Force -LiteralPath (Join-Path $Root 'LICENSE') -Destination (Join-Path $docDir 'copyright')
    $desktop = @"
[Desktop Entry]
Type=Application
Name=VR Media Player
Comment=Video player and image viewer for VR and desktop
Exec=vr-media-player %f
Icon=vr-media-player
Terminal=false
Categories=AudioVideo;Video;Player;
"@
    Set-Content -LiteralPath (Join-Path $appsDir 'vr-media-player.desktop') -Value $desktop -Encoding ASCII
    $usrDir = Join-Path $debroot 'usr'
    $bytes = (Get-ChildItem -LiteralPath $usrDir -Recurse -File -Force | Measure-Object -Property Length -Sum).Sum
    $installedKb = [int][Math]::Ceiling(($bytes + 1023) / 1024)
    $control = @"
Package: vr-media-player
Version: $debver
Section: video
Priority: optional
Architecture: amd64
Installed-Size: $installedKb
Maintainer: VR Media Player contributors <noreply@github.com>
Homepage: https://github.com/binbuf/vr-theater-360
Description: Video player and image viewer for VR and desktop
 VR Media Player plays 2D/3D and 180/360 degree videos and images in VR
 (OpenXR) and on the desktop. It bundles the EIRTeam.FFmpeg GDExtension for
 video decoding on Linux x86_64.
"@
    Set-Content -LiteralPath (Join-Path $debroot 'DEBIAN/control') -Value $control -Encoding ASCII
    $debFile = Join-Path $ArtifactDir "vr-media-player_${debver}_amd64.deb"
    if (Test-Path -LiteralPath $debFile) { Remove-Item -Force -LiteralPath $debFile }
    $built = Invoke-Native -FilePath $dpkg.Source -Arguments @('--root-owner-group', '--build', $debroot, $debFile)
    if ($built.ExitCode -ne 0) {
        $fakeroot = Get-Command 'fakeroot' -ErrorAction SilentlyContinue
        if ($fakeroot) {
            $built = Invoke-Native -FilePath $fakeroot.Source -Arguments @($dpkg.Source, '--build', $debroot, $debFile)
        }
    }
    if ($built.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $debFile)) {
        Write-Warn 'dpkg-deb failed - skipping the .deb package (portable .zip was still created)'
        return
    }
    $script:BuiltArtifacts += $debFile
    Write-Step "Packaged $debFile"
}

function New-MacOSDmg {
    param([Parameter(Mandatory = $true)][string]$ZipPath)
    $dmgFile = Join-Path $ArtifactDir "vr-media-player-$($script:Version)-macos-universal$DebugSuffix.dmg"
    $hdiutil = Get-Command 'hdiutil' -ErrorAction SilentlyContinue
    if (-not $hdiutil) {
        Write-Warn 'hdiutil not available (not running on macOS) - skipping the .dmg installer; the .app zip is still available'
        return
    }
    $stageParent = Join-Path ([System.IO.Path]::GetTempPath()) ("vrmp-dmg-" + [guid]::NewGuid().ToString('N'))
    $stage = Join-Path $stageParent 'dmg'
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $unzip = Get-Command 'unzip' -ErrorAction SilentlyContinue
    if (-not $unzip) {
        Write-Warn 'unzip not found - skipping the .dmg installer'
        Remove-Item -Recurse -Force -LiteralPath $stageParent -ErrorAction SilentlyContinue
        return
    }
    $extracted = Invoke-Native -FilePath $unzip.Source -Arguments @('-q', $ZipPath, '-d', $stage)
    if ($extracted.ExitCode -ne 0) {
        Write-Warn 'unzip failed - skipping the .dmg installer'
        Remove-Item -Recurse -Force -LiteralPath $stageParent -ErrorAction SilentlyContinue
        return
    }
    try {
        New-Item -ItemType SymbolicLink -Path (Join-Path $stage 'Applications') -Target '/Applications' | Out-Null
    } catch {
        Write-Warn 'could not create the Applications symlink - skipping the .dmg installer'
        Remove-Item -Recurse -Force -LiteralPath $stageParent -ErrorAction SilentlyContinue
        return
    }
    if (Test-Path -LiteralPath $dmgFile) { Remove-Item -Force -LiteralPath $dmgFile }
    Write-Step 'Building macOS disk image'
    $created = Invoke-Native -FilePath $hdiutil.Source -Arguments @('create', '-volname', 'VR Media Player', '-srcfolder', $stage, '-ov', '-format', 'UDZO', $dmgFile)
    if ($created.ExitCode -eq 0 -and (Test-Path -LiteralPath $dmgFile)) {
        $script:BuiltArtifacts += $dmgFile
        Write-Step "Packaged $dmgFile"
    } else {
        Write-Warn 'hdiutil failed - skipping the .dmg installer'
    }
    Remove-Item -Recurse -Force -LiteralPath $stageParent -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------------------
# Platform builds (output goes to build/<platform>/<mode>/)
# ---------------------------------------------------------------------------
function Install-VendorsAddon {
    $dest = Join-Path $Root 'addons\godotopenxrvendors'
    if (Test-Path -LiteralPath (Join-Path $dest 'plugin.gdextension')) { return }
    Write-Step "Downloading the OpenXR vendors plugin ($VendorsVersion) for Android VR builds"
    $tmp = Join-Path $BuildDir 'vendors'
    if (Test-Path -LiteralPath $tmp) { Remove-Item -Recurse -Force -LiteralPath $tmp }
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    $zip = Join-Path $tmp 'addon.zip'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $VendorsUrl -OutFile $zip -UseBasicParsing
    } catch {
        throw "failed to download $VendorsUrl : $($_.Exception.Message)"
    }
    $sha = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($sha -ne $VendorsSha256) {
        throw "checksum mismatch for $VendorsUrl (expected $VendorsSha256, got $sha)"
    }
    Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force
    if (Test-Path -LiteralPath $dest) { Remove-Item -Recurse -Force -LiteralPath $dest }
    Copy-Item -Recurse -Force -LiteralPath (Join-Path $tmp 'asset\addons\godotopenxrvendors') -Destination $dest
    Remove-Item -Recurse -Force -LiteralPath $tmp
}

function Set-AndroidKeystore {
    if (-not $Release) { return }
    if ($env:GODOT_ANDROID_KEYSTORE_RELEASE_PATH) { return }
    # No release keystore configured: fall back to Godot's debug keystore so
    # that release APKs can still be built and sideloaded.
    $debugKeystore = if ($env:OS -eq 'Windows_NT' -or $IsWindows) {
        Join-Path $env:APPDATA 'Godot\keystores\debug.keystore'
    } elseif ($IsMacOS) {
        Join-Path $HOME 'Library/Application Support/Godot/keystores/debug.keystore'
    } else {
        Join-Path $HOME '.local/share/godot/keystores/debug.keystore'
    }
    if (-not (Test-Path -LiteralPath $debugKeystore)) {
        Write-Warn 'no release keystore configured (GODOT_ANDROID_KEYSTORE_RELEASE_PATH) and no debug keystore found; Android release export may fail'
        return
    }
    Write-Warn 'no release keystore configured; signing Android release APKs with the debug keystore'
    $env:GODOT_ANDROID_KEYSTORE_RELEASE_PATH = $debugKeystore
    if (-not $env:GODOT_ANDROID_KEYSTORE_RELEASE_USER) { $env:GODOT_ANDROID_KEYSTORE_RELEASE_USER = 'androiddebugkey' }
    if (-not $env:GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD) { $env:GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD = 'android' }
}

function Write-SteamFrameGapWarnings {
    $coreBin = Join-Path $Root "addons\vrplayer_core\bin\vrplayer_core.linux.template_$Mode.arm64.so"
    if (-not (Test-Path -LiteralPath $coreBin)) {
        Write-Warn "missing Linux ARM64 vrplayer_core GDExtension binary ($coreBin); the Steam Frame build will not include the shared native core extension"
    }
    $ffmpegBin = Join-Path $Root "addons\ffmpeg\linuxarm64\libgdffmpeg.linux.template_$Mode.arm64.so"
    if (-not (Test-Path -LiteralPath $ffmpegBin)) {
        Write-Warn 'Linux ARM64 FFmpeg addon is not present; the Steam Frame build supports Theora (.ogv) video only'
    }
}

function Build-Platform([string]$Target) {
    $outdir = Join-Path $BuildDir "$Target\$Mode"
    if (Test-Path -LiteralPath $outdir) { Remove-Item -Recurse -Force -LiteralPath $outdir }
    New-Item -ItemType Directory -Force -Path $outdir | Out-Null

    switch ($Target) {
        'windows' {
            Invoke-Export -Preset 'Windows Desktop' -OutPath (Join-Path $outdir 'vr-media-player.exe')
        }
        'linux' {
            Invoke-Export -Preset 'Linux/X11' -OutPath (Join-Path $outdir 'vr-media-player.x86_64')
        }
        'macos' {
            Invoke-Export -Preset 'macOS' -OutPath (Join-Path $outdir 'vr-media-player-macos.zip')
        }
        'android' {
            Set-AndroidKeystore
            Invoke-Export -Preset 'Android' -OutPath (Join-Path $outdir 'vr-media-player-android.apk')
        }
        'quest' {
            Set-AndroidKeystore
            Invoke-Export -Preset 'Android VR (Meta Quest)' -OutPath (Join-Path $outdir 'vr-media-player-quest.apk')
        }
        'pico' {
            Set-AndroidKeystore
            Invoke-Export -Preset 'Android VR (Pico)' -OutPath (Join-Path $outdir 'vr-media-player-pico.apk')
        }
        'steamframe' {
            Write-SteamFrameGapWarnings
            Invoke-Export -Preset 'Linux ARM64' -OutPath (Join-Path $outdir 'vr-media-player.arm64')
        }
        'web' {
            Invoke-Export -Preset 'Web' -OutPath (Join-Path $outdir 'index.html')
            New-Item -ItemType File -Force -Path (Join-Path $outdir '.nojekyll') | Out-Null
        }
        default { throw "unsupported platform: $Target" }
    }

    $script:BuiltOutputs += $outdir
    Write-Step "Built $outdir"
    return $outdir
}

# ---------------------------------------------------------------------------
# Packaging (only with -Package; output goes to build/artifacts/)
# ---------------------------------------------------------------------------
function Package-Platform([string]$Target) {
    $outdir = Join-Path $BuildDir "$Target\$Mode"
    switch ($Target) {
        'windows' {
            $art = Join-Path $ArtifactDir "vr-media-player-$($script:Version)-windows-x86_64$DebugSuffix.zip"
            New-ZipFromDirectory -SourceDir $outdir -ZipPath $art
            $script:BuiltArtifacts += $art
            Write-Step "Packaged $art"
            New-WindowsInstaller -SourceDir $outdir
        }
        'linux' {
            $art = Join-Path $ArtifactDir "vr-media-player-$($script:Version)-linux-x86_64$DebugSuffix.zip"
            New-ZipFromDirectory -SourceDir $outdir -ZipPath $art
            $script:BuiltArtifacts += $art
            Write-Step "Packaged $art"
            New-LinuxDeb -SourceDir $outdir
        }
        'macos' {
            $art = Join-Path $ArtifactDir "vr-media-player-$($script:Version)-macos-universal$DebugSuffix.zip"
            New-Item -ItemType Directory -Force -Path $ArtifactDir | Out-Null
            Copy-Item -Force -LiteralPath (Join-Path $outdir 'vr-media-player-macos.zip') -Destination $art
            $script:BuiltArtifacts += $art
            Write-Step "Packaged $art"
            New-MacOSDmg -ZipPath $art
        }
        'android' {
            $art = Join-Path $ArtifactDir "vr-media-player-$($script:Version)-android-arm64$DebugSuffix.apk"
            New-Item -ItemType Directory -Force -Path $ArtifactDir | Out-Null
            Copy-Item -Force -LiteralPath (Join-Path $outdir 'vr-media-player-android.apk') -Destination $art
            $script:BuiltArtifacts += $art
            Write-Step "Packaged $art"
        }
        'quest' {
            $art = Join-Path $ArtifactDir "vr-media-player-$($script:Version)-android-quest$DebugSuffix.apk"
            New-Item -ItemType Directory -Force -Path $ArtifactDir | Out-Null
            Copy-Item -Force -LiteralPath (Join-Path $outdir 'vr-media-player-quest.apk') -Destination $art
            $script:BuiltArtifacts += $art
            Write-Step "Packaged $art"
        }
        'pico' {
            $art = Join-Path $ArtifactDir "vr-media-player-$($script:Version)-android-pico$DebugSuffix.apk"
            New-Item -ItemType Directory -Force -Path $ArtifactDir | Out-Null
            Copy-Item -Force -LiteralPath (Join-Path $outdir 'vr-media-player-pico.apk') -Destination $art
            $script:BuiltArtifacts += $art
            Write-Step "Packaged $art"
        }
        'steamframe' {
            $art = Join-Path $ArtifactDir "vr-media-player-$($script:Version)-linux-arm64$DebugSuffix.zip"
            New-ZipFromDirectory -SourceDir $outdir -ZipPath $art
            $script:BuiltArtifacts += $art
            Write-Step "Packaged $art"
        }
        'web' {
            $art = Join-Path $ArtifactDir "vr-media-player-$($script:Version)-web$DebugSuffix.zip"
            New-ZipFromDirectory -SourceDir $outdir -ZipPath $art
            $script:BuiltArtifacts += $art
            Write-Step "Packaged $art"
        }
        default { throw "unsupported platform: $Target" }
    }
}

# ---------------------------------------------------------------------------
# Deploy (connected devices)
# ---------------------------------------------------------------------------
function Get-AdbSerial {
    $adb = Get-Command 'adb' -ErrorAction SilentlyContinue
    if (-not $adb) {
        throw 'adb is required for -Deploy; install Android platform-tools and put adb on PATH'
    }
    $result = Invoke-Native -FilePath $adb.Source -Arguments @('devices')
    if ($result.ExitCode -ne 0) { throw 'adb devices failed' }
    $serials = @()
    foreach ($line in $result.Output) {
        if ($line -match '^(\S+)\s+device\s*$') { $serials += $Matches[1] }
    }
    if ($env:ANDROID_SERIAL) {
        if ($serials -notcontains $env:ANDROID_SERIAL) {
            throw "ANDROID_SERIAL=$($env:ANDROID_SERIAL) is not a connected adb device"
        }
        return $env:ANDROID_SERIAL
    }
    if ($serials.Count -eq 0) {
        throw "no Android device connected (see 'adb devices'); enable USB/ADB debugging on the device"
    }
    if ($serials.Count -gt 1) {
        throw "multiple Android devices connected ($($serials -join ', ')); set ANDROID_SERIAL to choose one"
    }
    return $serials[0]
}

function Deploy-Android([string]$Target) {
    $outdir = Join-Path $BuildDir "$Target\$Mode"
    switch ($Target) {
        'android' {
            $apk = Join-Path $outdir 'vr-media-player-android.apk'
            $pkg = 'io.github.binbuf.vrtheater360'
        }
        'quest' {
            $apk = Join-Path $outdir 'vr-media-player-quest.apk'
            $pkg = 'io.github.binbuf.vrtheater360.vr'
        }
        'pico' {
            $apk = Join-Path $outdir 'vr-media-player-pico.apk'
            $pkg = 'io.github.binbuf.vrtheater360.pico'
        }
    }
    if (-not (Test-Path -LiteralPath $apk)) { throw "no built APK at $apk" }
    $adb = (Get-Command 'adb' -ErrorAction SilentlyContinue).Source
    $serial = Get-AdbSerial
    Write-Step "Installing $(Split-Path -Leaf $apk) on $serial"
    $install = Invoke-Native -FilePath $adb -Arguments @('-s', $serial, 'install', '-r', $apk)
    if ($install.ExitCode -ne 0) {
        $install.Output | ForEach-Object { Write-Host $_ }
        throw 'adb install failed'
    }
    Write-Step "Installed $pkg"
    $launch = Invoke-Native -FilePath $adb -Arguments @('-s', $serial, 'shell', 'monkey', '-p', $pkg, '-c', 'android.intent.category.LAUNCHER', '1')
    if ($launch.ExitCode -eq 0) {
        Write-Step "Launched $pkg"
    } else {
        Write-Warn "installed $pkg but could not launch it automatically"
    }
}

function Invoke-WebCoreBuild {
    $python = Get-Command 'python' -ErrorAction SilentlyContinue
    if (-not $python) { $python = Get-Command 'python3' -ErrorAction SilentlyContinue }
    if (-not $python) { throw 'python is required to compile the WebAssembly player core' }
    Write-Step 'Compiling the WebAssembly player core'
    $result = Invoke-Native -FilePath $python.Source -Arguments @((Join-Path $Root 'tools/build_web_core.py'))
    $result.Output | ForEach-Object { Write-Host $_ }
    if ($result.ExitCode -ne 0) { throw 'WebAssembly player core build failed' }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if ($Clean) {
    Write-Step "Cleaning build outputs"
    if (Test-Path -LiteralPath $BuildDir) { Remove-Item -Recurse -Force -LiteralPath $BuildDir }
    $androidDir = Join-Path $Root 'android'
    if (Test-Path -LiteralPath $androidDir) { Remove-Item -Recurse -Force -LiteralPath $androidDir }
    foreach ($rel in @('web\vrplayer_core.js', 'web\vrplayer_core.wasm', 'web\bridge.generated.js')) {
        $file = Join-Path $Root $rel
        if (Test-Path -LiteralPath $file) { Remove-Item -Force -LiteralPath $file }
    }
}

Resolve-Version
Resolve-GodotBinary
Assert-Templates
if ($Platform -eq 'web') {
    Invoke-WebCoreBuild
}
if ($Platform -in 'quest', 'pico') { Install-VendorsAddon }
Invoke-GodotImport
Build-Platform -Target $Platform | Out-Null

if ($Deploy) {
    switch ($Platform) {
        'android' { Deploy-Android -Target 'android' }
        'quest' { Deploy-Android -Target 'quest' }
        'pico' { Deploy-Android -Target 'pico' }
        'steamframe' { Write-Step 'Deploy is not applicable for steamframe yet (no connected-device deployment path implemented); skipping' }
        default { Write-Step "Deploy is not applicable for platform '$Platform' (no connected-device deployment); skipping" }
    }
}

if ($Package) {
    Package-Platform -Target $Platform
}

Write-Step 'Done. Build output:'
foreach ($o in $script:BuiltOutputs) {
    Write-Host "  $o"
}
if ($script:BuiltArtifacts.Count -gt 0) {
    Write-Step 'Artifacts:'
    foreach ($a in $script:BuiltArtifacts) {
        Write-Host "  $a"
    }
}
