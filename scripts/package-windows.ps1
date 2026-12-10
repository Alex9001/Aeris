param([Parameter(Mandatory=$true)][string]$Arch,
      [Parameter(Mandatory=$true)][string]$Triplet,
      [string]$Makensis = $env:AERIS_MAKENSIS,
      [string]$BuildDir = 'build-release',
      [string]$KeychainDir = 'build-deps/install',
      [string]$VcpkgInstalledDir = 'vcpkg_installed',
      [string]$HostQtDir = '',
      [switch]$SkipRuntimeSmoke)
$ErrorActionPreference = 'Stop'
if (!$Makensis) {
    $command = Get-Command makensis.exe -ErrorAction SilentlyContinue
    if ($command) { $Makensis = $command.Source }
    else { $Makensis = "${env:ProgramFiles(x86)}/NSIS/makensis.exe" }
}
if (!(Test-Path $Makensis)) { throw "NSIS compiler not found: $Makensis" }
$stage = Join-Path $PWD "$BuildDir/portable"
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force $stage, 'release-assets' | Out-Null
cmake --install $BuildDir --prefix $stage
if ($LASTEXITCODE) { throw 'Install failed' }
$bin = Join-Path $stage 'bin'
Copy-Item "$VcpkgInstalledDir/$Triplet/bin/*.dll" $bin
Copy-Item "$KeychainDir/bin/*.dll" $bin
if (!(Test-Path "$bin/qt6keychain.dll")) { throw 'QtKeychain DLL was not staged' }
# Aeris links Qt Widgets. Deploy that SDK module and its plugins directly:
# scanning aeris.exe mistakes the separate qt6keychain.dll for an SDK module.
if ($Arch -eq 'arm64' -and $HostQtDir) {
    $hostQtPaths = Join-Path $PWD "$BuildDir/host-qtpaths"
    if (Test-Path $hostQtPaths) { Remove-Item -Recurse -Force $hostQtPaths }
    New-Item -ItemType Directory -Force $hostQtPaths | Out-Null
    Copy-Item "$HostQtDir/bin/qtpaths.exe" "$hostQtPaths/qtpaths.exe"
    Copy-Item "$HostQtDir/bin/Qt6Core.dll" "$hostQtPaths/Qt6Core.dll"
    $qtPrefix = ($env:QT_ROOT_DIR -replace '\\', '/')
    Set-Content -Path "$hostQtPaths/qt.conf" -Value "[Paths]`nPrefix=$qtPrefix" -Encoding Ascii
    & "$HostQtDir/bin/windeployqt.exe" --release --no-translations --no-compiler-runtime --no-system-dxc-compiler --qtpaths "$hostQtPaths/qtpaths.exe" --widgets --dir $bin "$env:QT_ROOT_DIR/bin/Qt6Widgets.dll"
    if ($LASTEXITCODE) { throw 'Qt ARM64 deployment failed' }
    foreach ($icuName in @('icu.dll', 'icuuc.dll', 'icuin.dll')) {
        $stagedIcu = Join-Path $bin $icuName
        if (Test-Path $stagedIcu) {
            $sysIcu = Join-Path "$env:SystemRoot/System32" $icuName
            if ((Test-Path $sysIcu) -and ((Get-FileHash $stagedIcu).Hash -eq (Get-FileHash $sysIcu).Hash)) {
                Remove-Item -Force $stagedIcu
            }
        }
    }
    if ($env:WindowsSdkDir -and $env:WindowsSDKVersion) {
        $sdkArm64 = Join-Path (Join-Path (Join-Path $env:WindowsSdkDir 'bin') $env:WindowsSDKVersion.TrimEnd('\')) 'arm64'
        foreach ($dxc in @('dxcompiler.dll', 'dxil.dll')) {
            $srcDxc = Join-Path $sdkArm64 $dxc
            if (Test-Path $srcDxc) { Copy-Item $srcDxc $bin }
        }
    }
} else {
    windeployqt --release --no-translations --no-compiler-runtime --widgets --dir $bin "$env:QT_ROOT_DIR/bin/Qt6Widgets.dll"
    if ($LASTEXITCODE) { throw 'Qt deployment failed' }
}
# Use Microsoft's redistributable directory for application-local deployment.
# A redistributable installer alone does not make a per-user/portable app runnable.
$crtArch = if ($Arch -eq 'arm64') { 'arm64' } else { 'x64' }
if (!$env:VCToolsRedistDir) { throw 'Run packaging in an MSVC developer environment (VCToolsRedistDir missing)' }
# The CRT folder name follows the toolset (VC143, VC145, ...).
$crt = Get-ChildItem -Directory (Join-Path $env:VCToolsRedistDir $crtArch) -Filter 'Microsoft.VC*.CRT' | Sort-Object Name | Select-Object -Last 1 -ExpandProperty FullName
if (!$crt) { throw "MSVC CRT redistributable folder missing under $env:VCToolsRedistDir$crtArch" }
if (!(Test-Path "$crt/vcruntime140.dll")) { throw "MSVC redistributable DLLs missing: $crt" }
Copy-Item "$crt/*.dll" $bin
Copy-Item "$env:QT_ROOT_DIR/plugins/platforms/qoffscreen.dll" "$bin/platforms/"
# Verify every staged PE binary matches the target architecture.
$expectedMachine = if ($Arch -eq 'arm64') { 0xaa64 } else { 0x8664 }
foreach ($pe in Get-ChildItem -Path $stage -Recurse -File | Where-Object { $_.Extension -in '.exe', '.dll' }) {
    $bytes = [System.IO.File]::ReadAllBytes($pe.FullName)
    if ($bytes.Length -lt 0x40 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { throw "Invalid PE header: $($pe.FullName)" }
    $peOffset = [System.BitConverter]::ToUInt32($bytes, 0x3C)
    if ($bytes[$peOffset] -ne 0x50 -or $bytes[$peOffset+1] -ne 0x45 -or $bytes[$peOffset+2] -ne 0 -or $bytes[$peOffset+3] -ne 0) {
        throw "Missing PE signature: $($pe.FullName)"
    }
    $machine = [System.BitConverter]::ToUInt16($bytes, $peOffset + 4)
    if ($machine -ne $expectedMachine) {
        $isArm64x = $false
        if ($Arch -eq 'arm64' -and $machine -eq 0x8664) {
            $dump = (& dumpbin /headers /loadconfig $pe.FullName 2>&1) | Out-String
            if ($dump -match 'ARM64X|Hybrid|CHPE') {
                Write-Host "Verified ARM64X hybrid PE: $($pe.Name)"
                $isArm64x = $true
            } else {
                Write-Host ($dump | Select-String -Pattern 'machine|CHPE|Hybrid|ARM64' | Out-String)
            }
        }
        if (-not $isArm64x) {
            throw ("PE architecture mismatch for {0}: got 0x{1:x4}, expected 0x{2:x4}" -f $pe.FullName, $machine, $expectedMachine)
        }
    }
}
Copy-Item LICENSE, THIRD_PARTY_NOTICES.md $stage
python scripts/normalize-dependencies.py "$BuildDir/dependencies.json" "$VcpkgInstalledDir/$Triplet"
if ($LASTEXITCODE) { throw 'Dependency metadata failed' }
Copy-Item "$BuildDir/dependencies.json" "$stage/share/aeris/dependencies.json"
python scripts/licenses.py "$stage/licenses" --vcpkg "$VcpkgInstalledDir/$Triplet" --qt "$env:QT_ROOT_DIR"
if ($LASTEXITCODE) { throw 'License collection failed' }
syft "dir:$stage" -o "spdx-json=release-assets/aeris_windows_$Arch.sbom.json"
if ($LASTEXITCODE) { throw 'SBOM generation failed' }
python scripts/complete-sbom.py "release-assets/aeris_windows_$Arch.sbom.json" --vcpkg "$VcpkgInstalledDir/$Triplet" --build "$BuildDir"
if ($LASTEXITCODE) { throw 'SBOM enrichment failed' }
python scripts/check-sbom.py "release-assets/aeris_windows_$Arch.sbom.json"
if ($LASTEXITCODE) { throw 'SBOM incomplete' }
Compress-Archive -Path "$stage/*" -DestinationPath "release-assets/aeris_windows_$Arch.zip" -Force
# Smoke test an extracted portable ZIP on its native architecture.
$extracted = Join-Path $PWD "$BuildDir/smoke-portable"
if (Test-Path $extracted) { Remove-Item -Recurse -Force $extracted }
Expand-Archive "release-assets/aeris_windows_$Arch.zip" $extracted -Force
if (!(Test-Path "$extracted/bin/aeris.exe")) { throw 'Extracted portable ZIP missing bin/aeris.exe' }
function Test-PackagedApp([string]$Application, [string]$Platform) {
    $savedPath = $env:Path
    $savedPlatform = $env:QT_QPA_PLATFORM
    $savedPlugins = $env:QT_PLUGIN_PATH
    $savedPlatformPlugins = $env:QT_QPA_PLATFORM_PLUGIN_PATH
    try {
        # Verify deployed DLLs/plugins without the SDK or vcpkg on PATH.
        $env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
        $env:QT_QPA_PLATFORM = $Platform
        $env:QT_PLUGIN_PATH = Split-Path $Application
        $env:QT_QPA_PLATFORM_PLUGIN_PATH = Join-Path (Split-Path $Application) 'platforms'
        $p = Start-Process $Application -ArgumentList '--smoke-test' -Wait -PassThru
        if ($p.ExitCode -ne 0) { throw "Packaged $Platform app smoke test failed: $($p.ExitCode)" }
    } finally {
        $env:Path = $savedPath
        $env:QT_QPA_PLATFORM = $savedPlatform
        $env:QT_PLUGIN_PATH = $savedPlugins
        $env:QT_QPA_PLATFORM_PLUGIN_PATH = $savedPlatformPlugins
    }
}
$runSmoke = (-not $SkipRuntimeSmoke) -and (-not ($Arch -eq 'arm64' -and $env:PROCESSOR_ARCHITECTURE -ne 'ARM64'))
if ($runSmoke) {
    Test-PackagedApp "$extracted/bin/aeris.exe" 'offscreen'
    Test-PackagedApp "$extracted/bin/aeris.exe" 'windows'
}
$version = (Select-String -Path CMakeLists.txt -Pattern 'project\(Aeris VERSION ([0-9.]+)').Matches.Groups[1].Value
$uninstallManifest = Join-Path $PWD "$BuildDir/uninstall-files.nsh"
python scripts/nsis-manifest.py $stage $uninstallManifest
if ($LASTEXITCODE) { throw 'Uninstall manifest generation failed' }
& $Makensis "/DVERSION=$version" "/DARCH=$Arch" "/DSTAGE=$stage" "/DUNINSTALL_MANIFEST=$uninstallManifest" packaging/windows/installer.nsi
if ($LASTEXITCODE) { throw 'NSIS packaging failed' }
$installer = Join-Path $PWD "release-assets/aeris_windows_$Arch-setup.exe"
$installDir = Join-Path $PWD "$BuildDir/smoke-installed"
if (Test-Path $installDir) { Remove-Item -Recurse -Force $installDir }
$p = Start-Process $installer -ArgumentList '/S', "/D=$installDir" -Wait -PassThru
if ($p.ExitCode -ne 0) { throw 'Installer smoke test failed' }
if (!(Test-Path "$installDir/bin/aeris.exe")) { throw 'Installer did not install bin/aeris.exe' }
if ($runSmoke) {
    Test-PackagedApp "$installDir/bin/aeris.exe" 'offscreen'
    Test-PackagedApp "$installDir/bin/aeris.exe" 'windows'
}
$retained = Join-Path $installDir 'unrelated-file.txt'
'Synthetic unrelated file; uninstall must preserve it.' | Set-Content $retained
$p = Start-Process "$installDir/Uninstall.exe" -ArgumentList '/S' -Wait -PassThru
if ($p.ExitCode -ne 0) { throw 'Uninstaller smoke test failed' }
$deadline = [DateTime]::UtcNow.AddSeconds(30)
while ((Test-Path "$installDir/bin/aeris.exe") -and [DateTime]::UtcNow -lt $deadline) {
    Start-Sleep -Milliseconds 100
}
if (Test-Path "$installDir/bin/aeris.exe") { throw 'Uninstaller retained the application' }
if (!(Test-Path $retained)) { throw 'Uninstaller deleted an unrelated file' }
Remove-Item $retained
Remove-Item $installDir -ErrorAction SilentlyContinue
