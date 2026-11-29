// GreenSync - firmware do ESP32-S3 (voz, wake word "Hi, ESP", BLE e display) - v0.3.0
#include <Arduino.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include <Wire.h>
#include <U8g2lib.h>
#include <ESP_I2S.h>
#include <ESP_SR.h>
#include "pinos.h"
#include "config.h"
#include "ble.h"

#define TAXA_MIC        16000
#define MAX_AMOSTRAS    ((size_t)TAXA_MIC * GRAVACAO_MAX_S)
#define MIN_AMOSTRAS    ((size_t)TAXA_MIC * 6 / 10)       // menos de 0,6 s é ignorado
#define SILENCIO_LIMIAR 800                               // volume mínimo para considerar voz
#define SILENCIO_MS     1000                              // tempo de silêncio (ms) para encerrar a gravação

U8G2_SSD1306_128X64_NONAME_F_HW_I2C tela(TELA_GIRO, U8X8_PIN_NONE, PIN_SCL, PIN_SDA);
bool telaOk = false;

I2SClass i2sMic;
I2SClass i2sAmp;

uint8_t* bufEnvio = nullptr;                              // 44 bytes de cabeçalho WAV + PCM
int16_t* pcm = nullptr;

volatile bool wakeWordDetectada = false;
bool srAtivo = false;

// Credenciais carregadas da NVS (Preferences)
String wifiSsid = "";
String wifiSenha = "";
uint8_t falhasWifi = 0;
unsigned long ultimaTentativaWifi = 0;
bool mostrandoTelaBle = false;

enum Rosto { R_NEUTRO, R_OUVINDO, R_PENSANDO, R_FALANDO, R_ERRO };

// ------------------------------------------------------------------------ tela ----
void telaIniciar() {
  Wire.begin(PIN_SDA, PIN_SCL);
  uint8_t endereco = 0;
  for (uint8_t a : {0x3C, 0x3D}) {
    Wire.beginTransmission(a);
    if (Wire.endTransmission() == 0) { endereco = a; break; }
  }
  if (!endereco) { Serial.println("[tela] nenhum display no I2C: seguindo sem tela"); return; }
  tela.setI2CAddress(endereco << 1);
  tela.begin();
  tela.setBusClock(400000);
  telaOk = true;
  Serial.printf("[tela] display em 0x%02X\n", endereco);
}

void desenharRosto(Rosto r, bool boca = false) {
  if (!telaOk) return;
  tela.clearBuffer();
  switch (r) {
    case R_NEUTRO:
      tela.drawDisc(38, 24, 8); tela.drawDisc(90, 24, 8);
      tela.drawLine(44, 48, 54, 54); tela.drawLine(54, 54, 74, 54); tela.drawLine(74, 54, 84, 48);
      break;
    case R_OUVINDO:
      tela.drawDisc(38, 24, 11); tela.drawDisc(90, 24, 11);
      tela.drawFilledEllipse(64, 52, 6, 4);
      break;
    case R_PENSANDO:
      tela.drawHLine(28, 24, 20); tela.drawHLine(80, 24, 20);
      tela.drawHLine(54, 52, 20);
      break;
    case R_FALANDO:
      tela.drawDisc(38, 24, 8); tela.drawDisc(90, 24, 8);
      if (boca) tela.drawFilledEllipse(64, 50, 12, 7); else tela.drawFilledEllipse(64, 52, 12, 2);
      break;
    case R_ERRO:
      tela.drawLine(30, 16, 46, 32); tela.drawLine(46, 16, 30, 32);
      tela.drawLine(82, 16, 98, 32); tela.drawLine(98, 16, 82, 32);
      tela.drawLine(44, 54, 54, 48); tela.drawLine(54, 48, 74, 48); tela.drawLine(74, 48, 84, 54);
      break;
  }
  tela.sendBuffer();
}

void desenharTelaBle(bool testando) {
  if (!telaOk) return;
  tela.clearBuffer();
  tela.setFont(u8g2_font_7x13B_tf);
  tela.drawStr(0, 16, "Configurar Wi-Fi");
  tela.setFont(u8g2_font_7x13_tf);
  if (testando) {
    tela.drawStr(0, 36, "Testando rede...");
  } else {
    tela.drawStr(0, 36, "BLE: GreenSync_BLE");
    tela.drawStr(0, 54, "Abra o app");
  }
  tela.sendBuffer();
}

