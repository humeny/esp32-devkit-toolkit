<#
    Environment self-check. Prints a PASS/FAIL table and exits non-zero if
    anything is broken.

    Design notes:
      * Every check runs even if earlier ones fail, so one run shows the full picture.
      * Path failures carry the exact missing path, so the fix is obvious.
      * If the IDF environment cannot be activated, the python/pyserial/esptool
        checks say so explicitly instead of reporting a misleading "pyserial
        missing" from the system interpreter.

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

function Add-Result {
    param([string]$Name, [string]$Status, [string]$Detail)
    [void]$results.Add([pscustomobject]@{ Check = $Name; Status = $Status; Detail = $Detail })
}

function Test-Item {
    param([string]$Name, [scriptblock]$Probe)
    try {
        $value = & $Probe
        Add-Result $Name 'PASS' "$value"
    } catch {
        Add-Result $Name 'FAIL' $_.Exception.Message
    }
}

# ---------------------------------------------------------------- 1. paths
Test-Item 'IDF directory'  { if (-not (Test-Path $cfg.IdfPath))      { throw "missing: $($cfg.IdfPath); edit config.ps1 (IdfPath)" }; $cfg.IdfPath }
Test-Item 'IDF tools dir'  { if (-not (Test-Path $cfg.IdfToolsPath)) { throw "missing: $($cfg.IdfToolsPath); edit config.ps1 (IdfToolsPath)" }; $cfg.IdfToolsPath }
Test-Item 'Project dir'    { if (-not (Test-Path $cfg.ProjectPath))  { throw "missing: $($cfg.ProjectPath); edit config.ps1 (ProjectPath)" }; $cfg.ProjectPath }

# ---------------------------------------------------------------- 2. activate
$exportPs1 = Join-Path $cfg.IdfPath 'export.ps1'
$envReady = $false
if (-not (Test-Path $exportPs1)) {
    Add-Result 'Activate environment' 'FAIL' "export.ps1 not found under '$($cfg.IdfPath)'; edit config.ps1 (IdfPath)"
} else {
    try {
        Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
        $env:IDF_TOOLS_PATH = $cfg.IdfToolsPath
        . $exportPs1 *> $null
        if ($env:IDF_PATH) {
            $envReady = $true
            Add-Result 'Activate environment' 'PASS' "IDF_PATH = $env:IDF_PATH"
        } else {
            Add-Result 'Activate environment' 'FAIL' 'IDF_PATH not set after running export.ps1'
        }
    } catch {
        Add-Result 'Activate environment' 'FAIL' $_.Exception.Message
    }
}

# ---------------------------------------------------------------- 3. toolchain
Test-Item 'idf.py' { $v = & idf.py --version 2>&1 | Select-Object -Last 1; if (-not $v) { throw 'no output from idf.py' }; $v }
Test-Item 'gcc'    {
    $cmd = Get-Command 'xtensa-esp32s3-elf-gcc' -ErrorAction SilentlyContinue
    if (-not $cmd) { throw 'xtensa-esp32s3-elf-gcc not on PATH (environment not activated?)' }
    (& $cmd.Source --version | Select-Object -First 1)
}
Test-Item 'cmake'  { $c = Get-Command cmake -ErrorAction SilentlyContinue; if (-not $c) { throw 'cmake not on PATH' }; (& cmake --version | Select-Object -First 1) }
Test-Item 'ninja'  { $c = Get-Command ninja -ErrorAction SilentlyContinue; if (-not $c) { throw 'ninja not on PATH' }; (& ninja --version) }

# ---------------------------------------------------------------- 4. python stack
# Prefer the activated interpreter; otherwise fall back to the IDF virtual env,
# and only then to whatever "python" happens to be on PATH.
$pathPython = (Get-Command python -ErrorAction SilentlyContinue).Source
$venvPython = $null
$envDir = Join-Path $cfg.IdfToolsPath 'python_env'
if (Test-Path $envDir) {
    $venvPython = Get-ChildItem $envDir -Directory |
                  ForEach-Object { Join-Path $_.FullName 'Scripts\python.exe' } |
                  Where-Object { Test-Path $_ } | Select-Object -First 1
}

if ($envReady -and $pathPython) { $python = $pathPython }
elseif ($venvPython)            { $python = $venvPython }
elseif ($pathPython)            { $python = $pathPython }
else                            { $python = $null }

if (-not $python) {
    Add-Result 'python'  'FAIL' 'python not found; run activate.ps1 or install ESP-IDF tools'
    Add-Result 'pyserial' 'FAIL' 'skipped (no python)'
    Add-Result 'esptool'  'FAIL' 'skipped (no python)'
} else {
    Add-Result 'python' 'PASS' ("{0}  [{1}]" -f (& $python --version 2>&1), $python)

    $serialOut = & $python -c "import serial; print('serial', serial.VERSION)" 2>&1
    if ($LASTEXITCODE -eq 0) {
        Add-Result 'pyserial' 'PASS' "$serialOut"
    } elseif (-not $envReady) {
        Add-Result 'pyserial' 'FAIL' "not in this interpreter; IDF env NOT activated - fix the path checks above first"
    } else {
        Add-Result 'pyserial' 'FAIL' 'pyserial missing from the activated python environment'
    }

    $esptoolOut = & $python -m esptool version 2>&1 | Select-Object -Last 1
    if ($LASTEXITCODE -eq 0) {
        Add-Result 'esptool' 'PASS' "$esptoolOut"
    } elseif (-not $envReady) {
        Add-Result 'esptool' 'FAIL' "not in this interpreter; IDF env NOT activated - fix the path checks above first"
    } else {
        Add-Result 'esptool' 'FAIL' 'esptool missing from the activated python environment'
    }
}

# ---------------------------------------------------------------- 5. serial port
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

# ---------------------------------------------------------------- 6. report
Write-Host ""
$results | Format-Table -AutoSize -Property Check, Status, Detail
$failed = @($results | Where-Object { $_.Status -eq 'FAIL' })
Write-Host ("{0} checks, {1} failed" -f $results.Count, $failed.Count)

if ($failed.Count -gt 0) {
    Write-Host ""
    Write-Host "Next step: fix the FAIL rows above, then rerun this script." -ForegroundColor Yellow
    Write-Host "  Path problems  -> edit config.ps1" -ForegroundColor Yellow
    Write-Host "  Toolchain      -> run .\activate.ps1 in this same terminal" -ForegroundColor Yellow
    exit 1
}
