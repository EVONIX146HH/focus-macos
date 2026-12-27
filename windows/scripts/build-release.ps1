[CmdletBinding()]
param(
    [string]$OutputDirectory = 'dist',
    [string]$ExpectedVersion = '',
    [string]$InnoSetupCompiler = '',
    [switch]$VerifyInstaller,
    [switch]$VerifyInstallerIsolated,
    [string]$PreviousExecutable = ''
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$windowsRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$output = [IO.Path]::GetFullPath($OutputDirectory)
$work = Join-Path ([IO.Path]::GetTempPath()) "luma-release-$([Guid]::NewGuid().ToString('N'))"
$target = 'x86_64-pc-windows-msvc'
if ($VerifyInstaller -and $VerifyInstallerIsolated) { throw 'Choose one installer verification mode.' }
if ($PreviousExecutable -and !$VerifyInstallerIsolated) { throw 'PreviousExecutable is for isolated upgrade verification.' }
if ($PreviousExecutable) { $PreviousExecutable = (Resolve-Path -LiteralPath $PreviousExecutable).Path }

function Assert-NativeSuccess([string]$Operation) {
    if ($LASTEXITCODE -ne 0) { throw "$Operation failed with exit code $LASTEXITCODE." }
}

function Assert-Executable([string]$Path, [string]$Version) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 256 -or $bytes[0] -ne 0x4d -or $bytes[1] -ne 0x5a) {
        throw "Invalid PE executable: $Path"
    }
    $offset = [BitConverter]::ToInt32($bytes, 0x3c)
    if ($offset -lt 0 -or $offset + 94 -gt $bytes.Length -or
        [BitConverter]::ToUInt32($bytes, $offset) -ne 0x4550 -or
        [BitConverter]::ToUInt16($bytes, $offset + 4) -ne 0x8664 -or
        [BitConverter]::ToUInt16($bytes, $offset + 24) -ne 0x20b -or
        [BitConverter]::ToUInt16($bytes, $offset + 24 + 68) -ne 2) {
        throw "Expected a native x64 Windows GUI executable: $Path"
    }
    $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
    if ($info.ProductName -ne 'Luma' -or $info.ProductVersion -ne $Version) {
        throw "Unexpected executable metadata: $($info.ProductName) $($info.ProductVersion)"
    }
}

