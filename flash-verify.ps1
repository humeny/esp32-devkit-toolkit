<#
    Flash firmware region by region, and never touch NVS or the assets
    partition.

    Why not write merged-binary.bin: a full-image write starting at 0x0 also
    overwrites the NVS partition (0x9000), which holds WiFi credentials and the
    device activation record. Those are device-unique; writing them back to the
    factory state forces re-provisioning (and may lose activation).

    Usage:
        .\flash-verify.ps1                      # uses build\... defaults
        .\flash-verify.ps1 -Port COM5 -App build\xiaozhi.bin
        .\flash-verify.ps1 -WhatIf              # show plan only
        .\flash-verify.ps1 -SkipNvsBackup
#>
param(
    [string]$Port = '',
    [int]$Baud = 0,
    [string]$App = '',
    [string]$Bootloader = '',
    [string]$PartitionTable = '',
    [switch]$SkipNvsBackup,
    [switch]$WhatIf
)

$ErrorActionPreference = 'Stop'
$cfg = & (Join-Path $PSScriptRoot 'config.ps1')
if (-not $Port) { $Port = $cfg.DefaultPort }
if (-not $Baud) { $Baud = $cfg.FlashBaud }

$proj = $cfg.ProjectPath
if (-not $App)            { $App            = Join-Path $proj 'build\xiaozhi.bin' }
if (-not $Bootloader)     { $Bootloader     = Join-Path $proj 'build\bootloader\bootloader.bin' }
if (-not $PartitionTable) { $PartitionTable = Join-Path $proj 'build\partition_table\partition-table.bin' }

$images = @(
    [pscustomobject]@{ Offset = $cfg.OffsetBootloader;     File = $Bootloader },
    [pscustomobject]@{ Offset = $cfg.OffsetPartitionTable; File = $PartitionTable },
    [pscustomobject]@{ Offset = $cfg.OffsetApp;            File = $App }
)

foreach ($img in $images) {
    if (-not (Test-Path $img.File)) { throw "Missing image: $($img.File)" }
    $img | Add-Member -NotePropertyName Size -NotePropertyValue ((Get-Item $img.File).Length) -Force
    $img | Add-Member -NotePropertyName Md5  -NotePropertyValue ((Get-FileHash $img.File -Algorithm MD5).Hash) -Force
}

Write-Host ""
Write-Host ("Region-by-region write plan for {0} (baud {1})" -f $Port, $Baud)
$images | Format-Table -AutoSize Offset, Size, Md5, File

if ($WhatIf) {
    Write-Host ("Would back up NVS: {0} len {1}" -f $cfg.OffsetNvs, $cfg.NvsBackupLength)
    Write-Host 'WhatIf: nothing was written.'
    return
}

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

$python = Get-PythonExe

if (-not $SkipNvsBackup) {
    $nvsOut = Join-Path $PSScriptRoot 'logs\nvs-otadata.bin'
    New-Item -ItemType Directory -Force (Split-Path $nvsOut) | Out-Null
    Write-Host ("Backing up NVS/otadata/phy -> {0}" -f $nvsOut)
    & $python -m esptool --chip $cfg.Chip -p $Port -b $Baud read-flash $cfg.OffsetNvs $cfg.NvsBackupLength $nvsOut
    if ($LASTEXITCODE -ne 0) { throw 'NVS backup failed; aborting before any write.' }
}

$args = @('-m', 'esptool', '--chip', $cfg.Chip, '-p', $Port, '-b', $Baud, 'write-flash')
foreach ($img in $images) {
    $args += $img.Offset
    $args += $img.File
}

Write-Host ("Writing {0} region(s)..." -f $images.Count)
& $python @args
if ($LASTEXITCODE -ne 0) { throw "Flash failed (exit $LASTEXITCODE). Device may be in bootloader mode; rerun." }

Write-Host ""
Write-Host 'Flash OK (esptool verifies every written region).' -ForegroundColor Green
Write-Host ("Watch logs: python .\capture-boot.py -p {0} -s 30" -f $Port)
