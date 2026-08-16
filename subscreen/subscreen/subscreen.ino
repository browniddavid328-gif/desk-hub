/*
 * 游戏监控副屏固件 (ESP32-C3 Super Mini + 1.54" 240x240 ST7789)
 * 通过 USB 串口接收 PC 推送的监控数据并显示仪表盘。
 *
 * 接线（与 Clawd Mochi 相同）:
 *   SDA -> GPIO 10, SCL -> GPIO 8, RES -> GPIO 2, DC -> GPIO 1,
 *   CS -> GPIO 4, BL -> GPIO 3, VCC -> 3V3, GND -> GND
 *
 * 串口协议（每行一条，逗号分隔）:
 *   S,cpu,freq,ctemp,gpu,gtemp,gpow,vram,ram,ramav,eftcpu,eftram,fps,low1,stut
 *   其中 vram/eftram/stut 为整数，其余为浮点。
 */
#include <Adafruit_GFX.h>
#include <Adafruit_ST7789.h>
#include <SPI.h>

#define TFT_CS  4
#define TFT_DC  1
#define TFT_RST 2
#define TFT_BLK 3

Adafruit_ST7789 tft = Adafruit_ST7789(TFT_CS, TFT_DC, TFT_RST);

#define ORANGE 0xFD20
#define DARK   0x0861
#define GREEN  0x07E0
#define RED    0xF800
#define WHITE  0xFFFF

// ═══════════════════════════════════════════════════════════
// 变量词典（英语不好也能看懂）
// ═══════════════════════════════════════════════════════════
// cpu      = CPU 占用率（%）         freq    = CPU 频率上限（%）
// ctemp    = CPU 温度（摄氏度）       gpu     = 显卡占用率（%）
// gtemp    = 显卡温度                 gpow    = 显卡功耗（瓦）
// vram     = 显存占用（MB）           ram     = 内存已用（GB）
// ramav    = 内存可用（GB）           eftcpu  = 游戏进程占用 CPU（%）
// eftram   = 游戏进程内存（MB）       fps     = 帧率（帧/秒）
// low1     = 1% Low（流畅度指标）     stut    = 卡顿次数
// title    = 顶部标题（当前软件名）
// ═══════════════════════════════════════════════════════════

unsigned long lastDraw = 0;
bool haveData = false;
char title[24] = "MONITOR";

// 当前显示的数据
float cpu=0, freq=0, ctemp=0, gpu=0, gtemp=0, gpow=0;
int   vram=0;
float ram=0, ramav=0, eftcpu=0, eftram=0, fps=0, low1=0;
int   stut=0;

void drawDashboard() {
  tft.fillScreen(DARK);

  // 顶栏
  tft.fillRect(0, 0, 240, 26, ORANGE);
  tft.setTextColor(WHITE);
  tft.setTextSize(2);
  int tw = strlen(title) * 12;
  tft.setCursor((240 - tw) / 2, 6);
  tft.print(title);

  // FPS 大数字
  tft.setTextColor(WHITE);
  tft.setTextSize(4);
  char fpsBuf[16];
  dtostrf(fps, 4, 1, fpsBuf);
  int fpsW = strlen(fpsBuf) * 20;
  tft.setCursor((240 - fpsW) / 2, 30);
  tft.print(fpsBuf);
  tft.setTextSize(1);
  tft.setCursor(((240 - 24) / 2), 60);
  tft.print("FPS");

  // 1%Low
  tft.setTextSize(2);
  tft.setTextColor(GREEN);
  char lowBuf[20];
  dtostrf(low1, 4, 1, lowBuf);
  snprintf(lowBuf, sizeof(lowBuf), "1%%Low %s", lowBuf);
  tft.setCursor(70, 78);
  tft.print(lowBuf);

  tft.drawLine(0, 102, 240, 102, ORANGE);

  // 数据行（字号2 = 12x14 每字符）
  int y = 108;
  char line[40];

  // CPU
  tft.setTextColor(WHITE);
  tft.setCursor(8, y);
  tft.print("CPU");
  tft.setCursor(54, y);
  snprintf(line, sizeof(line), "%3.0f%% %3.0f%%", cpu, freq);
  tft.print(line);
  tft.setCursor(160, y);
  tft.setTextColor((ctemp >= 95 && (millis() / 500) % 2 == 0) ? RED : WHITE);
  snprintf(line, sizeof(line), "%4.1fC", ctemp);
  tft.print(line);
  y += 18;

  // GPU
  tft.setTextColor(WHITE);
  tft.setCursor(8, y);
  tft.print("GPU");
  tft.setCursor(54, y);
  snprintf(line, sizeof(line), "%3.0f%% %3.0fC", gpu, gtemp);
  tft.print(line);
  tft.setCursor(160, y);
  snprintf(line, sizeof(line), "%4.1fW", gpow);
  tft.print(line);
  y += 18;

  // VRAM
  tft.setCursor(8, y);
  tft.print("VRAM");
  tft.setCursor(54, y);
  snprintf(line, sizeof(line), "%4d/8192MB", vram);
  tft.print(line);
  y += 18;

  // RAM
  tft.setCursor(8, y);
  tft.print("RAM");
  tft.setCursor(54, y);
  snprintf(line, sizeof(line), "%5.2fG/%4.2fG", ram, ramav);
  tft.print(line);
  y += 18;

  // EFT
  tft.setTextColor(WHITE);
  tft.setCursor(8, y);
  tft.print("EFT");
  tft.setCursor(54, y);
  snprintf(line, sizeof(line), "%4.0f%% %5.0fMB", eftcpu, eftram);
  tft.print(line);
  y += 18;

  // 卡顿
  tft.setCursor(8, y);
  tft.print("STUT");
  tft.setCursor(54, y);
  tft.setTextColor(stut > 0 ? ORANGE : WHITE);
  snprintf(line, sizeof(line), ">100ms x%d", stut);
  tft.print(line);
}

void setup() {
  Serial.begin(115200);
  pinMode(TFT_BLK, OUTPUT);
  digitalWrite(TFT_BLK, HIGH);

  SPI.begin(8, -1, 10, TFT_CS);   // SCK=8, MOSI=10
  tft.init(240, 240);
  tft.setSPISpeed(40000000);
  tft.setRotation(1);

  tft.fillScreen(DARK);
  tft.setTextColor(WHITE);
  tft.setTextSize(2);
  tft.setCursor(48, 100);
  tft.print("Waiting for");
  tft.setCursor(60, 122);
  tft.print("data...");
}

void loop() {
  if (Serial.available()) {
    String line = Serial.readStringUntil('\n');
    line.trim();
    if (line.length() > 2 && line[0] == 'S') {
      // S,cpu,freq,ctemp,gpu,gtemp,gpow,vram,ram,ramav,eftcpu,eftram,fps,low1,stut
      int n = sscanf(line.c_str(),
        "S,%f,%f,%f,%f,%f,%f,%d,%f,%f,%f,%f,%f,%f,%d",
        &cpu, &freq, &ctemp, &gpu, &gtemp, &gpow, &vram,
        &ram, &ramav, &eftcpu, &eftram, &fps, &low1, &stut);
      if (n >= 14) {
        haveData = true;
        if (millis() - lastDraw > 300) {
          lastDraw = millis();
          drawDashboard();
        }
      }
    } else if (line.length() > 2 && line[0] == 'T') {
      // 标题更新：T,<软件名>
      line.substring(2).toCharArray(title, sizeof(title));
      drawDashboard();
    }
  }
}
