# mkdeb.ps1 -- build a tiny but valid .deb (payload + control), no Theos needed.
# Useful to prove an APT source works before the real tweak is compiled.
#
#   .\mkdeb.ps1 -OutDir .\packages -Package com.nian.jyhall.demo -Name "JY Demo" `
#               -Version 1.0.0 -Arch iphoneos-arm64

param(
    [string]$OutDir = ".\packages",
    [string]$Package = "com.nian.jyhall.demo",
    [string]$Name = "JY Demo",
    [string]$Version = "1.0.0",
    [string]$Arch = "iphoneos-arm64",
    [string]$Description = "Demo package to verify the source end to end."
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "DebLib.ps1")

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$root = Join-Path $env:TEMP ("jydemo_" + [guid]::NewGuid().ToString("N"))
$data = Join-Path $root "data"
New-Item -ItemType Directory -Force -Path (Join-Path $data "var\jb\usr\share\jyhall") | Out-Null
[IO.File]::WriteAllText((Join-Path $data "var\jb\usr\share\jyhall\README.txt"),
@"
JY Gaming Hall - demo payload
installed at /var/jb/usr/share/jyhall/
source pipeline OK
"@, (New-Object Text.UTF8Encoding($false)))

$control = @"
Package: $Package
Name: $Name
Version: $Version
Architecture: $Arch
Maintainer: nian
Author: nian
Section: Tweaks
Installed-Size: 4
Description: $Description
"@

$out = Join-Path $OutDir ("${Package}_${Version}_${Arch}.deb")
New-Deb -OutDeb $out -ControlText $control -DataDir $data
Remove-Item -Recurse -Force $root
Write-Host "built: $out ($((Get-Item $out).Length) bytes)"
