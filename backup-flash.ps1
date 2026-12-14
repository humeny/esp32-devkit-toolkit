<#
    Full-flash backup with chunking, retry, resume and MD5 manifest.

    Why chunked: a single 16 MB read frequently fails with
        "Digest mismatch" / "Invalid head of packet"
    because the running firmware writes NVS while we read, and because many
    USB-UART bridges drop bytes at high baud rates. Reading 1 MB at a time and
    retrying per chunk makes the backup reliable, and an interrupted run can be
    resumed without re-reading finished chunks.

    Usage:
        .\backup-flash.ps1                       # defaults from config.ps1
        .\backup-flash.ps1 -Port COM5 -Baud 460800
        .\backup-flash.ps1 -WhatIf               # show the plan, do nothing
#>
param(
    [string]$Port = '',
    [int]$Baud = 0,
    [string]$Out = '',
    [int]$ChunkSize = 0x100000,
    [int]$Retry = 4,
    [switch]$WhatIf
)

$ErrorActionPreference = 'Continue'
$cfg = & (Join-Path $PSScriptRoot 'config.ps1')
if (-not $Port) { $Port = $cfg.DefaultPort }
if (-not $Baud) { $Baud = $cfg.FlashBaud }
if (-not $Out)  { $Out  = Join-Path $PSScriptRoot ("backup-{0}.bin" -f $cfg.FlashSize) }

$totalMB = switch ($cfg.FlashSize) {
    '4MB'  { 4 }
    '8MB'  { 8 }
    '16MB' { 16 }
    '32MB' { 32 }
    default { 16 }
}
$total = $totalMB * 1MB

function Get-PythonExe {
    $c = Get-Command python -ErrorAction SilentlyContinue
    if ($c) {
        & $c.Source -c "import serial, esptool" 2>$null
        if ($LASTEXITCODE -eq 0) { return $c.Source }
    }
    $envDir = Join-Path $cfg.IdfToolsPath 'python_env'
    if (Test-Path $envDir) {
        $cand = Get-ChildItem $envDir -Directory |
                ForEach-Object { Join-Path $_.FullName 'Scripts\python.exe' } |
                Where-Object { Test-Path $_ } | Select-Object -First 1
        if ($cand) { return $cand }
    }
    throw 'No python with pyserial/esptool found. Run .\activate.ps1 first.'
}

$chunkDir = Join-Path $PSScriptRoot 'logs\chunks'
New-Item -ItemType Directory -Force $chunkDir | Out-Null

Write-Host ("Backup {0} ({1:N0} MB) -> {2}" -f $Port, ($total / 1MB), $Out)
Write-Host ("Chunk {0:N0} KB, retry {1}, baud {2}" -f ($ChunkSize / 1KB), $Retry, $Baud)

if ($WhatIf) {
    for ($addr = 0; $addr -lt $total; $addr += $ChunkSize) {
        Write-Host ("  would read 0x{0:x6} length 0x{1:x}" -f $addr, ([Math]::Min($ChunkSize, $total - $addr)))
    }
    Write-Host 'WhatIf: nothing was read or written.'
    return
}

$python = Get-PythonExe
$failed = @()
$chunks = New-Object System.Collections.ArrayList
$nTotal = [int]($total / $ChunkSize)
$nReady = 0

for ($addr = 0; $addr -lt $total; $addr += $ChunkSize) {
    $len  = [Math]::Min($ChunkSize, $total - $addr)
    $file = Join-Path $chunkDir ('chunk_{0:x6}.bin' -f $addr)
    [void]$chunks.Add($file)

    if ((Test-Path $file) -and (Get-Item $file).Length -eq $len) {
        $nReady++
        Write-Host ("  0x{0:x6} exists, skip" -f $addr)
        continue
    }

    $ok = $false
    for ($try = 1; $try -le $Retry -and -not $ok; $try++) {
        if (Test-Path $file) { Remove-Item $file -Force -ErrorAction SilentlyContinue }
        $r = & $python -m esptool --chip $cfg.Chip -p $Port -b $Baud read-flash `
                 ('0x{0:x}' -f $addr) ('0x{0:x}' -f $len) $file 2>&1
        $bad = $r | Select-String -Pattern 'mismatch|ERROR|Invalid head'
        if ((-not $bad) -and (Test-Path $file) -and (Get-Item $file).Length -eq $len) {
            $ok = $true
        } else {
            Write-Host ("  0x{0:x6} try {1} failed, retrying" -f $addr, $try) -ForegroundColor DarkYellow
        }
    }

    if ($ok) {
        $nReady++
        Write-Host ("  0x{0:x6} OK" -f $addr)
    } else {
        $failed += ('0x{0:x6}' -f $addr)
        Write-Host ("  0x{0:x6} GIVE UP" -f $addr) -ForegroundColor Red
    }
}

Write-Host ("Progress: {0}/{1} chunks" -f $nReady, $nTotal)
if ($failed.Count -gt 0) {
    Write-Host ("Failed regions: " + ($failed -join ', ') + " (nvs/otadata may be written by the app)") -ForegroundColor Yellow
    Write-Host 'Not merged. Fix the port/baud and rerun; finished chunks are kept.'
    return
}

$fs = [System.IO.File]::Create($Out)
foreach ($f in $chunks) {
    $bytes = [System.IO.File]::ReadAllBytes($f)
    $fs.Write($bytes, 0, $bytes.Length)
}
$fs.Close()

$size = (Get-Item $Out).Length
$md5 = (Get-FileHash $Out -Algorithm MD5).Hash
$manifest = [pscustomobject]@{
    file      = $Out
    size      = $size
    md5       = $md5
    port      = $Port
    baud      = $Baud
    chunkSize = $ChunkSize
    createdAt = (Get-Date).ToString('s')
    chip      = $cfg.Chip
}
$manifestPath = "$Out.json"
$manifest | ConvertTo-Json | Set-Content -Path $manifestPath -Encoding ASCII

Write-Host ""
Write-Host ("MERGED: {0:N0} bytes  MD5 {1}" -f $size, $md5) -ForegroundColor Green
Write-Host ("Manifest: {0}" -f $manifestPath)
Write-Host ("Restore:  {0} -m esptool --chip {1} -p {2} -b {3} write-flash 0 {4}" -f $python, $cfg.Chip, $Port, $Baud, $Out)
