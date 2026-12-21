<#
.SYNOPSIS
    Packages War Cabinet Desktop 1.4.0 (Capture Intelligence) on Windows 11.

.DESCRIPTION
    Runs the same gates as windows\build-release.ps1, then adds the
    Capture Intelligence checks that only a Windows PC can run:
      - web tests and parse checks (release gate)
      - catalogue byte equality
      - optional dotnet build of WarCabinet.Desktop
      - package output with SHA256SUMS.txt and provenance
      - records that live window capture and OCR tests are still manual

    Nothing is uploaded, no release is created and no game input is sent.

.PARAMETER SkipBuild
    Run the web checks only (useful for a quick pre-flight).

.PARAMETER SkipTests
    Smoke build only. Not recommended.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File windows\package-capture.ps1
#>
[CmdletBinding()]
param(
    [switch]$SkipTests,
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $version = (Get-Content web/version.json | ConvertFrom-Json).version
    Write-Host "War Cabinet Desktop $version - Capture Intelligence packaging" -ForegroundColor Cyan

    if (-not $SkipTests) {
        Write-Host "`n== Web release gate"
        node web/tests/run.mjs
        if ($LASTEXITCODE -ne 0) { throw "web tests failed; nothing was packaged" }
        foreach ($script in Get-ChildItem web/*.js) {
            node --check $script.FullName
            if ($LASTEXITCODE -ne 0) { throw "parse check failed: $($script.Name)" }
        }
        if ((Get-FileHash shared/unit-catalogue.txt).Hash -ne (Get-FileHash web/unit-catalogue.txt).Hash) {
            throw "shared and web unit catalogues differ"
        }
        Write-Host "Web tests, parse checks and catalogue equality passed" -ForegroundColor Green
    }

    if (-not $SkipBuild) {
        Write-Host "`n== Dotnet build check"
        dotnet build windows/WarCabinet.Desktop/WarCabinet.Desktop.csproj -c Release
        if ($LASTEXITCODE -ne 0) { throw "desktop build failed" }

        Write-Host "`n== Package with windows/build-release.ps1"
        & (Join-Path $PSScriptRoot "build-release.ps1") -Version $version
        if ($LASTEXITCODE -ne 0) { throw "packaging failed" }

        $output = Join-Path $root "dist\release-$version"
        Write-Host "`n== Windows-only qualification still to run by hand" -ForegroundColor Yellow
        Write-Host "  1. Install WarCabinetDesktopSetup-$version.exe (or run the portable exe)."
        Write-Host "  2. Open Capture Intelligence in the Game Sidebar and press Refresh windows."
        Write-Host "  3. Select the Call of War window and press Capture Selected Window."
        Write-Host "  4. Confirm: screenshot shows only that window; async queue stays bounded; panel is recognised; facts extract."
        Write-Host "  5. Scroll a province/army/build queue/espionage/coalition/market/diplomacy/research/resource/World Herald panel and repeat."
        Write-Host "  6. Confirm overlapping rows deduplicate, screenshots and timestamps are kept, corrections save, summary is correct."
        Write-Host "  7. For World Herald, pick a day manually, capture several scrolled days, confirm history stays separate from armies."
        Write-Host "  8. Open Action Review and confirm records, screenshots, rules, uncertainty and missing information show."
        Write-Host "`nNothing was uploaded. Record results in docs/HANDOFF-1.4.0.md."
    }
}
finally {
    Pop-Location
}