function Invoke-Smoke([string]$Executable, [string]$Report) {
    $process = Start-Process -FilePath $Executable -ArgumentList @('--verify-release', "`"$Report`"") -PassThru
    if (!$process.WaitForExit(30000)) {
        $process.Kill()
        throw "Windows release self-check timed out: $Executable"
    }
    if (Test-Path -LiteralPath $Report) { Get-Content -LiteralPath $Report }
    if ($process.ExitCode -ne 0 -or !(Test-Path -LiteralPath $Report)) {
        throw "Windows release self-check failed ($($process.ExitCode)): $Executable"
    }
}

function Find-InnoSetup {
    if ($InnoSetupCompiler) { return (Resolve-Path -LiteralPath $InnoSetupCompiler).Path }
    $command = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $roots = @([Environment]::GetFolderPath('ProgramFilesX86'), [Environment]::GetFolderPath('ProgramFiles'),
        (Join-Path $env:LOCALAPPDATA 'Programs'))
    foreach ($root in $roots) {
        foreach ($name in @('Inno Setup 6', 'Inno Setup 7')) {
            $candidate = Join-Path $root "$name\ISCC.exe"
            if (Test-Path -LiteralPath $candidate) { return $candidate }
        }
    }
    throw 'Install Inno Setup 6.3+ or specify -InnoSetupCompiler.'
}

function Write-Notices($Metadata, $Package, [string]$Destination) {
    $packages = @{}
    foreach ($dependency in $Metadata.packages) { $packages[$dependency.id] = $dependency }
    $nodes = @{}
    foreach ($node in $Metadata.resolve.nodes) { $nodes[$node.id] = $node }
    $visited = [Collections.Generic.HashSet[string]]::new()
    $queue = [Collections.Generic.Queue[string]]::new()
    $queue.Enqueue($Package.id)
    while ($queue.Count -gt 0) {
        $id = $queue.Dequeue()
        if (!$visited.Add($id)) { continue }
        foreach ($dependency in $nodes[$id].deps) {
            if (@($dependency.dep_kinds | Where-Object { $null -eq $_.kind }).Count -gt 0) {
                $queue.Enqueue($dependency.pkg)
            }
        }
    }
    $text = [Text.StringBuilder]::new()
    [void]$text.AppendLine('Luma for Windows — third-party notices')
    [void]$text.AppendLine('SQLite is in the public domain: https://sqlite.org/copyright.html')
    [void]$text.AppendLine('Rust standard library: https://www.rust-lang.org/policies/licenses')
    $runtimePackages = $visited | Where-Object { $_ -ne $Package.id } | ForEach-Object { $packages[$_] } | Sort-Object name, version
    foreach ($dependency in $runtimePackages) {
        [void]$text.AppendLine()
        [void]$text.AppendLine("=== $($dependency.name) $($dependency.version) ($($dependency.license)) ===")
        $directory = Split-Path -Parent $dependency.manifest_path
        $licenses = Get-ChildItem -LiteralPath $directory -File | Where-Object {
            $_.Name -match '^(LICENSE|COPYING|NOTICE|COPYRIGHT|UNLICENSE)([-._].*)?$'
        } | Sort-Object Name
        foreach ($license in $licenses) {
            [void]$text.AppendLine($license.Name)
            [void]$text.AppendLine([IO.File]::ReadAllText($license.FullName))
        }
    }
    $sysroot = (& rustc --print sysroot).Trim()
    Assert-NativeSuccess 'Determine Rust sysroot'
    foreach ($name in @('LICENSE-APACHE', 'LICENSE-MIT', 'COPYRIGHT')) {
        $path = Join-Path $sysroot "share\doc\rust\$name"
        if (Test-Path -LiteralPath $path) {
            [void]$text.AppendLine()
            [void]$text.AppendLine("=== Rust $name ===")
            [void]$text.AppendLine([IO.File]::ReadAllText($path))
        }
    }
    [IO.File]::WriteAllText($Destination, $text.ToString(), [Text.UTF8Encoding]::new($false))
}

function Install-VerifiedCopy([string]$Installer, [string]$Hash, [string]$Version, [string]$InstallDirectory,
    [string]$Registration, [string]$AppName) {
    $log = Join-Path $work "install-$Version.log"
    $install = Start-Process -FilePath $Installer -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART',
        '/SP-', '/TASKS=""', "/DIR=`"$InstallDirectory`"", "/LOG=`"$log`"") -Wait -PassThru -WindowStyle Hidden
    if ($install.ExitCode -ne 0) {
        if (Test-Path $log) { Get-Content $log -Tail 50 }
        throw "Installer verification failed with exit code $($install.ExitCode)."
    }
    $installed = Join-Path $InstallDirectory 'Luma.exe'
    Assert-Executable $installed $Version
    if ((Get-FileHash $installed -Algorithm SHA256).Hash -ne $Hash) { throw 'Installed executable hash differs from the release build.' }
    foreach ($file in @('unins000.exe', 'README.txt', 'THIRD-PARTY-NOTICES.txt')) {
        if (!(Test-Path -LiteralPath (Join-Path $InstallDirectory $file))) { throw "Installer did not provide $file." }
    }
    $registeredVersion = (Get-ItemProperty -LiteralPath $Registration).DisplayVersion
    if ($registeredVersion -ne $Version) { throw "Installed registration has version $registeredVersion instead of $Version." }
    $shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) "$AppName.lnk"
    if (!(Test-Path -LiteralPath $shortcut)) { throw "Start menu shortcut is missing: $shortcut" }
    Invoke-Smoke $installed (Join-Path $work "installed-$Version-smoke.txt")
}