void desenharDados(const String& json) {
  if (!telaOk) return;
  JsonDocument d;
  char l[32];
  bool ok = !deserializeJson(d, json);
  tela.clearBuffer();
  tela.setFont(u8g2_font_7x13B_tf);
  tela.drawStr(0, 12, "Como estou:");
  tela.setFont(u8g2_font_7x13_tf);
  if (ok) {
    snprintf(l, sizeof l, "pH %.1f", d["ph"] | 0.0f);           tela.drawStr(0, 30, l);
    snprintf(l, sizeof l, "Solo %.0f%%", d["solo"] | 0.0f);     tela.drawStr(64, 30, l);
    snprintf(l, sizeof l, "Temp %.1fC", d["temp"] | 0.0f);      tela.drawStr(0, 46, l);
    snprintf(l, sizeof l, "Ar %.0f%%", d["ar"] | 0.0f);         tela.drawStr(64, 46, l);
    if (d["atuais"].is<bool>() && !d["atuais"].as<bool>()) tela.drawStr(0, 62, "(dados antigos)");
  } else {
    tela.drawStr(0, 30, "sem dados");
  }
  tela.sendBuffer();
}

// ------------------------------------------------------------------- Wi-Fi / NVS ----
void carregarRedeSalva() {
  Preferences p;
  p.begin("rede", true);
  wifiSsid  = p.getString("ssid", "");
  wifiSenha = p.getString("senha", "");
  p.end();

  if (wifiSsid.length() > 0) {
    Serial.printf("[wifi] rede salva na NVS: \"%s\"\n", wifiSsid.c_str());
  } else {
    Serial.println("[wifi] nenhuma rede salva na NVS (aguardando BLE)");
  }
}

void tentarConectarWifi(bool aguardar) {
  if (wifiSsid.length() == 0) return;
  Serial.printf("[wifi] conectando em %s", wifiSsid.c_str());
  WiFi.mode(WIFI_STA);
  WiFi.begin(wifiSsid.c_str(), wifiSenha.c_str());
  if (!aguardar) { Serial.println("..."); return; }

  unsigned long t0 = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - t0 < 10000) {
    delay(300);
    Serial.print(".");
  }
  if (WiFi.status() == WL_CONNECTED) {
    falhasWifi = 0;
    Serial.printf(" ok, IP %s\n", WiFi.localIP().toString().c_str());
  } else {
    falhasWifi++;
    Serial.printf(" falhou (%u)\n", falhasWifi);
  }
}

// ------------------------------------------------------------------- áudio + SR ----
void onSrEvent(sr_event_t event, int command_id, int phrase_id) {
  if (event == SR_EVENT_WAKEWORD) {
    Serial.println("[sr] Wake word 'Hi, ESP' detectada!");
    wakeWordDetectada = true;
  }
}

void micIniciar() {
  i2sMic.setPins(PIN_MIC_SCK, PIN_MIC_WS, -1, PIN_MIC_SD);
  if (!i2sMic.begin(I2S_MODE_STD, TAXA_MIC, I2S_DATA_BIT_WIDTH_32BIT, I2S_SLOT_MODE_MONO, I2S_STD_SLOT_LEFT)) {
    Serial.println("[mic] ERRO ao iniciar I2S do microfone");
    return;
  }
  if (!i2sMic.configureRX(TAXA_MIC, I2S_DATA_BIT_WIDTH_32BIT, I2S_SLOT_MODE_MONO, I2S_RX_TRANSFORM_32_TO_16)) {
    Serial.println("[mic] ERRO ao configurar transformacao 32->16 bits");
  }
}

void srIniciar() {
  ESP_SR.onEvent(onSrEvent);
  if (ESP_SR.begin(i2sMic, NULL, 0, SR_CHANNELS_MONO, SR_MODE_WAKEWORD)) {
    srAtivo = true;
    Serial.println("[sr] ESP-SR ativo (aguardando 'Hi, ESP')");
  } else {
    srAtivo = false;
    Serial.println("[sr] ERRO ao iniciar ESP-SR (verifique a particao 'model')");
  }
}

