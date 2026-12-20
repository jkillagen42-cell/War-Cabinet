<#
.SYNOPSIS
    Builds the War Cabinet Desktop release on Windows 11: tests, publish,
    portable ZIP, installer and checksums.

.DESCRIPTION
    Reproduces .github/workflows/desktop.yml on the machine itself, for when
    GitHub Actions is unavailable. It runs the web tests as a release gate,
    publishes the self-contained single-file host, assembles the portable
    edition, compiles the Inno Setup installer and writes SHA256SUMS.txt plus a
    provenance record and a dependency manifest.

    Nothing is uploaded and no release is created: the output folder holds the
    files, and the printed checksums go into the release notes and the NOMAD
    delivery record.

.PARAMETER Version
    Release version. Defaults to web/version.json, which is the single source
    of the version everywhere else.

.PARAMETER OutputDir
    Where the packages are written. Defaults to dist\release-<version>.

.PARAMETER SkipTests
    Skips the web test gate. Not recommended: the gate is what makes the
    package releasable.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File windows\build-release.ps1
#>
[CmdletBinding()]
param(
    [string]$Version,
    [string]$OutputDir,
    [switch]$SkipTests
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    if (-not $Version) {
        $Version = (Get-Content web/version.json | ConvertFrom-Json).version
    }
    if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "invalid version: $Version" }
    if (-not $OutputDir) { $OutputDir = Join-Path $root "dist\release-$Version" }
    New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

    Write-Host "War Cabinet Desktop $Version" -ForegroundColor Cyan

    # 1. Release gate: the shared web app must pass its own tests.
    if (-not $SkipTests) {
        Write-Host "`n== Web tests"
        node web/tests/run.mjs
        if ($LASTEXITCODE -ne 0) { throw "web tests failed; nothing was packaged" }
        foreach ($script in Get-ChildItem web/*.js) {
            node --check $script.FullName
            if ($LASTEXITCODE -ne 0) { throw "parse check failed: $($script.Name)" }
        }
        $identical = (Get-FileHash shared/unit-catalogue.txt).Hash -eq (Get-FileHash web/unit-catalogue.txt).Hash
        if (-not $identical) { throw "shared and web unit catalogues differ" }
        Write-Host "Web tests and parse checks passed" -ForegroundColor Green
    }

    $declared = (Get-Content web/version.json | ConvertFrom-Json).version
    if ($declared -ne $Version) { throw "web/version.json says $declared, not $Version" }

    # 2. Publish the self-contained host (no .NET runtime needed on the PC).
    Write-Host "`n== Publish the desktop host"
    $publish = Join-Path $OutputDir "publish"
    if (Test-Path $publish) { Remove-Item -Recurse -Force $publish }
    dotnet publish windows/WarCabinet.Desktop/WarCabinet.Desktop.csproj `
        -c Release -r win-x64 --self-contained true `
        -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true `
        -p:DebugType=none -p:Version=$Version -o $publish
    if ($LASTEXITCODE -ne 0) { throw "publish failed" }
    $exe = Join-Path $publish "WarCabinetDesktop.exe"
    if (-not (Test-Path $exe)) { throw "publish produced no WarCabinetDesktop.exe" }

    # 3. Portable edition.
    Write-Host "`n== Portable edition"
    $portable = Join-Path $OutputDir "portable"
    if (Test-Path $portable) { Remove-Item -Recurse -Force $portable }
    New-Item -ItemType Directory -Force -Path $portable | Out-Null
    Copy-Item -Path (Join-Path $publish "*") -Destination $portable -Recurse -Force
    Copy-Item README.md (Join-Path $portable "README.md") -Force
    $portableZip = Join-Path $OutputDir "WarCabinet-$Version-desktop-portable-win-x64.zip"
    if (Test-Path $portableZip) { Remove-Item -Force $portableZip }
    Compress-Archive -Path (Join-Path $portable "*") -DestinationPath $portableZip -Force
    Write-Host "Portable edition: $portableZip"

    # 4. Installer. Inno Setup 6 is a free download; winget installs it if it is
    #    not already there. The output is unsigned, so Windows shows a
    #    SmartScreen notice on first run.
    Write-Host "`n== Installer"
    $iscc = @(
        "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
        "C:\Program Files\Inno Setup 6\ISCC.exe"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $iscc) {
        Write-Host "Inno Setup 6 not found; installing it with winget"
        winget install -e --id JRSoftware.InnoSetup --silent `
            --accept-package-agreements --accept-source-agreements --disable-interactivity
        $iscc = @(
            "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
            "C:\Program Files\Inno Setup 6\ISCC.exe"
        ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    }
    if (-not $iscc) {
        Write-Warning "Inno Setup is missing: the portable edition is ready, the installer is not."
    } else {
        # The .iss reads ..\..\publish-desktop, so publish there as CI does.
        $ciPublish = Join-Path $root "publish-desktop"
        if (Test-Path $ciPublish) { Remove-Item -Recurse -Force $ciPublish }
        Copy-Item -Path $publish -Destination $ciPublish -Recurse -Force
        try {
            & $iscc "/DAppVersion=$Version" "windows/WarCabinet.Desktop.Installer/WarCabinetDesktop.iss"
            if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed" }
        } finally {
            if (Test-Path $ciPublish) { Remove-Item -Recurse -Force $ciPublish }
        }
        $built = "windows/WarCabinet.Desktop.Installer/Output/WarCabinetDesktopSetup-$Version.exe"
        if (Test-Path $built) {
            Copy-Item $built (Join-Path $OutputDir (Split-Path $built -Leaf)) -Force
        } else {
            Write-Warning "the installer was not produced; check the Inno Setup output above"
        }
    }

    # 5. Checksums, provenance and dependency manifest.
    Write-Host "`n== Checksums"
    $packages = Get-ChildItem $OutputDir -File | Where-Object { $_.Extension -in ".exe", ".zip" }
    if (-not $packages) { throw "no packages were produced" }
    $lines = foreach ($file in $packages) {
        $hash = (Get-FileHash $file.FullName -Algorithm SHA256).Hash.ToLower()
        Write-Host ("{0}  {1} bytes  {2}" -f $file.Name, $file.Length, $hash)
        "$hash  $($file.Name)"
    }
    $lines | Set-Content -Encoding ascii (Join-Path $OutputDir "SHA256SUMS.txt")

    $commit = "unknown"
    try { $commit = (git rev-parse HEAD).Trim() } catch { }
    $sdk = (dotnet --version).Trim()
    $provenance = [ordered]@{
        schema            = "war-cabinet.release-provenance.v1"
        product           = "War Cabinet Desktop"
        version           = $Version
        source_commit     = $commit
        built_at          = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        built_by          = "windows/build-release.ps1"
        builder           = "local Windows"
        official_ci       = $false
        dotnet_sdk        = $sdk
        windows           = (Get-CimInstance Win32_OperatingSystem).Caption
        packages          = @($packages | ForEach-Object {
            [ordered]@{
                name   = $_.Name
                size   = $_.Length
                sha256 = (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower()
            }
        })
        web_tests         = if ($SkipTests) { "skipped" } else { "passed" }
        installer_unsigned = $true
    }
    $provenance | ConvertTo-Json -Depth 6 | Set-Content -Encoding utf8 (Join-Path $OutputDir "provenance.json")

    $projects = Get-ChildItem windows -Recurse -Filter *.csproj | ForEach-Object {
        $name = $_.BaseName
        $refs = Select-String -Path $_.FullName -Pattern 'PackageReference Include="([^"]+)" Version="([^"]+)"' -AllMatches |
            ForEach-Object { $_.Matches } |
            ForEach-Object { [ordered]@{ package = $_.Groups[1].Value; version = $_.Groups[2].Value } }
        [ordered]@{ project = $name; packages = @($refs) }
    }
    [ordered]@{
        schema = "war-cabinet.dependency-manifest.v1"
        version = $Version
        dotnet_sdk = $sdk
        projects = @($projects)
        note = "Restore sources: api.nuget.org. No paid dependency, API or service is used at build or run time."
    } | ConvertTo-Json -Depth 6 | Set-Content -Encoding utf8 (Join-Path $OutputDir "dependency-manifest.json")

    Write-Host "`nPackages are in $OutputDir" -ForegroundColor Green
    Write-Host "Nothing was uploaded and no release was created."
    Write-Host "Publish the two packages to the private release $Version and keep SHA256SUMS.txt with them."
}
finally {
    Pop-Location
}
