<#
    Activate the ESP-IDF environment in the CURRENT console.

    Usage:
        .\activate.ps1                # activate + cd into ProjectPath
        .\activate.ps1 -NoCd          # activate only

    Notes:
        export.ps1 must be dot-sourced so IDF_PATH and PATH survive in this
        process. Environment variables are process-wide, so a script that
        dot-sources export.ps1 still leaves the console ready to use.

        ErrorActionPreference is deliberately NOT 'Stop': ESP-IDF's export
        script writes a harmless non-ASCII-environment warning to stderr, which
        PowerShell would otherwise turn into a terminating error.
#>
param(
    [switch]$NoCd
)

$ErrorActionPreference = 'Continue'
$cfg = & (Join-Path $PSScriptRoot 'config.ps1')

$exportPs1 = Join-Path $cfg.IdfPath 'export.ps1'
if (-not (Test-Path $exportPs1)) {
    Write-Error "export.ps1 not found under '$($cfg.IdfPath)'. Edit config.ps1 (IdfPath)."
    exit 1
}

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$env:IDF_TOOLS_PATH = $cfg.IdfToolsPath

. $exportPs1 2>$null

if (-not $env:IDF_PATH) {
    Write-Error "Activation failed: IDF_PATH is not set. Run export.ps1 manually to see the error."
    exit 1
}

if (-not $NoCd -and (Test-Path $cfg.ProjectPath)) {
    Set-Location $cfg.ProjectPath
}

Write-Host ""
Write-Host "ESP-IDF environment ready"
Write-Host "  IDF_PATH = $env:IDF_PATH"
Write-Host "  TOOLS    = $env:IDF_TOOLS_PATH"
Write-Host "  Project  = $(Get-Location)"
$ver = (& idf.py --version 2>&1 | Select-Object -Last 1)
Write-Host "  idf.py   = $ver"
