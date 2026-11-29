# Build SalePilot POS for Windows.
#
# Usage (from the salepilot_desktop folder):
#   .\scripts\build_windows.ps1                  # build only
#   .\scripts\build_windows.ps1 -Msix            # build + package MSIX
#   .\scripts\build_windows.ps1 -Msix -SkipTests # skip analyze + tests
#
# Prerequisites:
#   - Flutter 3.44+ on PATH
#   - Visual Studio 2022 with the "Desktop development with C++" workload
#   - For -Msix on machines that haven't enabled sideloading: turn on
#     Settings > Privacy & Security > For developers > Developer Mode.

[CmdletBinding()]
param(
    [switch]$Msix,
    [switch]$SkipTests,
    [string]$ApiBaseUrl = '',
    # Compile-time defines file (see PRODUCTION.md). Used automatically when it
    # exists, for both the Windows build and MSIX packaging.
    [string]$DefineFile = 'prod.json'
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot = Split-Path -Parent $scriptDir
Set-Location $projectRoot

Write-Host "==> flutter pub get" -ForegroundColor Cyan
flutter pub get

if (-not $SkipTests) {
    Write-Host "==> flutter analyze" -ForegroundColor Cyan
    flutter analyze
    if ($LASTEXITCODE -ne 0) { throw "analyze failed" }

    Write-Host "==> flutter test" -ForegroundColor Cyan
    flutter test
    if ($LASTEXITCODE -ne 0) { throw "tests failed" }
}

$buildArgs = @('build', 'windows', '--release')
$defineArgs = @()
if (Test-Path $DefineFile) {
    Write-Host "==> using defines from $DefineFile" -ForegroundColor Cyan
    $defineArgs += "--dart-define-from-file=$DefineFile"
} elseif ($DefineFile -ne 'prod.json') {
    throw "define file not found: $DefineFile"
} else {
    Write-Host "==> no prod.json found - building with in-code defaults (localhost API)" -ForegroundColor Yellow
}
if ($ApiBaseUrl) {
    # Explicit override wins over the define file.
    $defineArgs += "--dart-define=API_BASE_URL=$ApiBaseUrl"
}
$buildArgs += $defineArgs

Write-Host "==> flutter $($buildArgs -join ' ')" -ForegroundColor Cyan
& flutter @buildArgs
if ($LASTEXITCODE -ne 0) { throw "windows build failed" }

$releaseDir = Join-Path $projectRoot 'build\windows\x64\runner\Release'

# Bundle the VC++ runtime next to the exe (Flutter's documented deployment
# step) so the folder runs on machines without the redistributable installed.
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    $src = Join-Path $env:SystemRoot "System32\$dll"
    if (Test-Path $src) { Copy-Item $src -Destination $releaseDir -Force }
}

# Portable zip - the signing-free distribution channel.
#
# Built with .NET rather than Compress-Archive on purpose. Compress-Archive in
# Windows PowerShell 5.1 writes entry names with BACKSLASHES, which the zip spec
# does not allow (APPNOTE 4.4.17.1 requires '/'). Windows' own extractors cope,
# so it looks fine here — but a tool that takes the name literally produces a
# flat file called "data\app.so" instead of the data folder, and a Flutter app
# that cannot find data\app.so does not start at all. That failure would land on
# whoever downloaded the zip, not on us.
#
# The entries are written by hand because BOTH of the obvious helpers get this
# wrong on Windows PowerShell 5.1: `CreateFromDirectory` has the same backslash
# bug, fixed only in .NET 5+, which 5.1 does not run on. Naming each entry
# explicitly is the one way to be sure.
$zipPath = Join-Path $projectRoot 'build\SalePilotPOS-win64.zip'
if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
# Both: ZipFile/ZipFileExtensions live in the FileSystem assembly, ZipArchiveMode
# in the other. Loading only one fails at the mode enum, not at the call.
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$archive = [System.IO.Compression.ZipFile]::Open($zipPath, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    $sep = [char]92
    $prefix = (Resolve-Path $releaseDir).Path.TrimEnd($sep) + $sep
    foreach ($file in Get-ChildItem -Path $releaseDir -Recurse -File) {
        # Relative to the Release folder, with the separator the spec wants.
        $entryName = $file.FullName.Substring($prefix.Length).Replace($sep, '/')
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
            $archive, $file.FullName, $entryName,
            [System.IO.Compression.CompressionLevel]::Optimal
        )
    }
} finally {
    $archive.Dispose()
}
Write-Host "[OK] Portable zip: $zipPath" -ForegroundColor Green

$exe = Join-Path $releaseDir 'salepilot_desktop.exe'
if (Test-Path $exe) {
    Write-Host ""
    Write-Host "[OK] Built: $exe" -ForegroundColor Green
    $sizeMb = [math]::Round((Get-Item $exe).Length / 1MB, 1)
    Write-Host "  Size: $sizeMb MB" -ForegroundColor Green
}

if ($Msix) {
    Write-Host "==> dart run msix:create" -ForegroundColor Cyan
    # --build-windows false: reuse the release build above (same defines).
    # --install-certificate false: don't prompt to trust the test cert (CI-safe).
    dart run msix:create --build-windows false --install-certificate false
    if ($LASTEXITCODE -ne 0) { throw "MSIX packaging failed" }

    # NB: don't call this $msix — PowerShell variables are case-insensitive and
    # that would clobber the [switch]$Msix parameter (type error).
    $msixPath = Join-Path $projectRoot 'build\msix\SalePilotPOS.msix'
    if (Test-Path $msixPath) {
        Write-Host ""
        Write-Host "[OK] MSIX: $msixPath" -ForegroundColor Green
        Write-Host "  Install: double-click the .msix, or:" -ForegroundColor Gray
        Write-Host "    Add-AppxPackage -Path '$msixPath'" -ForegroundColor Gray
    }
}
