// ESP32 river water monitor: pH (GPIO34) + turbidity (GPIO35)
// Features: pollution score, sensor fault check, Telegram alert, live web page
// Needs only the ESP32 board package (all libraries are built in).

#include <WiFi.h>
#include <WebServer.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>

// ---------- FILL THESE IN ----------
const char* WIFI_SSID = "YOUR_WIFI_NAME";
const char* WIFI_PASS = "YOUR_WIFI_PASSWORD";
const char* BOT_TOKEN = "YOUR_BOT_TOKEN";   // from @BotFather on Telegram
const char* CHAT_ID   = "YOUR_CHAT_ID";     // official's (or your test) chat
const char* LOCATION  = "River point 1";

// ---------- HARDWARE ----------
#define PH_PIN        34
#define TURB_PIN      35
#define DIVIDER_RATIO 1.5     // 10k/20k = 1.5, 10k/10k = 2.0, none = 1.0

// ---------- CALIBRATION (replace with your own readings) ----------
float PH7_VOLT   = 2.50;      // voltage in pH 7 buffer
float PH4_VOLT   = 3.04;      // voltage in pH 4 buffer
float CLEAR_VOLT = 4.10;      // turbidity voltage in clean water
float DIRTY_VOLT = 2.50;      // turbidity voltage in very muddy water

// ---------- ALERT SETTINGS ----------
const int ALERT_SCORE = 50;                     // score that counts as polluted
const int CONFIRM_COUNT = 5;                    // readings in a row before alert
const unsigned long READ_EVERY = 2000;          // ms
const unsigned long COOLDOWN = 10UL * 60000UL;  // gap between alerts
const unsigned long RETRY = 60000UL;            // gap after a failed send

WebServer server(80);
float phVolt, turbVolt, ph;
int score = 0, highCount = 0;
String status = "Starting";
unsigned long lastRead = 0, nextAlert = 0;

float readVoltage(int pin) {
  long sum = 0;
  for (int i = 0; i < 20; i++) {
    sum += analogReadMilliVolts(pin);   // factory-corrected reading
    delay(5);
  }
  return (sum / 20.0) / 1000.0 * DIVIDER_RATIO;
}

int calcScore() {
  // pH: 6.5 to 8.5 is normal; score reaches 100 at pH 4 or pH 11
  float phScore = 0;
  if (ph < 6.5) phScore = (6.5 - ph) / 2.5 * 100;
  if (ph > 8.5) phScore = (ph - 8.5) / 2.5 * 100;

  float turbScore = (CLEAR_VOLT - turbVolt) / (CLEAR_VOLT - DIRTY_VOLT) * 100;

  phScore = constrain(phScore, 0, 100);
  turbScore = constrain(turbScore, 0, 100);
  return (int)max(phScore, turbScore);  // worst value wins
}

bool sendAlert() {
  if (WiFi.status() != WL_CONNECTED) return false;
  WiFiClientSecure client;
  client.setInsecure();   // fine for a prototype, not for real deployment
  HTTPClient http;
  if (!http.begin(client, String("https://api.telegram.org/bot") + BOT_TOKEN + "/sendMessage"))
    return false;
  http.addHeader("Content-Type", "application/json");

  String msg = String("WATER POLLUTION ALERT\\nPlace: ") + LOCATION +
               "\\nPollution score: " + score + "%" +
               "\\npH: " + String(ph, 2) +
               "\\nTurbidity voltage: " + String(turbVolt, 2) + " V" +
               "\\nPlease verify with a lab sample.";
  String body = String("{\"chat_id\":\"") + CHAT_ID + "\",\"text\":\"" + msg + "\"}";

  int code = http.POST(body);
  http.end();
  return code == 200;
}

void handlePage() {
  String color = score >= ALERT_SCORE ? "#c62828" : "#2e7d32";
  if (status.startsWith("SENSOR")) color = "#ef6c00";
  String html = "<!DOCTYPE html><meta charset='utf-8'><meta http-equiv='refresh' content='3'>"
                "<meta name='viewport' content='width=device-width'>"
                "<body style='font-family:sans-serif;text-align:center'>";
  html += String("<h2>") + LOCATION + "</h2>";
  html += "<h1 style='color:" + color + "'>" + status + "</h1>";
  html += "<p style='font-size:48px'>" + String(score) + "%</p>";
  html += "<p>pH: " + String(ph, 2) + "</p>";
  html += "<p>pH voltage: " + String(phVolt, 2) + " V</p>";
  html += "<p>Turbidity voltage: " + String(turbVolt, 2) + " V</p>";
  server.send(200, "text/html", html);
}

// Data for the phone app: http://<board-ip>/data
void handleData() {
  String j = String("{\"location\":\"") + LOCATION + "\",\"status\":\"" + status +
             "\",\"score\":" + score + ",\"ph\":" + String(ph, 2) +
             ",\"phV\":" + String(phVolt, 2) + ",\"turbV\":" + String(turbVolt, 2) + "}";
  server.send(200, "application/json", j);
}

void setup() {
  Serial.begin(115200);
  analogReadResolution(12);
  analogSetAttenuation(ADC_11db);

  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  for (int i = 0; i < 30 && WiFi.status() != WL_CONNECTED; i++) delay(500);

  server.on("/", handlePage);
  server.on("/data", handleData);
  server.begin();
  Serial.println("Water monitor started");
}

void loop() {
  server.handleClient();
  if (millis() - lastRead < READ_EVERY) return;
  lastRead = millis();

  // Print the web address (also works if Wi-Fi connects late)
  if (WiFi.status() == WL_CONNECTED) {
    Serial.print("Page: http://");
    Serial.print(WiFi.localIP());
    Serial.print("  ");
  }

  phVolt = readVoltage(PH_PIN);
  turbVolt = readVoltage(TURB_PIN);
  ph = 7.0 - (phVolt - PH7_VOLT) / ((PH4_VOLT - PH7_VOLT) / 3.0);

  // A near-zero voltage or impossible pH means a wiring or sensor problem
  if (phVolt < 0.1 || turbVolt < 0.1 || ph < 0 || ph > 14) {
    status = "SENSOR FAULT - check wiring";
    score = 0;
    highCount = 0;
  } else {
    score = calcScore();
    if (score >= ALERT_SCORE) {
      if (highCount < CONFIRM_COUNT) highCount++;
    } else {
      highCount = 0;
    }
    if (highCount >= CONFIRM_COUNT) status = "POLLUTED";
    else if (score >= 25) status = "WARNING";
    else status = "NORMAL";
  }

  Serial.printf("pH %.2f (%.2f V) | Turb %.2f V | Score %d%% | %s\n",
                ph, phVolt, turbVolt, score, status.c_str());

  // signed subtraction stays correct when millis() rolls over
  if (highCount >= CONFIRM_COUNT && (long)(millis() - nextAlert) >= 0) {
    bool ok = sendAlert();
    Serial.println(ok ? "Alert sent" : "Alert FAILED, will retry");
    nextAlert = millis() + (ok ? COOLDOWN : RETRY);
  }
}
