param(
    [string]$Packages = (Join-Path $env:LOCALAPPDATA 'BalatroTournament'),
    [string]$Output = (Join-Path $PSScriptRoot 'dist')
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$launcher = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Play.cmd') -Raw
$version = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Duel\Duel.json') -Raw | ConvertFrom-Json).version
$files = [ordered]@{}
foreach ($file in 'Play.cmd','README.md','MultiplayerPvP\LICENSE.md') {
    $files[$file] = Join-Path $PSScriptRoot $file
}

# Use the same allowlist and checksums as the single-file installer.
$list = [regex]::Match($launcher, '(?s)\$files = @\((.*?)\)').Groups[1].Value
foreach ($entry in [regex]::Matches($list, "'((?:Duel|MultiplayerPvP)\\[^']+\.(?:lua|json))'")) {
    $file = $entry.Groups[1].Value
    $files[$file] = Join-Path $PSScriptRoot $file
}
$archives = [regex]::Matches($launcher, "Name = '([^']+)'; Hash = '([A-F0-9]{64})'")
if ($archives.Count -ne 4 -or -not $files['Duel\scene.lua'] -or -not $files['MultiplayerPvP\pvp_api\duel.lua']) {
    throw 'Unexpected package manifest in Play.cmd.'
}
foreach ($archive in $archives) {
    $name = $archive.Groups[1].Value + '.zip'
    $path = Join-Path $Packages $name
    if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $archive.Groups[2].Value) {
        throw "Package checksum mismatch: $name"
    }
    $files["packages\$name"] = $path
}
New-Item -ItemType Directory -Force -Path $Output | Out-Null
$dest = Join-Path $Output "Duel-PC-$version.zip"
$temp = Join-Path $Output ([guid]::NewGuid().ToString('N') + '.zip')
try {
    $zip = [IO.Compression.ZipFile]::Open($temp, 'Create')
    try {
        foreach ($file in $files.Keys) {
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $files[$file], $file.Replace('\','/')) | Out-Null
        }
    } finally {
        $zip.Dispose()
    }
    Move-Item -LiteralPath $temp -Destination $dest -Force
    Get-FileHash -LiteralPath $dest -Algorithm SHA256
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp }
}
