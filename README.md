# 🖥️ Desk Hub —— ESP32 桌面多功能终端

一个基于 **ESP32-C3 / ESP32-S3 + ST7789 屏幕**的桌面小系统，三合一：

| 子项目 | 文件夹 | 功能 |
| --- | --- | --- |
| 🐾 桌宠 Clawd-Mochi | `desk-pet/` | WiFi 热点 + 网页控制的动画眼睛表情 |
| 📊 游戏监控副屏 | `subscreen/` | 实时显示 CPU/GPU/帧率/温度/内存 |
| 🌡️ 温湿度计 | `dht22/` | DHT22 传感器读数，串口输出 |
| 🔄 三合一模式切换 | `three_in_one/` | 桌宠+副屏+温度 一个固件，BOOT 键切换 |

## 硬件清单

- ESP32-S3 DevKitC-1（或 ESP32-C3 Super Mini，代码通用）
- ST7789 1.54" 240x240 屏幕（SPI）
- DHT22 温湿度模块（可选）
- 杜邦线若干

## 接线（三个子项目共用屏幕）

| 屏幕引脚 | ESP32 GPIO |
| --- | --- |
| SDA | 10 |
| SCL | 8 |
| RES | 2 |
| DC | 1 |
| CS | 4 |
| BL | 3 |
| VCC | 3V3 |
| GND | GND |

| DHT22 | ESP32 GPIO |
| --- | --- |
| VCC | 3V3 |
| GND | GND |
| DATA | 5 |

## 烧录方法

1. 安装 Arduino IDE + ESP32 开发板支持
2. 库：`Adafruit GFX Library`、`Adafruit ST7789`、`DHT sensor library for ESPx`（⚠️ 温度计不要用 Adafruit 的 DHT 库）
3. 工具 → 开发板 → 选择 **ESP32S3 Dev Module**（或 ESP32C3 Dev Module）
4. 分别编译上传对应子项目的 `.ino`

## 副屏 PC 端桥接

`subscreen/pc-bridge/` 里的 PowerShell 脚本负责在电脑上采集性能数据并通过串口推送到板子：

- `subscreen_feed.ps1`：主桥接程序（0.5 秒刷新）
- `start_subscreen.ps1` / `stop_subscreen.ps1`：一键启停
- 串口协议见 `docs/副屏串口协议.md`

> 注意：脚本中可能包含本机路径（如 `D:\MonitorTools`），克隆后请按需修改。

## 文档

- [接线说明](docs/接线说明.md)
- [副屏串口协议](docs/副屏串口协议.md)

## 开发历程 & 踩坑记录

这个项目最大的收获不是代码本身，而是完整的排障过程：

- ESP32-C3 原生 USB 串口"收一行就卡死"的排查与确认
- Arduino IDE 幽灵 COM 端口问题
- DHT 库选错导致看门狗崩溃（ESP32 必须用 DHTesp）
- 首次编译慢的原理（底层核心缓存）

## 许可证

MIT
