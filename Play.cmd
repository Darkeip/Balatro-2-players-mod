@echo off
setlocal
set "BALATRO_LAUNCHER=%~f0"
set "BALATRO_MODE=%~1"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -Command "$ErrorActionPreference='Stop'; $env:PSModulePath=(Join-Path $PSHOME 'Modules'); try { $body=(Get-Content -LiteralPath $env:BALATRO_LAUNCHER -Raw) -split '(?m)^# POWERSHELL\r?$',2; & ([scriptblock]::Create($body[1])) } catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }"
if errorlevel 1 (
    pause
    exit /b 1
)
exit /b 0
# POWERSHELL

function Find-Balatro {
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if (-not $steam) { throw 'Install Steam and sign in first.' }
    $libraries = @($steam)
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        foreach ($entry in [regex]::Matches((Get-Content -LiteralPath $vdf -Raw), '(?m)^\s*"path"\s+"([^"]+)"')) {
            $libraries += $entry.Groups[1].Value.Replace('\\', '\')
        }
    }
    foreach ($library in $libraries | Select-Object -Unique) {
        $manifest = Join-Path $library 'steamapps\appmanifest_2379780.acf'
        if (-not (Test-Path -LiteralPath $manifest)) { continue }
        $entry = [regex]::Match((Get-Content -LiteralPath $manifest -Raw), '"installdir"\s+"([^"]+)"')
        if (-not $entry.Success) { continue }
        $game = Join-Path $library ('steamapps\common\' + $entry.Groups[1].Value)
        if (Test-Path -LiteralPath (Join-Path $game 'Balatro.exe')) { return $game }
    }
    throw 'Install Balatro from your Steam Library, then run Play.cmd again.'
}

function Expand-Package($package, $cache, $target) {
    $zip = Join-Path $cache ($package.Name + '.zip')
    $valid = (Test-Path -LiteralPath $zip) -and (Get-FileHash -LiteralPath $zip).Hash -eq $package.Hash
    if (-not $valid) {
        Write-Host "Downloading $($package.Name)..."
        foreach ($mirror in 'ccdn', 'gcdn') {
            $url = "https://$mirror.thunderstore.io/live/repository/packages/$($package.Name).zip"
            & curl.exe --fail --silent --show-error --location --max-time 60 --output $zip $url
            if ($LASTEXITCODE -eq 0 -and (Get-FileHash -LiteralPath $zip).Hash -eq $package.Hash) {
                $valid = $true
                break
            }
        }
    }
    if (-not $valid) { throw "Could not download a verified copy of $($package.Name)." }
    Expand-Archive -LiteralPath $zip -DestinationPath $target
}

function Install-PvP($game, $cache) {
    $packages = @(
        @{ Name = 'Thunderstore-lovely-0.10.0'; Hash = '6B925211ABCD0DF90137DA403ABA70FB885E64CFCB27C4E7B67F8A4286E518DF' }
        @{ Name = 'Steamodded-Steamodded-26.1002.0'; Hash = '1B2F9ACA945E87535A2C8C2CD1407D10ED579349EDD7F456DC29F7EA2857BEE4'; Folder = 'Steamodded' }
        @{ Name = 'BalatroMultiplayer-MultiplayerAPI-1.0.9'; Hash = '8C5FEC62108B48B1F61584825F3B82EF07AB15876016FA95A61B28C8C9FE3199'; Folder = 'MultiplayerAPI' }
        @{ Name = 'BalatroMultiplayer-MultiplayerPvP-1.0.9'; Hash = '69C50E0E874C8BF3E33E689B78F0E3E06612F896A127ED3C7583D7BCB9119601'; Folder = 'MultiplayerPvP' }
    )
    $mods = Join-Path $env:APPDATA 'Balatro\Mods'
    $dll = Join-Path $game 'winmm.dll'
    $receipt = Join-Path $cache 'installed.txt'
    $versions = $game + '|' + ($packages.Name -join '|')
    if ((Test-Path -LiteralPath $receipt) -and (Get-Content -LiteralPath $receipt -Raw).Trim() -eq $versions) {
        $missing = $packages | Where-Object { $_.Folder -and -not (Test-Path -LiteralPath (Join-Path $mods $_.Folder)) }
        if (-not $missing -and (Test-Path -LiteralPath $dll)) { return }
    }
    if (Get-Process Balatro -ErrorAction SilentlyContinue) { throw 'Close Balatro before installing the PvP mods.' }
    if (Test-Path -LiteralPath (Join-Path $game 'version.dll')) { throw 'An existing version.dll was found beside Balatro.exe. Move the old Lovely injector out of that folder before installing Lovely 0.10.' }
    $stage = Join-Path $cache ('stage-' + [guid]::NewGuid().ToString('N'))
    $backup = Join-Path $cache ('backup-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
    try {
        foreach ($package in $packages) { Expand-Package $package $cache (Join-Path $stage $package.Name) }
        New-Item -ItemType Directory -Force -Path $mods, $backup | Out-Null
        $ids = @('Steamodded', 'Multiplayer', 'MultiplayerAPI', 'MultiplayerPvP')
        $previous = foreach ($directory in Get-ChildItem -LiteralPath $mods -Directory) {
            foreach ($metadata in Get-ChildItem -LiteralPath $directory.FullName -Filter '*.json' -File) {
                try { $id = (Get-Content -LiteralPath $metadata.FullName -Raw | ConvertFrom-Json).id } catch { continue }
                if ($ids -contains $id) { $directory; break }
            }
        }
        foreach ($directory in $previous) { Move-Item -LiteralPath $directory.FullName -Destination $backup }
        foreach ($package in $packages) {
            $source = Join-Path $stage $package.Name
            if ($package.Folder) {
                $target = Join-Path $mods $package.Folder
                if (Test-Path -LiteralPath $target) { Move-Item -LiteralPath $target -Destination $backup }
                Move-Item -LiteralPath $source -Destination $target
            } else {
                if (Test-Path -LiteralPath $dll) { Copy-Item -LiteralPath $dll -Destination $backup }
                Copy-Item -LiteralPath (Join-Path $source 'winmm.dll') -Destination $dll -Force
            }
        }
        Set-Content -LiteralPath $receipt -Value $versions -Encoding UTF8
        Write-Host 'PvP installed.'
    } finally {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    }
}

function Get-StreamKey($secret, $purpose) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes("balatro-tournament-v1/${purpose}/$secret")
        return [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '').Substring(0, 24).ToLowerInvariant()
    } finally { $sha.Dispose() }
}

