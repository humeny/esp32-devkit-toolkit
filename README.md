# esp32-devkit-toolkit

ESP32（ESP-IDF v6.x / v5.x）开发辅助脚本集：**一键激活环境、环境自检、整片备份、逐区烧录、串口日志采集**。

这套脚本来自一个真实的 ESP32-S3 语音助手固件开发过程，每个脚本都对应一次实际踩过的坑。

## 为什么需要它

| 问题 | 现象 | 本仓库的解法 |
|---|---|---|
| 每开一个终端就要重新 `export` | `idf.py : 无法将"idf.py"项识别为 cmdlet` | `activate.ps1` 一行搞定 |
| 整片 16 MB 读取校验失败 | `Digest mismatch` / `Invalid head of packet` | `backup-flash.ps1` 分块读 + 重试 + 断点续传 |
| 整片烧写冲掉设备凭据 | WiFi 密码、激活信息丢失，需重新配网 | `flash-verify.ps1` 逐区写，不碰 `nvs` / `assets` |
| `idf.py monitor` 退不出来 | VS Code 终端吞掉 `Ctrl+]`，串口一直被占 | `capture-boot.py` 定时抓取后自动退出 |
| 环境问题靠猜 | 不知道是缺 gcc、缺 cmake 还是缺 pyserial | `check-env.ps1` 输出 PASS/FAIL 表 |

## 环境要求

| 项 | 说明 |
|---|---|
| Windows + PowerShell 5.1 / 7 | 脚本两者均可运行 |
| ESP-IDF | v5.x / v6.x，路径记录在 `config.ps1` |
| Python | ESP-IDF 自带虚拟环境（含 `pyserial`、`esptool`） |
| 硬件 | ESP32 系列开发板 + USB-UART（FTDI / CH340 / CP210x） |

## 快速开始

```powershell
# 1. 按你的机器改一次配置
notepad .\config.ps1

# 2. 环境自检（任何一项 FAIL 都会给出原因）
powershell -ExecutionPolicy Bypass -File .\check-env.ps1

# 3. 激活环境（每个新终端执行一次）
powershell -ExecutionPolicy Bypass -File .\activate.ps1

# 4. 改任何东西之前，先整片备份
powershell -ExecutionPolicy Bypass -File .\backup-flash.ps1 -Port COM5

# 5. 逐区烧录（默认读 build\ 下三个产物）
powershell -ExecutionPolicy Bypass -File .\flash-verify.ps1 -Port COM5

# 6. 抓 30 秒启动日志并统计
python .\capture-boot.py -p COM5 -s 30 --stats
```

## 脚本说明

| 脚本 | 作用 | 关键实现 |
|---|---|---|
| `config.ps1` | 集中配置：IDF 路径、工程路径、串口、波特率、分区偏移 | 以哈希表返回，其它脚本 `$cfg = & config.ps1` |
| `activate.ps1` | 设置 `IDF_TOOLS_PATH`，**点号调用** `export.ps1` | 不点号则环境变量出不了子作用域 |
| `check-env.ps1` | 检查路径、`idf.py`、`gcc`、`cmake`、`ninja`、`python`、`pyserial`、`esptool`、串口占用 | 全部激活后再测，避免误判 |
| `backup-flash.ps1` | 按 1 MB 分块读整片 flash，失败重试，已完成的块跳过，最后合并并写 MD5 清单 | `-WhatIf` 只打印计划 |
| `flash-verify.ps1` | 逐区烧写 bootloader / 分区表 / app，烧前自动备份 nvs+otadata | esptool 写后自动回读校验 |
| `capture-boot.py` | DTR/RTS 复位后定时抓串口，统计复位次数、brownout、唤醒命中、状态迁移 | 抓完自动退出，不占串口 |

## 三个关键设计

### 1. 为什么必须点号调用 `export.ps1`

```powershell
. "$IDF_PATH\export.ps1"     # 正确：环境变量留在当前进程
& "$IDF_PATH\export.ps1"     # 错误：子作用域，脚本结束后 PATH 恢复原样
```

### 2. 为什么分块读 flash

一次读 16 MB 时，设备可能在后台写 NVS，导致整片校验失败；USB-UART 在高波特率下也会丢字节。
分块（1 MB）后：
- 每块独立校验，坏的只重读这一块
- 中断后重跑自动续传（已完成块跳过）
- `921600` 在多数 FTDI 适配器上不稳定，默认用 `460800`

### 3. 为什么不整片写 `merged-binary.bin`

16 MB 分区表通常是：

```
0x009000  nvs        设备独有：WiFi 凭据、激活记录
0x020000  ota_0      app
0x410000  ota_1      备用 app
0x800000  assets     唤醒词模型、字体
```

从 `0x0` 整片写会把 `0x9000` 一起覆盖回出厂状态。`flash-verify.ps1` 只写三个区域，并在写之前单独备份 `nvs + otadata`。

## 目录结构

```
esp32-devkit-toolkit/
├── README.md
├── .gitignore
├── config.ps1
├── activate.ps1
├── check-env.ps1
├── backup-flash.ps1
├── flash-verify.ps1
├── capture-boot.py
└── logs/                # 运行产物：备份块、完整镜像、日志（已忽略）
```

## 已验证行为

| 场景 | 结果 |
|---|---|
| `backup-flash.ps1` 读 16 MB（460800） | 16 块全部成功，合并后 16,777,216 字节，MD5 记录在 `backup-16MB.bin.json` |
| `flash-verify.ps1` 烧 app（2.5 MB） | 约 39 秒，esptool 回读校验通过 |
| `capture-boot.py -s 30` | 自动复位、抓取、退出，不残留串口占用 |

## 免责声明

脚本只做串口读写与文件操作，不修改 efuse、不涉及安全启动。**烧录前请先备份**；`flash-verify.ps1` 默认会在写入前备份 `nvs` 与 `otadata`。
