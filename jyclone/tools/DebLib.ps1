# DebLib.ps1 -- minimal ar archive / deb helpers (ASCII only, PS 5.1 compatible)
# used by mkrepo.ps1 and mkdeb.ps1

function Write-Ar {
    param([string]$Path, [array]$Members)
    $ms = New-Object IO.MemoryStream
    $hdr = [Text.Encoding]::ASCII.GetBytes("!<arch>`n")
    $ms.Write($hdr, 0, $hdr.Length)
    foreach ($m in $Members) {
        $name = $m.Name
        if ($name.Length -gt 15) { throw "ar member name too long: $name" }
        $data = [byte[]]$m.Data
        $sizeText = $data.Length.ToString().PadRight(10)
        $fields = @(
            $name.PadRight(16),
            ('{0,-12}' -f ([int][double]::Parse((Get-Date -UFormat %s)))),
            ('{0,-6}' -f 0),
            ('{0,-6}' -f 0),
            ('{0,-8}' -f '100644'),
            $sizeText,
            "``" + "`n"
        )
        $h = [Text.Encoding]::ASCII.GetBytes(($fields -join ''))
        if ($h.Length -ne 60) { throw "bad ar header length $($h.Length)" }
        $ms.Write($h, 0, 60)
        $ms.Write($data, 0, $data.Length)
        if ($data.Length % 2 -eq 1) { $ms.WriteByte(0x0A) }
    }
    [IO.File]::WriteAllBytes($Path, $ms.ToArray())
}

function Read-Ar {
    param([string]$Path)
    $b = [IO.File]::ReadAllBytes($Path)
    if ([Text.Encoding]::ASCII.GetString($b, 0, 8) -ne "!<arch>`n") { throw "not an ar archive: $Path" }
    $pos = 8
    $out = @()
    while ($pos + 60 -le $b.Length) {
        $hdr = [Text.Encoding]::ASCII.GetString($b, $pos, 60)
        $name = $hdr.Substring(0, 16).Trim()
        $size = [int]($hdr.Substring(48, 10).Trim())
        $pos += 60
        $data = New-Object byte[] $size
        [Array]::Copy($b, $pos, $data, 0, $size)
        $pos += $size
        if ($size % 2 -eq 1) { $pos++ }
        $out += [pscustomobject]@{ Name = $name; Data = $data }
    }
    return $out
}

function Expand-TarBytes {
    param([byte[]]$Data, [string]$Dest)
    New-Item -ItemType Directory -Force -Path $Dest | Out-Null
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("jytar_" + [guid]::NewGuid().ToString("N") + ".tar.gz")
    [IO.File]::WriteAllBytes($tmp, $Data)
    & tar.exe -xzf $tmp -C $Dest 2>$null
    Remove-Item $tmp -Force
}

function Compress-DirToTarGz {
    param([string]$Dir, [string]$OutFile)
    if (Test-Path $OutFile) { Remove-Item $OutFile -Force }
    & tar.exe -czf $OutFile -C $Dir . 2>$null
    if (-not (Test-Path $OutFile)) { throw "tar failed for $Dir" }
}

# Rewrite the Architecture field of a deb without touching the payload.
function Set-DebArchitecture {
    param([string]$InDeb, [string]$OutDeb, [string]$Arch)
    $members = Read-Ar $InDeb
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("jyrepack_" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    $ctrlMember = $members | Where-Object { $_.Name -like "control.tar*" } | Select-Object -First 1
    if (-not $ctrlMember) { throw "no control.tar in $InDeb" }
    Expand-TarBytes $ctrlMember.Data (Join-Path $tmp "c")
    $ctlFile = Join-Path $tmp "c\control"
    $lines = [IO.File]::ReadAllLines($ctlFile)
    $found = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^\s*Architecture\s*:") { $lines[$i] = "Architecture: $Arch"; $found = $true }
    }
    if (-not $found) { $lines += "Architecture: $Arch" }
    [IO.File]::WriteAllLines($ctlFile, $lines)

    $newCtrl = Join-Path $tmp "control.tar.gz"
    Compress-DirToTarGz (Join-Path $tmp "c") $newCtrl

    $newMembers = @()
    foreach ($m in $members) {
        if ($m -eq $ctrlMember) {
            $newMembers += [pscustomobject]@{ Name = "control.tar.gz"; Data = [IO.File]::ReadAllBytes($newCtrl) }
        } else {
            $newMembers += $m
        }
    }
    Write-Ar $OutDeb $newMembers
    Remove-Item -Recurse -Force $tmp
}

function New-Deb {
    param([string]$OutDeb, [string]$ControlText, [string]$DataDir)
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("jymk_" + [guid]::NewGuid().ToString("N"))
    $c = Join-Path $tmp "ctl"; New-Item -ItemType Directory -Force -Path $c | Out-Null
    [IO.File]::WriteAllText((Join-Path $c "control"), $ControlText, (New-Object Text.UTF8Encoding($false)))
    $ctar = Join-Path $tmp "control.tar.gz"; Compress-DirToTarGz $c $ctar
    $dtar = Join-Path $tmp "data.tar.gz";  Compress-DirToTarGz $DataDir $dtar
    $members = @(
        [pscustomobject]@{ Name = "debian-binary"; Data = [Text.Encoding]::ASCII.GetBytes("2.0`n") },
        [pscustomobject]@{ Name = "control.tar.gz"; Data = [IO.File]::ReadAllBytes($ctar) },
        [pscustomobject]@{ Name = "data.tar.gz";    Data = [IO.File]::ReadAllBytes($dtar) }
    )
    Write-Ar $OutDeb $members
    Remove-Item -Recurse -Force $tmp
}