void ampIniciar(uint32_t taxa = 24000) {
  i2sAmp.end();
  i2sAmp.setPins(PIN_AMP_BCLK, PIN_AMP_LRC, PIN_AMP_DIN, -1);
  if (!i2sAmp.begin(I2S_MODE_STD, taxa, I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_STEREO)) {
    Serial.println("[amp] ERRO ao iniciar I2S do amplificador");
  }
}

size_t gravar(unsigned long fixoMs) {
  static int16_t tmp[256];
  size_t n = 0, descartar = TAXA_MIC / 5;
  int32_t pico = 0;
  unsigned long t0 = millis();
  unsigned long ultimaVoz = millis();
  bool falou = false;

  while (n < MAX_AMOSTRAS) {
    if (fixoMs) {
      if (millis() - t0 >= fixoMs) break;
      if (falou && millis() - ultimaVoz >= SILENCIO_MS) break;
    } else if (digitalRead(PIN_BOTAO) == HIGH && millis() - t0 > 200) {
      break;
    }

    size_t lidos = i2sMic.readBytes((char*)tmp, sizeof(tmp));
    int32_t picoBloco = 0;
    for (size_t i = 0; i < lidos / 2 && n < MAX_AMOSTRAS; i++) {
      if (descartar) { descartar--; continue; }
      int32_t v = (int32_t)tmp[i] * 2;
      if (v > 32767) v = 32767;
      if (v < -32768) v = -32768;
      if (abs(v) > picoBloco) picoBloco = abs(v);
      if (abs(v) > pico) pico = abs(v);
      pcm[n++] = (int16_t)v;
    }
    if (picoBloco > SILENCIO_LIMIAR) {
      falou = true;
      ultimaVoz = millis();
    }
  }
  Serial.printf("[mic] %u amostras (%.1f s), pico %d de 32767\n", (unsigned)n, n / (float)TAXA_MIC, (int)pico);
  if (pico < 50) Serial.println("[mic] pico muito baixo: confira SCK/WS/SD, 3V3, GND e L/R no GND");
  return n;
}

void montarCabecalhoWav(uint8_t* h, uint32_t bytesPcm, uint32_t taxa) {
  uint32_t v32; uint16_t v16;
  memcpy(h, "RIFF", 4);  v32 = 36 + bytesPcm; memcpy(h + 4, &v32, 4);
  memcpy(h + 8, "WAVEfmt ", 8);
  v32 = 16; memcpy(h + 16, &v32, 4);
  v16 = 1;  memcpy(h + 20, &v16, 2);
  v16 = 1;  memcpy(h + 22, &v16, 2);
  memcpy(h + 24, &taxa, 4);
  v32 = taxa * 2; memcpy(h + 28, &v32, 4);
  v16 = 2;  memcpy(h + 32, &v16, 2);
  v16 = 16; memcpy(h + 34, &v16, 2);
  memcpy(h + 36, "data", 4);
  memcpy(h + 40, &bytesPcm, 4);
}

void tocarPcm(const int16_t* s, size_t frames, uint32_t taxa, uint16_t canais, bool animar) {
  ampIniciar(taxa);
  static int16_t saida[512];
  unsigned long ultimaBoca = 0;
  bool boca = false;
  for (size_t i = 0; i < frames; i += 256) {
    size_t k = min((size_t)256, frames - i);
    for (size_t j = 0; j < k; j++) {
      float v = s[(i + j) * canais] * AMP_GANHO;
      if (v > 32767) v = 32767;
      if (v < -32768) v = -32768;
      saida[2 * j] = saida[2 * j + 1] = (int16_t)v;
    }
    i2sAmp.write((const uint8_t*)saida, k * 4);
    if (animar && millis() - ultimaBoca > 200) { ultimaBoca = millis(); boca = !boca; desenharRosto(R_FALANDO, boca); }
  }
  memset(saida, 0, sizeof(saida));
  i2sAmp.write((const uint8_t*)saida, sizeof(saida));
}

