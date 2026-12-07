[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Source,
    [Parameter(Mandatory = $true)]
    [string]$Build,
    [switch]$NoArchive
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$src = (Resolve-Path $Source).Path
$text = [IO.File]::ReadAllText($src)
$utf8 = [Text.UTF8Encoding]::new($false)
$buildMatch = [regex]::Match($text, 'kBuild\s*=\s*"([^"]+)"')
if (-not $buildMatch.Success -or $buildMatch.Groups[1].Value -ne $Build) {
    throw "Source build does not match requested build $Build"
}

$when = Get-Date -Format "yyyy-MM-dd HH:mm"
$archive = Join-Path $root ("old\" + (Get-Date -Format "yyyy-MM-dd-HH-mm"))
if (-not $NoArchive) {
    New-Item -ItemType Directory -Force -Path $archive | Out-Null
    Copy-Item (Join-Path $root "Offsets.h") (Join-Path $archive "Offsets.h")
    Copy-Item (Join-Path $root "offsets.hpp") (Join-Path $archive "offsets.hpp")
    Copy-Item (Join-Path $root "offsets.json") (Join-Path $archive "offsets.json")
    $page = [IO.File]::ReadAllText((Join-Path $root "version.template.html")).Replace("__WHEN__", $when)
    [IO.File]::WriteAllText((Join-Path $archive "index.html"), $page, $utf8)
}

$banner = @"
#pragma once
/* rob run offsets
   updated: $when
   build: $Build
   source: VeoxDMA canonical memory reference
*/

"@
$body = $text -replace '(?s)^#pragma once\s*', ''
$body = $body -replace '(?m)^\s*namespace\s+rr\s*\{', 'namespace off {'
$hpp = $banner + $body
[IO.File]::WriteAllText((Join-Path $root "offsets.hpp"), $hpp, $utf8)
[IO.File]::WriteAllText((Join-Path $root "Offsets.h"), $hpp, $utf8)

$rx = [regex]'(?m)^namespace\s+(\w+)\s*\{\s*$|inline\s+constexpr\s+(?:std::uintptr_t|std::uint(?:8|32|64)_t|int|float)\s+(\w+)\s*=\s*([^;]+);(?:\s*//\s*(.*))?'
$offs = [ordered]@{}
$scope = "root"
foreach ($m in $rx.Matches($text)) {
    if ($m.Groups[1].Success) { $scope = $m.Groups[1].Value; continue }
    $note = if ($m.Groups[4].Success) { $m.Groups[4].Value.Trim() } else { "" }
    $offs["$scope.$($m.Groups[2].Value)"] = [ordered]@{
        value = $m.Groups[3].Value.Trim()
        note = $note
    }
}
$doc = [ordered]@{
    Game = "Rob Run"
    Build = $Build
    "Dumped At" = $when
    "Dumped With" = "VeoxDMA canonical memory reference"
    "Total Offsets" = $offs.Count
    Offsets = $offs
}
[IO.File]::WriteAllText((Join-Path $root "offsets.json"), ($doc | ConvertTo-Json -Depth 6), $utf8)
$flat = [ordered]@{}
foreach ($name in $offs.Keys) {
    $raw = ([string]$offs[$name].value) -replace '(?i)(?:ull|ul|u|l)$', ''
    if ($raw.StartsWith("0x") -or $raw.StartsWith("0X")) {
        $flat[$name] = [uint64]::Parse($raw.Substring(2), [Globalization.NumberStyles]::AllowHexSpecifier)
    } elseif ($raw -notmatch '[A-Za-z.]') {
        $flat[$name] = [int64]$raw
    }
}
$api = [ordered]@{
    game = "Rob Run"
    build = $Build
    active = $true
    dumped_at = $when
    count = $flat.Count
    offsets = $flat
}
$apiDir = Join-Path $root "api"
New-Item -ItemType Directory -Force -Path $apiDir | Out-Null
[IO.File]::WriteAllText((Join-Path $apiDir "offsets.json"), ($api | ConvertTo-Json -Depth 6), $utf8)

$archivePages = Get-ChildItem (Join-Path $root "old") -Directory | ForEach-Object {
    $oldJson = Join-Path $_.FullName "offsets.json"
    if (-not (Test-Path $oldJson)) { return }
    $old = [IO.File]::ReadAllText($oldJson) | ConvertFrom-Json
    [ordered]@{
        id = $_.Name
        title = [string]$old."Dumped At"
        total = [int]$old."Total Offsets"
        note_en = "previous active dump"
        note_ru = "previous active dump"
    }
} | Sort-Object { $_.title } -Descending
[IO.File]::WriteAllText((Join-Path $root "old\versions.json"), ($archivePages | ConvertTo-Json -Depth 4), $utf8)
Write-Host ("sdk {0} offsets, build {1}, updated {2}" -f $offs.Count, $Build, $when)
