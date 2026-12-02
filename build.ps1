[CmdletBinding()]
param(
    [string]$Version = '1.0.0'
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

& (Join-Path $root 'tools\Test-Parse.ps1')
if ($LASTEXITCODE -ne 0) { throw 'PowerShell parse check failed.' }

$dist = Join-Path $root 'dist'
$stage = Join-Path $dist "MaxsunLight-$Version"
$zip = Join-Path $dist "MaxsunLight-$Version.zip"

if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
New-Item -ItemType Directory -Path $stage -Force | Out-Null

$items = @(
    'MaxsunLight.ps1',
    'MaxsunLight.cmd',
    'src',
    'web',
    'docs',
    'README.md',
    'README.zh-CN.md',
    'LICENSE',
    'CHANGELOG.md'
)

foreach ($item in $items) {
    $source = Join-Path $root $item
    if (-not (Test-Path -LiteralPath $source)) { throw "Missing required file: $item" }
    Copy-Item -LiteralPath $source -Destination $stage -Recurse -Force
}

Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -Force
Remove-Item -LiteralPath $stage -Recurse -Force

Write-Host ('Built ' + $zip + ' (' + (Get-Item $zip).Length + ' bytes)')
