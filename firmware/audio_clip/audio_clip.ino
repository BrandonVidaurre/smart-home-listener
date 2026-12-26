
// Smart Home Listener: Phase 1b audio clip
// Press the BOOT button -> records 2 s from the INMP441 -> publishes a WAV to AWS IoT Core
// -> the IoT rule saves it to S3 under raw/esp32-01/<timestamp>.wav
//
// Needs: PubSubClient library, and a secrets.h tab in this sketch (Wi-Fi + certs).
// Board: regular ESP32, Arduino ESP32 core 3.x (same as the mic test sketch).
 
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <PubSubClient.h>
#include "driver/i2s_std.h"
#include "secrets.h"          // WIFI_SSID, WIFI_PASSWORD, AWS_ENDPOINT, AWS_ROOT_CA, DEVICE_CERT, DEVICE_KEY
 
// ---------- Device / topic ----------
const char* THING_NAME = "esp32-01";
const char* TOPIC      = "shl/esp32-01/clips";
 
// ---------- Mic pins (same as mic test) ----------
#define PIN_SCK    26
#define PIN_WS     25
#define PIN_SD     33
#define BUTTON_PIN 0          // BOOT button, reads LOW when pressed
 
// ---------- Audio settings ----------
const uint32_t SAMPLE_RATE  = 16000;                    // 16 kHz is standard for sound classification
const uint32_t CLIP_SECONDS = 2;
const uint32_t NUM_SAMPLES  = SAMPLE_RATE * CLIP_SECONDS;
const uint32_t PCM_BYTES    = NUM_SAMPLES * 2;          // 16-bit mono
const uint32_t WAV_BYTES    = 44 + PCM_BYTES;           // ~64 KB, under IoT Core's 128 KB limit
const int      GAIN_SHIFT   = 14;                       // lower = louder (16 = no boost). Try 13 if clips are quiet.
 
WiFiClientSecure net;
PubSubClient mqtt(net);
i2s_chan_handle_t rx;
uint8_t* wav = nullptr;
 
// ---------- Setup helpers ----------
void connectWiFi() {
  Serial.print("Wi-Fi: connecting");
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  while (WiFi.status() != WL_CONNECTED) {
    delay(500);
    Serial.print(".");
  }
  Serial.print("\nWi-Fi: connected, IP ");
  Serial.println(WiFi.localIP());
}
 
void connectAWS() {
  while (!mqtt.connected()) {
    Serial.print("AWS IoT: connecting as ");
    Serial.println(THING_NAME);
    if (mqtt.connect(THING_NAME)) {
      Serial.println("AWS IoT: connected!");
    } else {
      Serial.print("AWS IoT: failed, state=");
      Serial.print(mqtt.state());
      Serial.println(". Retrying in 5 s");
      delay(5000);
    }
  }
}
 
void setupMic() {
  i2s_chan_config_t chan_cfg = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_0, I2S_ROLE_MASTER);
  i2s_new_channel(&chan_cfg, NULL, &rx);
 
  i2s_std_config_t cfg = {};
  cfg.clk_cfg  = I2S_STD_CLK_DEFAULT_CONFIG(SAMPLE_RATE);
  cfg.slot_cfg = I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG(I2S_DATA_BIT_WIDTH_32BIT, I2S_SLOT_MODE_MONO);
  cfg.slot_cfg.slot_mask = I2S_STD_SLOT_RIGHT;          // what worked in the clap test
  cfg.gpio_cfg.mclk = I2S_GPIO_UNUSED;
  cfg.gpio_cfg.bclk = (gpio_num_t)PIN_SCK;
  cfg.gpio_cfg.ws   = (gpio_num_t)PIN_WS;
  cfg.gpio_cfg.dout = I2S_GPIO_UNUSED;
  cfg.gpio_cfg.din  = (gpio_num_t)PIN_SD;
 
  i2s_channel_init_std_mode(rx, &cfg);
  i2s_channel_enable(rx);
}
 
