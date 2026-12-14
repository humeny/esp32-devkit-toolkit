<#
    Environment self-check. Prints a PASS/FAIL table and exits non-zero if
    anything is broken.

    Usage:
        .\check-env.ps1
        .\check-env.ps1 -Port COM5
#>
param(
    [string]$Port = ''
)

$ErrorActionPreference = 'Continue'
$cfg = & (Join-Path $PSScriptRoot 'config.ps1')
if (-not $Port) { $Port = $cfg.DefaultPort }

$results = New-Object System.Collections.ArrayList

function Test-Item {
    param([string]$Name, [scriptblock]$Probe)
    try {
        $value = & $Probe
        [void]$results.Add([pscustomobject]@{ Check = $Name; Status = 'PASS'; Detail = "$value" })
    } catch {
        [void]$results.Add([pscustomobject]@{ Check = $Name; Status = 'FAIL'; Detail = $_.Exception.Message })
    }
}

# 1. Paths
Test-Item 'IDF directory'      { if (-not (Test-Path $cfg.IdfPath)) { throw "missing: $($cfg.IdfPath)" }; $cfg.IdfPath }
Test-Item 'IDF export.ps1'     { if (-not (Test-Path (Join-Path $cfg.IdfPath 'export.ps1'))) { throw 'missing export.ps1' }; 'ok' }
Test-Item 'IDF tools dir'      { if (-not (Test-Path $cfg.IdfToolsPath)) { throw "missing: $($cfg.IdfToolsPath)" }; $cfg.IdfToolsPath }
Test-Item 'Project dir'        { if (-not (Test-Path $cfg.ProjectPath)) { throw "missing: $($cfg.ProjectPath)" }; $cfg.ProjectPath }

# 2. Activate (best effort) so the toolchain checks below mean something
$python = $null
try {
    Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
    $env:IDF_TOOLS_PATH = $cfg.IdfToolsPath
    . (Join-Path $cfg.IdfPath 'export.ps1') *> $null
} catch {
    [void]$results.Add([pscustomobject]@{ Check = 'Activate environment'; Status = 'FAIL'; Detail = $_.Exception.Message })
}

# 3. Toolchain
Test-Item 'idf.py'  { $v = & idf.py --version 2>&1 | Select-Object -Last 1; if (-not $v) { throw 'no output' }; $v }
Test-Item 'gcc'     {
    $cmd = Get-Command 'xtensa-esp32s3-elf-gcc' -ErrorAction SilentlyContinue
    if (-not $cmd) { throw 'xtensa-esp32s3-elf-gcc not on PATH' }
    (& $cmd.Source --version | Select-Object -First 1)
}
Test-Item 'cmake'   { $c = Get-Command cmake -ErrorAction SilentlyContinue; if (-not $c) { throw 'cmake not on PATH' }; (& cmake --version | Select-Object -First 1) }
Test-Item 'ninja'   { $c = Get-Command ninja -ErrorAction SilentlyContinue; if (-not $c) { throw 'ninja not on PATH' }; (& ninja --version) }

# 4. Python + pyserial
Test-Item 'python'  {
    $c = Get-Command python -ErrorAction SilentlyContinue
    if (-not $c) { throw 'python not on PATH (run activate.ps1 first)' }
    $script:python = $c.Source
    (& $c.Source --version 2>&1)
}
Test-Item 'pyserial' {
    if (-not $script:python) { throw 'python unavailable' }
    $out = & $script:python -c "import serial; print('serial', serial.VERSION)" 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'pyserial not installed in this python' }
    $out
}
Test-Item 'esptool' {
    if (-not $script:python) { throw 'python unavailable' }
    $out = & $script:python -m esptool version 2>&1 | Select-Object -Last 1
    if ($LASTEXITCODE -ne 0) { throw 'esptool not available' }
    $out
}

# 5. Serial port
Test-Item "Serial port $Port" {
    $ports = [System.IO.Ports.SerialPort]::GetPortNames()
    if ($ports -notcontains $Port) { throw "not found. Available: $($ports -join ', ')" }
    try {
        $sp = New-Object System.IO.Ports.SerialPort $Port
        $sp.Open(); $sp.Close()
        "$Port (free)"
    } catch {
        "$Port (busy: another program holds it)"
    }
}

# 6. Report
Write-Host ""
$results | Format-Table -AutoSize -Property Check, Status, Detail
$failed = @($results | Where-Object { $_.Status -eq 'FAIL' })
Write-Host ("{0} checks, {1} failed" -f $results.Count, $failed.Count)
if ($failed.Count -gt 0) { exit 1 }
