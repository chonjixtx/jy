# mkrepo.ps1 -- turn Theos .deb output into a Sileo-usable flat APT repo.
# ASCII-only source (Windows PowerShell 5.1 reads non-BOM scripts as ANSI).
#
#   .\mkrepo.ps1 -DebDir .\packages -OutDir .\repo -BaseUrl http://192.168.1.10:8080
#   .\mkrepo.ps1 -DebDir .\packages -OutDir .\repo -BaseUrl http://x -Archs iphoneos-arm64,iphoneos-arm64e
#
# -Archs : emit one entry per architecture; mismatching debs are repacked
#          (control.tar.gz rewritten, payload untouched).

param(
    [string]$DebDir  = ".\packages",
    [string]$OutDir  = ".\repo",
    [string]$BaseUrl = "http://127.0.0.1:8080",
    [string]$Origin  = "JY Gaming Hall",
    [string]$Label   = "JY Gaming Hall (clone source)",
    [string]$Suite   = "stable",
    [string]$Codename = "ios",
    [string[]]$Archs = @("iphoneos-arm64", "iphoneos-arm64e"),
    [string]$IconText = "JY"
)

$ErrorActionPreference = "Stop"
$utf8 = New-Object System.Text.UTF8Encoding($false)
. (Join-Path $PSScriptRoot "DebLib.ps1")

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $OutDir "debs") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $OutDir "depictions") | Out-Null

function Read-ControlText([string]$deb) {
    $members = Read-Ar $deb
    $ctrl = $members | Where-Object { $_.Name -like "control.tar*" } | Select-Object -First 1
    if (-not $ctrl) { throw "no control.tar in $deb" }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("jyctl_" + [guid]::NewGuid().ToString("N"))
    Expand-TarBytes $ctrl.Data $tmp
    $f = Join-Path $tmp "control"
    if (-not (Test-Path $f)) {
        $f = Get-ChildItem $tmp -Filter control -Recurse | Select-Object -First 1 -ExpandProperty FullName
    }
    $t = [IO.File]::ReadAllText($f, $utf8)
    Remove-Item -Recurse -Force $tmp
    return $t.Trim()
}

function Get-ArchOf([string]$controlText) {
    $m = [regex]::Match($controlText, "(?m)^Architecture:\s*(\S+)")
    if ($m.Success) { return $m.Groups[1].Value }
    return ""
}

$entries = @()
$debs = @(Get-ChildItem $DebDir -Filter *.deb -ErrorAction SilentlyContinue)
if (-not $debs.Count) { Write-Host "WARN: no .deb under $DebDir" }

foreach ($f in $debs) {
    $base = Read-ControlText $f.FullName
    $pkg = [regex]::Match($base, "(?m)^Package:\s*(\S+)").Groups[1].Value
    $ver = [regex]::Match($base, "(?m)^Version:\s*(\S+)").Groups[1].Value
    if (-not $pkg) { $pkg = [IO.Path]::GetFileNameWithoutExtension($f.Name) }
    if (-not $ver) { $ver = "0.0.1" }
    $origArch = Get-ArchOf $base

    foreach ($arch in $Archs) {
        $outName = "${pkg}_${ver}_${arch}.deb".Replace(":", "_")
        $outPath = Join-Path (Join-Path $OutDir "debs") $outName

        if ($arch -eq $origArch) {
            Copy-Item $f.FullName $outPath -Force
            $ctrlText = $base
        } else {
            Set-DebArchitecture $f.FullName $outPath $arch
            $ctrlText = Read-ControlText $outPath
        }

        $size = (Get-Item $outPath).Length
        $md5 = (Get-FileHash $outPath -Algorithm MD5).Hash.ToLower()
        $sha1 = (Get-FileHash $outPath -Algorithm SHA1).Hash.ToLower()
        $sha256 = (Get-FileHash $outPath -Algorithm SHA256).Hash.ToLower()

        $block = $ctrlText
        if ($block -notmatch "Installed-Size:") {
            $block += "`nInstalled-Size: " + [int]($size * 4 / 1024)
        }
        $block += "`nFilename: debs/$outName"
        $block += "`nSize: $size"
        $block += "`nMD5sum: $md5"
        $block += "`nSHA1: $sha1"
        $block += "`nSHA256: $sha256"
        $entries += $block
        Write-Host "entry: $pkg $ver [$arch] $([int]($size/1024)) KB"
    }
}

$packages = ($entries -join "`n`n")
if ($packages.Length -gt 0) { $packages += "`n" }
[IO.File]::WriteAllText((Join-Path $OutDir "Packages"), $packages, $utf8)

