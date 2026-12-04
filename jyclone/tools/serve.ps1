# serve.ps1 -- one-command local APT source host for phone testing.
#   .\serve.ps1 -Root .\repo -Prefix http://+:8099/
# Phone: add http://<PC-LAN-IP>:8099 to Sileo. Keep the window open.

param(
    [string]$Root = ".\repo",
    [string]$Prefix = "http://+:8099/"
)

$ErrorActionPreference = "Stop"
$rootFull = (Resolve-Path $Root).Path
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($Prefix)
$listener.Start()
Write-Host "serving $rootFull at $Prefix"

$mime = @{
    ".deb" = "application/vnd.debian.binary-package"
    ".gz"  = "application/gzip"
    ".bz2" = "application/x-bzip2"
    ".png" = "image/png"
    ".html" = "text/html; charset=utf-8"
    ".json" = "application/json"
}

while ($listener.IsListening) {
    try {
        $ctx = $listener.GetContext()
        $rel = [Uri]::UnescapeDataString($ctx.Request.Url.AbsolutePath).TrimStart("/")
        if ($rel -eq "") { $rel = "index.html" }
        $path = Join-Path $rootFull $rel
        if ((Test-Path $path) -and -not (Get-Item $path).PSIsContainer) {
            $bytes = [IO.File]::ReadAllBytes($path)
            $ext = [IO.Path]::GetExtension($path).ToLower()
            if ($mime.ContainsKey($ext)) { $ctx.Response.ContentType = $mime[$ext] }
            else { $ctx.Response.ContentType = "text/plain; charset=utf-8" }
            $ctx.Response.ContentLength64 = $bytes.Length
            $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
            Write-Host "200 $rel ($($bytes.Length) B)"
        } else {
            $ctx.Response.StatusCode = 404
            Write-Host "404 $rel"
        }
        $ctx.Response.Close()
    } catch {
        if ($listener.IsListening) { Write-Host "ERR $($_.Exception.Message)" }
    }
}