bool tocarWav(const uint8_t* w, size_t len, bool animar) {
  if (len < 44 || memcmp(w, "RIFF", 4) || memcmp(w + 8, "WAVE", 4)) { Serial.println("[audio] resposta nao e WAV"); return false; }
  uint32_t taxa = 24000; uint16_t canais = 1; size_t dPos = 0, dLen = 0;
  size_t pos = 12;
  while (pos + 8 <= len) {
    uint32_t sz; memcpy(&sz, w + pos + 4, 4);
    if (!memcmp(w + pos, "fmt ", 4)) { memcpy(&canais, w + pos + 10, 2); memcpy(&taxa, w + pos + 12, 4); }
    else if (!memcmp(w + pos, "data", 4)) {
      dPos = pos + 8;
      dLen = (sz == 0 || sz > len - dPos) ? len - dPos : sz;
      break;
    }
    pos += 8 + sz + (sz & 1);
  }
  if (!dPos || canais < 1) { Serial.println("[audio] WAV sem bloco data"); return false; }
  Serial.printf("[audio] tocando %u bytes a %u Hz\n", (unsigned)dLen, (unsigned)taxa);
  tocarPcm((const int16_t*)(w + dPos), dLen / 2 / canais, taxa, canais, animar);
  return true;
}

void bipe(uint16_t freq = 440, uint16_t ms = 1000) {
  const uint32_t taxa = 24000;
  size_t frames = (taxa * ms) / 1000;
  int16_t* b = (int16_t*)ps_malloc(frames * sizeof(int16_t));
  if (!b) return;
  for (size_t i = 0; i < frames; i++) b[i] = (int16_t)(sinf(2 * PI * freq * i / taxa) * 8000);
  tocarPcm(b, frames, taxa, 1, false);
  free(b);
}

// --------------------------------------------------------------------- backend ----
bool perguntar(size_t amostras, uint8_t** resp, size_t* respLen, String& telaModo, String& dados) {
  *resp = nullptr; *respLen = 0;
  montarCabecalhoWav(bufEnvio, amostras * 2, TAXA_MIC);

  WiFiClientSecure cli;
#if TLS_INSEGURO
  cli.setInsecure();
#endif
  HTTPClient http;
  http.useHTTP10(true);
  http.setTimeout(45000);
  if (!http.begin(cli, String(BACKEND_URL) + "/audio")) { Serial.println("[http] begin falhou"); return false; }
  http.addHeader("Content-Type", "audio/wav");
  http.addHeader("X-API-Key", API_KEY);
  http.addHeader("X-Device-Id", ID_VASO);
  const char* cab[] = {"X-Tela", "X-Dados"};
  http.collectHeaders(cab, 2);

  Serial.printf("[http] enviando %u bytes...\n", (unsigned)(44 + amostras * 2));
  int code = http.POST(bufEnvio, 44 + amostras * 2);
  Serial.printf("[http] resposta %d\n", code);
  if (code != HTTP_CODE_OK) {
    if (code == 401) Serial.println("[http] chave invalida (API_KEY)");
    else if (code == 422) Serial.println("[http] audio recusado pelo backend");
    else if (code == 429) Serial.println("[http] limite de perguntas, espere um pouco");
    http.end();
    return false;
  }
  telaModo = http.header("X-Tela");
  dados = http.header("X-Dados");

  int tam = http.getSize();
  size_t cap = tam > 0 ? (size_t)tam : 2 * 1024 * 1024;
  uint8_t* b = (uint8_t*)ps_malloc(cap);
  if (!b) { Serial.println("[http] sem memoria para a resposta"); http.end(); return false; }
  WiFiClient* s = http.getStreamPtr();
  size_t n = 0;
  unsigned long ult = millis();
  while ((http.connected() || s->available()) && n < cap) {
    if (tam > 0 && n >= (size_t)tam) break;
    size_t disp = s->available();
    if (disp) {
      int r = s->readBytes(b + n, min(disp, cap - n));
      if (r > 0) { n += r; ult = millis(); }
    } else {
      if (millis() - ult > 15000) break;
      delay(2);
    }
  }
  http.end();
  Serial.printf("[http] recebi %u bytes (tela=%s)\n", (unsigned)n, telaModo.c_str());
  if (n < 44) { free(b); return false; }
  *resp = b; *respLen = n;
  return true;
}

