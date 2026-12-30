param(
    [string]$EngineSrc = "",
    [string]$WorkDir = "C:\gw-build\engine-src",
    [string]$OutDir = "C:\gw-build\win64-bin",
    [string]$CopyOutTo = "",
    [switch]$SkipCopy,
    [switch]$UseSentry
)

$ErrorActionPreference = "Stop"

# Auto-detect engine source when run from engine-src\misc\windows\ or gw-alt-ai-addon\tools\
if ([string]::IsNullOrWhiteSpace($EngineSrc)) {
    $candidates = @(
        (Join-Path $PSScriptRoot "..\.."),
        (Join-Path $PSScriptRoot "..\..\Global-War-Mac\macos-native\engine-src")
    )
    foreach ($cand in $candidates) {
        $resolved = [System.IO.Path]::GetFullPath($cand)
        if (Test-Path (Join-Path $resolved "src\engine.sln")) {
            $EngineSrc = $resolved
            break
        }
    }
}

if ([string]::IsNullOrWhiteSpace($EngineSrc) -or -not (Test-Path (Join-Path $EngineSrc "src\engine.sln"))) {
    throw "Cannot find src\engine.sln. Pass -EngineSrc <path-to-engine-src>."
}

$EngineSrc = [System.IO.Path]::GetFullPath($EngineSrc)
Write-Host "==> EngineSrc : $EngineSrc"
Write-Host "==> WorkDir   : $WorkDir"
Write-Host "==> OutDir    : $OutDir"
Write-Host "==> UseSentry : $($UseSentry.IsPresent)"

# 1. Check git
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    throw "Git is not installed or not in PATH. Install it with: winget install --id Git.Git -e"
}

# 2. Mirror source tree to fast local NTFS (avoid building over shared network folders)
if (-not $SkipCopy) {
    Write-Host "==> Copying source to local NTFS ($WorkDir)..."
    New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
    & robocopy $EngineSrc $WorkDir /MIR /XD bin build .vs packages "res\game_layout" /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) {
        throw "robocopy failed with exit code $LASTEXITCODE"
    }
} elseif (-not (Test-Path (Join-Path $WorkDir "src\engine.sln"))) {
    throw "-SkipCopy specified, but $WorkDir\src\engine.sln does not exist."
}

