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
    $beside = Split-Path -Parent $env:BALATRO_LAUNCHER
    if (Test-Path -LiteralPath (Join-Path $beside 'Balatro.exe') -PathType Leaf) { return $beside }
    if (Test-Path -LiteralPath (Join-Path $beside 'Balatro\Balatro.exe') -PathType Leaf) { return (Join-Path $beside 'Balatro') }
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    $libraries = @()
    if ($steam) {
        $libraries += $steam
        $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    }
    if ($steam -and (Test-Path -LiteralPath $vdf)) {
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
        if (Test-Path -LiteralPath (Join-Path $game 'Balatro.exe')) {
            $script:steamGame = $true
            return $game
        }
    }
    Add-Type -AssemblyName System.Windows.Forms
    $picker = New-Object System.Windows.Forms.OpenFileDialog
    $picker.Title = 'Select your installed Balatro.exe'
    $picker.Filter = 'Balatro|Balatro.exe'
    if ($picker.ShowDialog() -ne 'OK' -or [IO.Path]::GetFileName($picker.FileName) -ne 'Balatro.exe') {
        throw 'Select the installed game to continue.'
    }
    return (Split-Path -Parent $picker.FileName)
}

function Expand-Package($package, $cache, $target) {
    $zip = Join-Path $cache ($package.Name + '.zip')
    $bundle = Join-Path (Split-Path -Parent $env:BALATRO_LAUNCHER) ('packages\' + $package.Name + '.zip')
    if ((Test-Path -LiteralPath $bundle) -and (Get-FileHash -LiteralPath $bundle).Hash -eq $package.Hash) {
        $zip = $bundle
    }
    $valid = (Test-Path -LiteralPath $zip) -and (Get-FileHash -LiteralPath $zip).Hash -eq $package.Hash
    if (-not $valid) {
        Write-Host "Downloading $($package.Name)..."
        foreach ($mirror in 'ccdn', 'gcdn') {
            $url = "https://$mirror.thunderstore.io/live/repository/packages/$($package.Name).zip"
            & curl.exe --fail --silent --show-error --location --retry 2 --retry-all-errors --connect-timeout 10 --max-time 60 --output $zip $url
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
    $mods = $env:LOVELY_MOD_DIR
    $dll = Join-Path $game 'winmm.dll'
    $receipt = Join-Path $cache 'desktop-installed.txt'
    $versions = $packages.Name -join '|'
    if ((Test-Path -LiteralPath $receipt) -and (Get-Content -LiteralPath $receipt -Raw).Trim() -eq $versions) {
        $missing = $packages | Where-Object { $_.Folder -and -not (Test-Path -LiteralPath (Join-Path $mods $_.Folder)) }
        if (-not $missing) {
            if (Test-Path -LiteralPath "$dll.duel") { return }
            # A second game directory only needs its own loader.
            $packages = @($packages[0])
        }
    }
    $stage = Join-Path $cache ('stage-' + [guid]::NewGuid().ToString('N'))
    $backup = Join-Path $cache ('backup-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
    try {
        foreach ($package in $packages) { Expand-Package $package $cache (Join-Path $stage $package.Name) }
        New-Item -ItemType Directory -Force -Path $mods | Out-Null
        foreach ($package in $packages) {
            $source = Join-Path $stage $package.Name
            if ($package.Folder) {
                # Thunderstore's manifest is not a Steamodded mod definition.
                $manifest = Join-Path $source 'manifest.json'
                if (Test-Path -LiteralPath $manifest) { Remove-Item -LiteralPath $manifest }
                $target = Join-Path $mods $package.Folder
                if (Test-Path -LiteralPath $target) {
                    New-Item -ItemType Directory -Force -Path $backup | Out-Null
                    Move-Item -LiteralPath $target -Destination $backup
                }
                Move-Item -LiteralPath $source -Destination $target
            } else {
                if (-not (Test-Path -LiteralPath $dll)) {
                    Copy-Item -LiteralPath (Join-Path $source 'winmm.dll') -Destination "$dll.duel" -Force
                }
            }
        }
        Set-Content -LiteralPath $receipt -Value $versions -Encoding UTF8
        Write-Host 'PvP installed.'
    } finally {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    }
}

function Install-Duel($cache) {
    $root = Split-Path -Parent $env:BALATRO_LAUNCHER
    $mods = $env:LOVELY_MOD_DIR
    $files = @(
        'MultiplayerPvP\pvp_api\duel.lua',
        'MultiplayerPvP\ui\lobby\controls.lua',
        'MultiplayerPvP\ui\lobby\mode_banner.lua',
        'MultiplayerPvP\ui\lobby\options\_widgets.lua',
        'MultiplayerPvP\ui\lobby\options\screen.lua',
        'MultiplayerPvP\ui\lobby\options\actions.lua',
        'MultiplayerPvP\lib\lobby_settings.lua',
        'MultiplayerPvP\ui\game\game_state.lua',
        'MultiplayerPvP\lib\phantom.lua',
        'Duel\Duel.json', 'Duel\main.lua', 'Duel\link.lua', 'Duel\board.lua', 'Duel\relay.lua',
        'Duel\seat.lua', 'Duel\web.lua', 'Duel\options.lua', 'Duel\scene.lua', 'Duel\localization\ru.lua'
    )
    if (-not (Test-Path -LiteralPath (Join-Path $root 'Duel\Duel.json'))) {
        $version = '9840408b6b6da9d122e9616dd53f1bbb99f63c2d'
        $root = Join-Path $cache "Balatro-2-players-mod-$version"
        $missing = $files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_)) }
        if ($missing) {
            $url = "https://codeload.github.com/Darkeip/Balatro-2-players-mod/zip/$version"
            $archive = Join-Path $cache "$version.zip"
            & curl.exe -fLsS --retry 3 --retry-all-errors --connect-timeout 10 --max-time 60 -o $archive $url
            if ($LASTEXITCODE -ne 0) { throw 'GitHub unavailable. Download the repository ZIP, extract it and run Play.cmd.' }
            Expand-Archive -LiteralPath $archive -DestinationPath $cache -Force
        }
    }
    $changes = foreach ($file in $files) {
        $source = Join-Path $root $file
        $dest = Join-Path $mods $file
        if (-not (Test-Path -LiteralPath $source)) { throw "Missing $file. Extract the full ZIP first." }
        if (-not (Test-Path -LiteralPath $dest) -or (Get-FileHash -LiteralPath $source).Hash -ne (Get-FileHash -LiteralPath $dest).Hash) {
            $file
        }
    }
    if (-not $changes) { return }
    New-Item -ItemType Directory -Force -Path (Join-Path $mods 'Duel\localization') | Out-Null
    foreach ($file in $changes) {
        Copy-Item -LiteralPath (Join-Path $root $file) -Destination (Join-Path $mods $file) -Force
    }
}

# Keep the verified Lovely loader inactive between matches. Steam's files,
# account, licenses and launch options are never changed by this switch.
$lovelyHash = '6F707D32FF022F155584340BFB19CD93205CB47234E8BEC80CCFC747222DFEA2'
function Disable-DuelLoader($game) {
    $dll = Join-Path $game 'winmm.dll'
    if ((Test-Path -LiteralPath $dll) -and (Get-FileHash -LiteralPath $dll).Hash -eq $lovelyHash) {
        Rename-Item -LiteralPath $dll -NewName 'winmm.dll.duel'
    }
}

if ($env:BALATRO_MODE -eq '-WatchDuel') {
    $game = $env:BALATRO_DUEL_GAME
    $deadline = (Get-Date).AddSeconds(90)
    do {
        $games = Get-Process Balatro -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Join-Path $game 'Balatro.exe') }
        if ($games) { break }
        Start-Sleep -Milliseconds 300
    } while ((Get-Date) -lt $deadline)
    while ($games) {
        $games | Wait-Process -ErrorAction SilentlyContinue
        $games = Get-Process Balatro -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Join-Path $game 'Balatro.exe') }
    }
    Disable-DuelLoader $game
    return
}