// ---------- WAV header (44 bytes, PCM 16-bit mono) ----------
void put32(uint8_t* p, uint32_t v) { memcpy(p, &v, 4); }
void put16(uint8_t* p, uint16_t v) { memcpy(p, &v, 2); }
 
void writeWavHeader(uint8_t* h) {
  memcpy(h, "RIFF", 4);      put32(h + 4, WAV_BYTES - 8);
  memcpy(h + 8, "WAVE", 4);
  memcpy(h + 12, "fmt ", 4); put32(h + 16, 16);
  put16(h + 20, 1);                     // PCM
  put16(h + 22, 1);                     // mono
  put32(h + 24, SAMPLE_RATE);
  put32(h + 28, SAMPLE_RATE * 2);       // byte rate
  put16(h + 32, 2);                     // block align
  put16(h + 34, 16);                    // bits per sample
  memcpy(h + 36, "data", 4); put32(h + 40, PCM_BYTES);
}
 
// ---------- Record ----------
void recordClip() {
  int16_t* pcm = (int16_t*)(wav + 44);
  int32_t chunk[256];
  uint32_t got = 0;
  int32_t peak = 0;
 
  Serial.println("Recording 2 s...");
  while (got < NUM_SAMPLES) {
    size_t bytesRead = 0;
    i2s_channel_read(rx, chunk, sizeof(chunk), &bytesRead, portMAX_DELAY);
    size_t n = bytesRead / 4;
    for (size_t i = 0; i < n && got < NUM_SAMPLES; i++) {
      int32_t s = chunk[i] >> GAIN_SHIFT;
      if (s > 32767)  s = 32767;
      if (s < -32768) s = -32768;
      if (abs(s) > peak) peak = abs(s);
      pcm[got++] = (int16_t)s;
    }
  }
  Serial.print("Done. Peak level: ");
  Serial.print(peak);
  Serial.println(" / 32767  (near 32767 = clipping, under ~500 = very quiet)");
}
 
// ---------- Publish (streamed, so no giant MQTT buffer needed) ----------
bool publishClip() {
  connectAWS();
  if (!mqtt.beginPublish(TOPIC, WAV_BYTES, false)) return false;
 
  size_t sent = 0;
  while (sent < WAV_BYTES) {
    size_t n = min((size_t)1024, (size_t)(WAV_BYTES - sent));
    size_t w = mqtt.write(wav + sent, n);
    if (w == 0) return false;
    sent += w;
  }
  return mqtt.endPublish();
}
 
// ---------- Main ----------
void setup() {
  Serial.begin(115200);
  delay(1000);
  pinMode(BUTTON_PIN, INPUT_PULLUP);
 
  wav = (uint8_t*)malloc(WAV_BYTES);
  if (!wav) {
    Serial.println("Not enough memory for the clip buffer.");
    while (true) delay(1000);
  }
  writeWavHeader(wav);
 
  setupMic();
  connectWiFi();
 
  net.setCACert(AWS_ROOT_CA);
  net.setCertificate(DEVICE_CERT);
  net.setPrivateKey(DEVICE_KEY);
  mqtt.setServer(AWS_ENDPOINT, 8883);
  connectAWS();
 
  Serial.println("Ready. Press BOOT to record a clip.");
}
 
void loop() {
  mqtt.loop();
  if (!mqtt.connected()) connectAWS();
 
  if (digitalRead(BUTTON_PIN) == LOW) {
    delay(300);                         // let the button click pass so it isn't the whole clip
    recordClip();
    Serial.print("Publishing ");
    Serial.print(WAV_BYTES);
    Serial.println(" bytes...");
    Serial.println(publishClip() ? "Published!" : "Publish failed.");
    while (digitalRead(BUTTON_PIN) == LOW) delay(10);   // wait for release
    Serial.println("Ready. Press BOOT to record a clip.");
  }
}
 