Push-Location $WorkDir
try {
    # 3. Ensure git submodules are initialized
    Write-Host "==> Updating git submodules..."
    & git config --global --add safe.directory $WorkDir
    & git submodule sync --recursive
    if ($LASTEXITCODE -ne 0) { throw "git submodule sync failed" }
    & git submodule update --init --recursive --depth 1 --jobs 4
    if ($LASTEXITCODE -ne 0) { throw "git submodule update failed" }

    # 4. Locate Visual Studio / Build Tools with MSVC x64 toolchain
    $vsWhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path $vsWhere)) {
        throw "vswhere.exe not found. Install Visual Studio 2022 Build Tools with Desktop development with C++."
    }
    $vsPath = & $vsWhere -latest -products * `
        -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
        -property installationPath 2>$null
    if (-not $vsPath) {
        throw "No Visual Studio installation with MSVC x86/x64 tools found."
    }
    $hasAtlMfc = & $vsWhere -latest -products * `
        -requires Microsoft.VisualStudio.Component.VC.ATLMFC `
        -property installationPath 2>$null
    if (-not $hasAtlMfc) {
        Write-Warning "Component Microsoft.VisualStudio.Component.VC.ATLMFC not detected; if link fails with missing atl/mfc headers, add it in VS Installer."
    }
    Write-Host "==> Visual Studio: $vsPath"

    # 5. Import VsDevCmd.bat (-arch=amd64) environment into this PowerShell process
    $vsDevCmd = Join-Path $vsPath "Common7\Tools\VsDevCmd.bat"
    if (-not (Test-Path $vsDevCmd)) {
        throw "VsDevCmd.bat not found at $vsDevCmd"
    }
    Write-Host "==> Loading MSVC x64 environment..."
    $envDump = & cmd.exe /c "call `"$vsDevCmd`" -arch=amd64 -host_arch=amd64 >nul && set"
    if ($LASTEXITCODE -ne 0) { throw "VsDevCmd.bat failed" }
    foreach ($line in $envDump) {
        if ($line -match '^([^=]+)=(.*)$') {
            Set-Item -Path "Env:$($matches[1])" -Value $matches[2]
        }
    }

    # 6. Locate or auto-download nuget.exe
    $nugetCmd = Get-Command nuget.exe -ErrorAction SilentlyContinue
    if ($nugetCmd) {
        $nugetExe = $nugetCmd.Source
    } else {
        $nugetDir = "C:\gw-build\tools"
        $nugetExe = Join-Path $nugetDir "nuget.exe"
        if (-not (Test-Path $nugetExe)) {
            Write-Host "==> Downloading nuget.exe to $nugetExe..."
            New-Item -ItemType Directory -Force -Path $nugetDir | Out-Null
            Invoke-WebRequest -Uri "https://dist.nuget.org/win-x86-commandline/latest/nuget.exe" -OutFile $nugetExe
        }
    }

    # 7. Restore NuGet packages
    Write-Host "==> Restoring NuGet packages..."
    & $nugetExe restore "src\engine.sln"
    if ($LASTEXITCODE -ne 0) { throw "nuget restore failed" }

    # 8. Build XR_3DA (Release | x64 — shared DLLs, matching official Global War)
    $useSentryArg = if ($UseSentry) { "true" } else { "false" }
    if ($UseSentry) {
        Write-Host "==> Building sentry-native..."
        & powershell -NoProfile -ExecutionPolicy Bypass -File "misc\windows\build_sentry_native.ps1" -Platform x64 -Configuration "Release"
        if ($LASTEXITCODE -ne 0) { throw "build_sentry_native.ps1 failed" }
    }
    Write-Host "==> Building XR_3DA (Release | x64, UseSentry=$useSentryArg, GwBuildPlugins=false)..."
    & msbuild /m /t:XR_3DA /p:Configuration="Release" /p:Platform="x64" /p:UseSentry=$useSentryArg /p:GwBuildPlugins=false "src\engine.sln"
    if ($LASTEXITCODE -ne 0) { throw "msbuild failed" }

    # 9. Build Start-ZT.exe (GUI launcher stub, zero console window)
    Write-Host "==> Building Start-ZT.exe..."
    New-Item -ItemType Directory -Force -Path "res" | Out-Null
    & rc.exe /nologo /I . /fo "misc\windows\Start-ZT.res" "misc\windows\Start-ZT.rc"
    if ($LASTEXITCODE -ne 0) { throw "rc.exe failed" }
    & cl.exe /nologo /utf-8 /O2 /MT /W4 /EHsc /DUNICODE /D_UNICODE `
        "misc\windows\Start-ZT.cpp" "misc\windows\Start-ZT.res" `
        /Fe:"res\Start-ZT.exe" `
        /link /SUBSYSTEM:WINDOWS user32.lib kernel32.lib advapi32.lib
    if ($LASTEXITCODE -ne 0) { throw "cl.exe failed" }

    # 10. Collect output binaries
    $buildBin = Join-Path $WorkDir "bin\x64\Release"
    if (-not (Test-Path $buildBin)) {
        throw "Build output directory not found: $buildBin"
    }
    Write-Host "==> Collecting binaries into $OutDir..."
    if (Test-Path $OutDir) {
        Remove-Item -Recurse -Force $OutDir
    }
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    Get-ChildItem -Path $buildBin -File | Where-Object {
        ($_.Extension -eq ".exe" -or $_.Extension -eq ".dll") -and $_.Name -notlike "mfc*.dll"
    } | ForEach-Object {
        Copy-Item -Force $_.FullName -Destination $OutDir
    }
    Copy-Item -Force (Join-Path $WorkDir "res\Start-ZT.exe") -Destination $OutDir

    # 11. Validate required artifacts (Release uses shared DLLs, matching official Global War)
    foreach ($req in @("xrEngine.exe", "xrCore.dll", "xrEngine.dll", "xrGame.dll", "xrRender_R4.dll", "xrUICore.dll", "Start-ZT.exe", "SDL2.dll", "BugTrap.dll")) {
        $reqPath = Join-Path $OutDir $req
        if (-not (Test-Path $reqPath)) {
            throw "Required output binary missing: $reqPath"
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($CopyOutTo)) {
        Write-Host "==> Copying binaries to $CopyOutTo..."
        New-Item -ItemType Directory -Force -Path $CopyOutTo | Out-Null
        Get-ChildItem -Path $OutDir -File | ForEach-Object {
            Copy-Item -Force $_.FullName -Destination (Join-Path $CopyOutTo $_.Name)
        }
    }

    $files = Get-ChildItem -Path $OutDir -File
    $totalMb = [math]::Round((($files | Measure-Object -Property Length -Sum).Sum / 1MB), 2)
    Write-Host ""
    Write-Host "BUILD COMPLETE: $($files.Count) files ($totalMb MB) in $OutDir"
    if (-not [string]::IsNullOrWhiteSpace($CopyOutTo)) {
        Write-Host "Copied to: $CopyOutTo"
    }
    Write-Host ""
    Write-Host "Next step on macOS to pack GW-ZT-1.0.6-patch1-win64.zip:"
    Write-Host '  /opt/homebrew/bin/python3.14 "/Volumes/WD 512GB/gw-alt-ai-addon/tools/build_release.py" --win-bin-dir "/Volumes/WD 512GB/gw-alt-ai-addon/win64-bin" --macos-bin "/Volumes/WD 512GB/Global-War-Mac/macos-native/prebuilt/bin/xr_3da"'
}
finally {
    Pop-Location
}