$raw = [IO.File]::ReadAllBytes((Join-Path $OutDir "Packages"))
$ms = New-Object IO.MemoryStream
$gz = New-Object IO.Compression.GZipStream($ms, [IO.Compression.CompressionMode]::Compress)
$gz.Write($raw, 0, $raw.Length); $gz.Dispose()
[IO.File]::WriteAllBytes((Join-Path $OutDir "Packages.gz"), $ms.ToArray())

$sevenZip = @("$env:TEMP\jy\7za\7za.exe", "C:\Program Files\7-Zip\7za.exe", "C:\Program Files\7-Zip\7z.exe") |
            Where-Object { Test-Path $_ } | Select-Object -First 1
if ($sevenZip) {
    $tmpBz = Join-Path $OutDir "pkg_tmp"
    New-Item -ItemType Directory -Force -Path $tmpBz | Out-Null
    Copy-Item (Join-Path $OutDir "Packages") (Join-Path $tmpBz "Packages") -Force
    & $sevenZip a -tbzip2 (Join-Path $OutDir "Packages.bz2") (Join-Path $tmpBz "Packages") | Out-Null
    Remove-Item -Recurse -Force $tmpBz
}

$rel = @(
    "Origin: $Origin",
    "Label: $Label",
    "Suite: $Suite",
    "Version: 1.0",
    "Codename: $Codename",
    ("Architectures: " + ($Archs -join " ")),
    "Components: main",
    "Description: $Label",
    ("Date: " + [DateTime]::UtcNow.ToString("ddd, dd MMM yyyy HH:mm:ss 'UTC'", [Globalization.CultureInfo]::InvariantCulture)),
    "MD5Sum:"
)
foreach ($n in @("Packages", "Packages.gz")) {
    $p = Join-Path $OutDir $n
    if (Test-Path $p) {
        $rel += (" " + (Get-FileHash $p -Algorithm MD5).Hash.ToLower() + " " + (Get-Item $p).Length + " " + $n)
    }
}
$rel += "SHA256:"
foreach ($n in @("Packages", "Packages.gz")) {
    $p = Join-Path $OutDir $n
    if (Test-Path $p) {
        $rel += (" " + (Get-FileHash $p -Algorithm SHA256).Hash.ToLower() + " " + (Get-Item $p).Length + " " + $n)
    }
}
[IO.File]::WriteAllText((Join-Path $OutDir "Release"), ($rel -join "`n") + "`n", $utf8)

try {
    Add-Type -AssemblyName System.Drawing
    $bmp = New-Object System.Drawing.Bitmap 128, 128
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = "AntiAlias"
    $g.Clear([System.Drawing.Color]::FromArgb(15, 15, 20))
    $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(247, 156, 255))
    $g.FillEllipse($brush, 16, 16, 96, 96)
    $font = New-Object System.Drawing.Font("Arial", 34, [System.Drawing.FontStyle]::Bold)
    $fmt = New-Object System.Drawing.StringFormat
    $fmt.Alignment = "Center"; $fmt.LineAlignment = "Center"
    $g.DrawString($IconText, $font, [System.Drawing.Brushes]::Black, (New-Object System.Drawing.RectangleF 16, 16, 96, 96), $fmt)
    $bmp.Save((Join-Path $OutDir "CydiaIcon.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
} catch { Write-Host "WARN: icon not generated ($($_.Exception.Message))" }

$html = @"
<!doctype html><html><head><meta charset="utf-8">
<title>$Label</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>body{font-family:-apple-system,sans-serif;background:#0f0f14;color:#eee;text-align:center;padding:40px}
a.btn{display:block;max-width:320px;margin:14px auto;padding:14px;border-radius:12px;background:#f79cff;color:#111;text-decoration:none;font-weight:600}
code{background:#222;padding:2px 6px;border-radius:6px}</style>
</head><body>
<h2>$Label</h2><p>rootless APT source | ellekit</p>
<a class="btn" href="sileo://source/$BaseUrl">Add to Sileo</a>
<a class="btn" href="zbra://$BaseUrl">Add to Zebra</a>
<p><code>$BaseUrl/Packages</code></p>
</body></html>
"@
[IO.File]::WriteAllText((Join-Path $OutDir "index.html"), $html, $utf8)

Write-Host ""
Write-Host "repo: $((Resolve-Path $OutDir).Path)"
Write-Host "entries: $($entries.Count)  archs: $($Archs -join ', ')"
Write-Host "verify: curl $BaseUrl/Packages ; curl $BaseUrl/Release"
