#include <DHTesp.h>

#define DHT_PIN 5

DHTesp cgq;

void setup() {
  Serial.begin(115200);
  cgq.setup(DHT_PIN, DHTesp::DHT22);
  Serial.println("DHT22 started");
}

void loop() {
  TempAndHumidity th = cgq.getTempAndHumidity();

  if (isnan(th.temperature) || isnan(th.humidity)) {
    Serial.println("DHT read fail");
  } else {
    Serial.printf("Temp: %.1f C, Hum: %.1f%%\n", th.temperature, th.humidity);
  }
  delay(2000);
}