$script:steamGame = $false
$game = Find-Balatro
$dll = Join-Path $game 'winmm.dll'
if (Get-Process Balatro -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Join-Path $game 'Balatro.exe') }) {
    throw 'Close this copy of Balatro before starting Duel.'
}
if (Test-Path -LiteralPath (Join-Path $game 'version.dll')) { throw 'An existing version.dll was found beside Balatro.exe. Move the old Lovely injector out of that folder before installing Lovely 0.10.' }
foreach ($path in @($dll, "$dll.duel")) {
    if ((Test-Path -LiteralPath $path) -and (Get-FileHash -LiteralPath $path).Hash -ne $lovelyHash) {
        throw "Already installed a different loader at $path. Leaving it unchanged."
    }
}
if ((Test-Path -LiteralPath $dll) -and (Test-Path -LiteralPath "$dll.duel")) { throw 'Two copies of Lovely found. Check the game directory.' }
Disable-DuelLoader $game
$cache = Join-Path $env:LOCALAPPDATA 'BalatroTournament'
$env:LOVELY_MOD_DIR = Join-Path $cache 'Desktop\Mods'
New-Item -ItemType Directory -Force -Path $cache | Out-Null
Install-PvP $game $cache
Install-Duel $cache
if ($env:BALATRO_MODE -eq '-InstallOnly') { return }
if ($script:steamGame -and -not (Get-Process steam -ErrorAction SilentlyContinue)) {
    $steamExe = (Get-ItemProperty 'HKCU:\Software\Valve\Steam').SteamExe
    Start-Process -FilePath $steamExe -ArgumentList '-silent' -WindowStyle Hidden
    $deadline = (Get-Date).AddSeconds(90)
    do {
        Start-Sleep -Seconds 1
        $active = (Get-ItemProperty 'HKCU:\Software\Valve\Steam\ActiveProcess' -ErrorAction SilentlyContinue).ActiveUser
    } while (-not $active -and (Get-Date) -lt $deadline)
    if (-not $active) { throw 'Sign in to Steam, then start Play.cmd again.' }
}
if ((Get-FileHash -LiteralPath "$dll.duel").Hash -ne $lovelyHash) { throw 'Invalid Lovely loader.' }
Rename-Item -LiteralPath "$dll.duel" -NewName 'winmm.dll'
try {
    $env:BALATRO_DUEL_GAME = $game
    $env:BALATRO_MODE = '-WatchDuel'
    $watch = '-NoLogo -NoProfile -Command "$ErrorActionPreference=''Stop''; $body=(Get-Content -LiteralPath $env:BALATRO_LAUNCHER -Raw) -split ''(?m)^# POWERSHELL\r?$'',2; & ([scriptblock]::Create($body[1]))"'
    Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden -ArgumentList $watch
    Start-Process -FilePath (Join-Path $game 'Balatro.exe') -WorkingDirectory $game -ArgumentList 'duelpc --disable-console'
} catch {
    Disable-DuelLoader $game
    throw
}
