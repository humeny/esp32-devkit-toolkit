# Central configuration. Edit this file once after cloning.
# Returned as a hashtable; other scripts do: $cfg = & (Join-Path $PSScriptRoot 'config.ps1')

@{
    # ESP-IDF installation (the directory that contains export.ps1 and tools/)
    IdfPath      = 'C:\Espressif\frameworks\esp-idf-v6.1'

    # Toolchain install location (IDF_TOOLS_PATH). Usually <user>\.espressif or a custom dir
    IdfToolsPath = 'C:\Espressif\tools'
    # Your firmware project (contains CMakeLists.txt and main/)
    ProjectPath  = 'C:\work\my-firmware'
    # Serial
    DefaultPort  = 'COM5'
    MonitorBaud  = 115200
    FlashBaud    = 460800   # 921600 is unstable on many FTDI/CH340 adapters over 16MB reads

    # Target
    Chip         = 'esp32s3'
    FlashSize    = '16MB'

    # Flash layout offsets for per-region writing (must match your partition table)
    OffsetBootloader     = '0x0'
    OffsetPartitionTable = '0x8000'
    OffsetApp            = '0x20000'
    OffsetNvs            = '0x9000'
    NvsBackupLength      = '0x7000'   # nvs + otadata + phy_init
}