function Find-Window($processName, $profile = '', $timeout = 20) {
    $end = [datetime]::UtcNow.AddSeconds($timeout)
    do {
        if ($processName -eq 'Balatro') {
            # Lovely can own the process's reported main window.
            $window = [MatchWindows]::FindWindow([NullString]::Value, 'Balatro')
            if ($window -ne [IntPtr]::Zero) { return $window }
            Start-Sleep -Milliseconds 500
            continue
        }
        foreach ($process in Get-Process -Name $processName -ErrorAction SilentlyContinue) {
            if ($process.MainWindowHandle -eq [IntPtr]::Zero) { continue }
            if ($profile) {
                $info = Get-CimInstance Win32_Process -Filter "ProcessId = $($process.Id)"
                if ($info.CommandLine -notlike "*$profile*") { continue }
            }
            return $process.MainWindowHandle
        }
        Start-Sleep -Milliseconds 250
    } while ([datetime]::UtcNow -lt $end)
    if ($processName -eq 'Balatro') {
        throw 'Steam did not open the Balatro window. Check Steam for a cloud sync or sign-in prompt, then run Play.cmd again.'
    }
    throw "Could not find the $processName window."
}

function Start-SideBySide($cache) {
    Write-Host '[H] Host the screen share    [J] Join a friend'
    do { $choice = (Read-Host 'H / J').Trim().ToUpperInvariant() } until ($choice -in 'H','J')
    if ($choice -eq 'H') {
        $secret = [guid]::NewGuid().ToString('N')
        Write-Host "Send this screen-share code to your friend: $secret"
        Set-Clipboard -Value $secret
        $own = 'host'; $other = 'guest'
    } else {
        do { $secret = (Read-Host 'Paste the screen-share code').Trim().ToLowerInvariant() } until ($secret -match '^[0-9a-f]{32}$')
        $own = 'guest'; $other = 'host'
    }
    $push = Get-StreamKey $secret $own
    $view = Get-StreamKey $secret $other
    $password = Get-StreamKey $secret 'password'
    $sender = "https://vdo.ninja/?push=$push&password=$password&screenshare2&autostart&novideo&noaudio"
    $viewer = "https://vdo.ninja/?view=$view&password=$password&cleanoutput&muted"

    $edge = Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'
    $chrome = Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'
    $browser = @($edge, $chrome, (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')) |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $browser) { throw 'Install Edge or Chrome for the opponent view.' }
    $processName = [IO.Path]::GetFileNameWithoutExtension($browser)
    $profile = Join-Path $cache 'OpponentView'
    Start-Process -FilePath $browser -ArgumentList @('--new-window', "`"$sender`"")
    Write-Host 'In the browser, share the Balatro window. In Balatro, select Windowed mode.'
    [void](Read-Host 'Press Enter here when the game is windowed and the share has started')
    Start-Process -FilePath $browser -ArgumentList @("--user-data-dir=`"$profile`"", "--app=`"$viewer`"", '--no-first-run')
    $enemyWindow = Find-Window $processName $profile
    $gameWindow = Find-Window 'Balatro'
    Add-Type -AssemblyName System.Windows.Forms
    [void][MatchWindows]::SetProcessDPIAware()
    $area = [Windows.Forms.Screen]::FromHandle($gameWindow).WorkingArea
    $gameWidth = [int][Math]::Floor($area.Width * 2 / 3)
    foreach ($window in $gameWindow, $enemyWindow) { [void][MatchWindows]::ShowWindow($window, 9) }
    [void][MatchWindows]::MoveWindow($gameWindow, $area.X, $area.Y, $gameWidth, $area.Height, $true)
    [void][MatchWindows]::MoveWindow($enemyWindow, ($area.X + $gameWidth), $area.Y, ($area.Width - $gameWidth), $area.Height, $true)
}

$game = Find-Balatro
$cache = Join-Path $env:LOCALAPPDATA 'BalatroTournament'
New-Item -ItemType Directory -Force -Path $cache | Out-Null
Install-PvP $game $cache
if ($env:BALATRO_MODE -eq '-InstallOnly') { return }

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class MatchWindows {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string className, string title);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
}
'@

if (-not (Get-Process Balatro -ErrorAction SilentlyContinue)) {
    Write-Host 'Opening Balatro through Steam. Check Steam if it asks about cloud sync.'
    Start-Process 'steam://run/2379780'
}
[void](Find-Window 'Balatro' -timeout 90)
Write-Host 'Balatro is open. Check that Multiplayer shows an online status before starting a match.'
Write-Host 'If it shows Steam Ticket Failed, wait for Steam to reconnect, then use Retry Connection in Balatro.'

if ($env:BALATRO_MODE -ne '-GameOnly') { Start-SideBySide $cache }