// ------------------------------------------------------------------ ciclo todo ----
void conversar(unsigned long fixoMs) {
  if (WiFi.status() != WL_CONNECTED) {
    Serial.println("[voz] sem Wi-Fi: configure a rede pelo app via BLE");
    desenharRosto(R_ERRO);
    delay(1500);
    desenharRosto(R_NEUTRO);
    return;
  }

  if (srAtivo) ESP_SR.pause();

  desenharRosto(R_OUVINDO);
  Serial.println("[voz] ouvindo...");
  size_t n = gravar(fixoMs);
  if (n < MIN_AMOSTRAS) {
    Serial.println("[voz] muito curto, ignorado");
    desenharRosto(R_NEUTRO);
    if (srAtivo) ESP_SR.resume();
    return;
  }

  desenharRosto(R_PENSANDO);
  uint8_t* resp = nullptr; size_t respLen = 0;
  String modo, dados;
  if (!perguntar(n, &resp, &respLen, modo, dados)) {
    desenharRosto(R_ERRO);
    delay(2000);
    desenharRosto(R_NEUTRO);
    if (srAtivo) ESP_SR.resume();
    return;
  }
  bool mostrarDados = (modo == "dados");
  if (mostrarDados) desenharDados(dados); else desenharRosto(R_FALANDO, false);
  tocarWav(resp, respLen, !mostrarDados);
  free(resp);
  if (mostrarDados) { delay(TELA_DADOS_MS); }
  desenharRosto(R_NEUTRO);

  if (srAtivo) ESP_SR.resume();
}

void setup() {
  Serial.begin(115200);
  delay(1500);
  pinMode(PIN_BOTAO, INPUT_PULLUP);
  Serial.printf("\nGreenSync %s v%s | PSRAM: %u bytes\n", FW_ALVO, FW_VERSION, (unsigned)ESP.getPsramSize());

  bufEnvio = (uint8_t*)ps_malloc(44 + MAX_AMOSTRAS * 2);
  if (!bufEnvio) { Serial.println("ERRO: sem PSRAM (confira memory_type no platformio.ini)"); while (true) delay(1000); }
  pcm = (int16_t*)(bufEnvio + 44);

  telaIniciar();
  desenharRosto(R_PENSANDO);
  micIniciar();
  ampIniciar();
  bleIniciar();
  carregarRedeSalva();
  tentarConectarWifi(true);
  srIniciar();
  desenharRosto(R_NEUTRO);
  Serial.println("Pronto: diga 'Hi, ESP', segure BOOT ou envie 'f' (falar) / 't' (bipe) / 'b' (abrir BLE).");
}

void loop() {
  bool wifiOk = (WiFi.status() == WL_CONNECTED);
  bool temRede = (wifiSsid.length() > 0);

  // Tenta reconectar periodicamente se houver rede salva e o BLE não estiver testando outra
  if (temRede && !wifiOk && !bleTestando() && millis() - ultimaTentativaWifi > 15000) {
    ultimaTentativaWifi = millis();
    falhasWifi++;
    tentarConectarWifi(false);
  }
  if (wifiOk) falhasWifi = 0;

  bleLoop(wifiOk, temRede, falhasWifi);

  if (bleRedeNova()) {
    carregarRedeSalva();
    falhasWifi = 0;
  }

  // Atualiza OLED quando o BLE abre/fecha
  bool emBle = bleAnunciando() || bleTestando();
  if (emBle) {
    static bool ultimoTestando = false;
    if (!mostrandoTelaBle || ultimoTestando != bleTestando()) {
      mostrandoTelaBle = true;
      ultimoTestando = bleTestando();
      desenharTelaBle(ultimoTestando);
    }
  } else if (mostrandoTelaBle) {
    mostrandoTelaBle = false;
    desenharRosto(R_NEUTRO);
  }

  static unsigned long ultimoAviso = 0;
  if (millis() - ultimoAviso > 5000) {
    ultimoAviso = millis();
    Serial.printf("[vivo] wifi=%s sr=%s ble=%s pronto\n",
                  wifiOk ? "ok" : "--",
                  srAtivo ? "ok" : "off",
                  emBle ? "on" : "off");
  }

  if (wakeWordDetectada) {
    wakeWordDetectada = false;
    bipe(880, 150);
    conversar(GRAVACAO_WAKE_MS);
  }

  if (digitalRead(PIN_BOTAO) == LOW) {
    delay(40);
    if (digitalRead(PIN_BOTAO) == LOW) conversar(0);
  }

  if (Serial.available()) {
    char c = Serial.read();
    if (c == 'f') conversar(5000);
    else if (c == 't') { Serial.println("[amp] bipe 440 Hz"); bipe(440, 1000); }
    else if (c == 'b') { Serial.println("[ble] abertura manual solicitada"); bleAbrirManual(); }
  }
}