function Invoke-InstallerCheck([string]$Installer, [string]$Hash, [string]$Version,
    [string]$AppId = '{EA6356B0-10D1-45C0-B167-35C5CBEA0BB7}', [string]$AppName = 'Luma',
    [string]$PreviousInstaller = '', [string]$PreviousHash = '', [string]$PreviousVersion = '') {
    # This check is intended for a clean Windows CI machine, never over an
    # existing installation or personal data.
    $registered = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\${AppId}_is1"
    if (Test-Path $registered) { throw 'Luma is already installed. Use a disposable Windows environment for -VerifyInstaller.' }
    $installDirectory = Join-Path $work 'installed'
    $installed = Join-Path $installDirectory 'Luma.exe'
    $uninstaller = Join-Path $installDirectory 'unins000.exe'
    $shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) "$AppName.lnk"
    if (Test-Path -LiteralPath $shortcut) { throw "Existing shortcut would be replaced: $shortcut" }
    try {
        if ($PreviousInstaller) {
            Install-VerifiedCopy $PreviousInstaller $PreviousHash $PreviousVersion $installDirectory $registered $AppName
        }
        Install-VerifiedCopy $Installer $Hash $Version $installDirectory $registered $AppName
        if ($PreviousInstaller) { Write-Host "Installer upgrade from $PreviousVersion to $Version verified." }
    } finally {
        if (Test-Path $uninstaller) {
            $uninstall = Start-Process -FilePath $uninstaller -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') -Wait -PassThru
            if ($uninstall.ExitCode -ne 0) { throw "Uninstall verification failed with exit code $($uninstall.ExitCode)." }
            if (Test-Path $installed) { throw 'Uninstaller left the executable installed.' }
            if (Test-Path $registered) { throw 'Uninstaller left its application registration.' }
            if (Test-Path -LiteralPath $shortcut) { throw 'Uninstaller left its Start menu shortcut.' }
        }
    }
    Write-Host 'Installer install, self-check and uninstall verified.'
}

