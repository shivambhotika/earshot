# Earshot — One-command Windows 10/11 installer (no admin required)
# Read this script first: https://tryearshot.vercel.app/install.ps1
# Usage: irm https://tryearshot.vercel.app/install.ps1 | iex
$ErrorActionPreference = "Stop"

$BrandName = "Earshot"
$Domains = @("tryearshot.vercel.app", "nothing-pilot.vercel.app")
$InstallDir = Join-Path $env:LOCALAPPDATA "Programs\Earshot"

Write-Host "1/5 Checking latest $BrandName Windows release..." -ForegroundColor Cyan
$manifest = $null
foreach ($d in $Domains) {
    try {
        $manifest = Invoke-RestMethod -Uri "https://$d/release.json" -TimeoutSec 10
        break
    } catch { }
}

if (-not $manifest) {
    throw "Could not fetch Earshot release manifest. Check your internet connection."
}

$version = if ($manifest.winVersion) { $manifest.winVersion } else { $manifest.version }
$zipUrl = $manifest.winZipUrl
$expectedSha = $manifest.winSha256

if (-not $zipUrl) {
    # Fallback to latest GitHub release asset
    $ghRel = Invoke-RestMethod -Uri "https://api.github.com/repos/shivambhotika/earshot/releases/latest" -TimeoutSec 10
    $asset = $ghRel.assets | Where-Object { $_.name -like "Earshot-*-windows-x64.zip" } | Select-Object -First 1
    if (-not $asset) {
        throw "No Windows release asset found yet on GitHub Releases."
    }
    $zipUrl = $asset.browser_download_url
    $version = $ghRel.tag_name.TrimStart("v")
}

$tmpDir = Join-Path $env:TEMP ("earshot-install-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null

try {
    $zipPath = Join-Path $tmpDir "Earshot-$version-windows-x64.zip"
    Write-Host "2/5 Downloading $BrandName v$version for Windows..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing

    if ($expectedSha) {
        Write-Host "3/5 Verifying SHA-256 checksum..." -ForegroundColor Cyan
        $actualSha = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash.ToLower()
        if ($actualSha -ne $expectedSha.ToLower()) {
            throw "SHA-256 mismatch! Expected $expectedSha, got $actualSha"
        }
        Write-Host "    SHA-256 verified." -ForegroundColor Green
    } else {
        Write-Host "3/5 Downloaded from GitHub Releases." -ForegroundColor Cyan
    }

    Write-Host "4/5 Installing to $InstallDir..." -ForegroundColor Cyan
    Get-Process -Name "earshot" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 400

    if (Test-Path $InstallDir) {
        Remove-Item -Recurse -Force $InstallDir
    }
    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    Expand-Archive -Path $zipPath -DestinationPath $InstallDir -Force

    # Add to User PATH if not already present
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if (-not $userPath) { $userPath = "" }
    if ($userPath -notlike "*$InstallDir*") {
        $newPath = if ($userPath.Trim().Length -gt 0) { "$userPath;$InstallDir" } else { $InstallDir }
        [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
    }

    # Create Start Menu shortcut
    $startMenu = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"
    $shortcutPath = Join-Path $startMenu "Earshot.lnk"
    $ws = New-Object -ComObject WScript.Shell
    $sc = $ws.CreateShortcut($shortcutPath)
    $sc.TargetPath = Join-Path $InstallDir "earshot.exe"
    $sc.WorkingDirectory = $InstallDir
    $sc.Description = "Earshot — Walk away from your desk. Your AI agents keep working."
    $sc.Save()

    Write-Host "5/5 Launching $BrandName..." -ForegroundColor Cyan
    Start-Process (Join-Path $InstallDir "earshot.exe")

    Write-Host ""
    Write-Host "Earshot v$version installed in $InstallDir." -ForegroundColor Green
    Write-Host "Tip: If Windows Defender SmartScreen prompts on first run, click 'More info -> Run anyway'." -ForegroundColor DarkGray
} finally {
    Remove-Item -Recurse -Force $tmpDir -ErrorAction SilentlyContinue
}