New-Item -ItemType Directory -Path $work | Out-Null
$success = $false
Push-Location $windowsRoot
try {
    $metadata = & cargo metadata --format-version 1 --locked --filter-platform $target | ConvertFrom-Json
    Assert-NativeSuccess 'Resolve Cargo metadata'
    $package = $metadata.packages | Where-Object name -eq 'luma-windows' | Select-Object -First 1
    if (!$package) { throw 'Could not resolve the Luma package.' }
    $version = $package.version
    if ($ExpectedVersion -and $version -ne $ExpectedVersion) { throw "Expected version $ExpectedVersion but found $version." }
    $base = "Luma-$version-Windows-x64"
    $installer = Join-Path $output "$base-Setup.exe"
    $zip = Join-Path $output "$base.zip"
    $checksums = Join-Path $output 'SHA256SUMS-windows.txt'
    foreach ($file in @($installer, $zip, $checksums)) {
        if (Test-Path -LiteralPath $file) { throw "Release output already exists: $file" }
    }
    $compiler = Find-InnoSetup
    & cargo fmt --check
    Assert-NativeSuccess 'Formatting check'
    & cargo test --locked --target $target
    Assert-NativeSuccess 'Windows tests'
    & cargo build --release --locked --target $target
    Assert-NativeSuccess 'Windows release build'

    $executable = Join-Path $metadata.target_directory "$target\release\luma-windows.exe"
    Assert-Executable $executable $version
    Invoke-Smoke $executable (Join-Path $work 'build-smoke.txt')
    $hash = (Get-FileHash $executable -Algorithm SHA256).Hash
    $stage = Join-Path $work 'stage'
    New-Item -ItemType Directory -Path $stage | Out-Null
    Copy-Item -LiteralPath $executable -Destination (Join-Path $stage 'Luma.exe')
    Write-Notices $metadata $package (Join-Path $stage 'THIRD-PARTY-NOTICES.txt')
    @"
Luma $version for Windows x64

Run Luma.exe on Windows 10 version 2004 or later. Luma opens the desktop timer.
Use the top icons to access analytics, history and settings in a separate workspace while keeping the timer open.
The notification-area icon offers background controls and access to the timer.
Projects, history and preferences are saved in %LOCALAPPDATA%\Luma\focus.sqlite3.
"@ | Set-Content -LiteralPath (Join-Path $stage 'README.txt') -Encoding utf8

    New-Item -ItemType Directory -Path $output -Force | Out-Null
    & $compiler "/DAppVersion=$version" "/DStageDir=$stage" "/DOutputDir=$output" (Join-Path $windowsRoot 'installer\luma.iss')
    Assert-NativeSuccess 'Inno Setup'
    if (!(Test-Path -LiteralPath $installer)) { throw 'Installer compiler did not produce the expected executable.' }
    Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -CompressionLevel Optimal
    $extracted = Join-Path $work 'portable'
    Expand-Archive -LiteralPath $zip -DestinationPath $extracted
    $portable = Join-Path $extracted 'Luma.exe'
    Assert-Executable $portable $version
    if ((Get-FileHash $portable -Algorithm SHA256).Hash -ne $hash) { throw 'Portable archive failed executable hash verification.' }
    Invoke-Smoke $portable (Join-Path $work 'portable-smoke.txt')
    if ($VerifyInstaller) { Invoke-InstallerCheck $installer $hash $version }
    if ($VerifyInstallerIsolated) {
        $isolated = Join-Path $work 'isolated-installer'
        New-Item -ItemType Directory -Path $isolated | Out-Null
        & $compiler '/DVerificationInstall=1' "/DAppVersion=$version" "/DStageDir=$stage" "/DOutputDir=$isolated" (Join-Path $windowsRoot 'installer\luma.iss')
        Assert-NativeSuccess 'Isolated installer compiler'
        $oldInstaller = ''
        $oldHash = ''
        $oldVersion = ''
        if ($PreviousExecutable) {
            $oldVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo($PreviousExecutable).ProductVersion
            Assert-Executable $PreviousExecutable $oldVersion
            if ([version]$oldVersion -ge [version]$version) { throw 'Previous executable must be older than the release candidate.' }
            $oldHash = (Get-FileHash -LiteralPath $PreviousExecutable -Algorithm SHA256).Hash
            $oldStage = Join-Path $work 'previous-stage'
            New-Item -ItemType Directory -Path $oldStage | Out-Null
            Copy-Item -LiteralPath $PreviousExecutable -Destination (Join-Path $oldStage 'Luma.exe')
            Copy-Item -LiteralPath (Join-Path $stage 'README.txt'), (Join-Path $stage 'THIRD-PARTY-NOTICES.txt') -Destination $oldStage
            & $compiler '/DVerificationInstall=1' "/DAppVersion=$oldVersion" "/DStageDir=$oldStage" "/DOutputDir=$isolated" (Join-Path $windowsRoot 'installer\luma.iss')
            Assert-NativeSuccess 'Previous isolated installer compiler'
            $oldInstaller = Join-Path $isolated "Luma-$oldVersion-Windows-x64-Setup.exe"
        }
        Invoke-InstallerCheck (Join-Path $isolated "$base-Setup.exe") $hash $version `
            '{BEC8B954-1377-45A3-AD20-1D334BA4FD55}' 'Luma Verification' $oldInstaller $oldHash $oldVersion
    }

    @($installer, $zip) | ForEach-Object {
        "$((Get-FileHash $_ -Algorithm SHA256).Hash.ToLowerInvariant())  $([IO.Path]::GetFileName($_))"
    } | Set-Content -LiteralPath $checksums -Encoding ascii
    Write-Host "Verified Windows release assets in $output"
    Get-ChildItem -LiteralPath $output | Select-Object Name, Length
    $success = $true
} finally {
    Pop-Location
    if ($success) { Remove-Item -LiteralPath $work -Recurse -Force }
    else { Write-Host "Release verification files retained in $work" }
}
