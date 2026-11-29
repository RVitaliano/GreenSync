#include <Arduino.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <PubSubClient.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include <DHT.h>
#include <Wire.h>
#include <U8g2lib.h>
#include "pinos.h"
#include "config.h"
#include "ota.h"
#include "ble.h"

#define T_SENSORES "greensync/" ID_VASO "/sensores"
#define T_STATUS   "greensync/" ID_VASO "/status"
#define T_COMANDOS "greensync/" ID_VASO "/comandos"
#define T_OTA      "greensync/" ID_VASO "/ota"

WiFiClientSecure rede;
PubSubClient mqtt(rede);
DHT dht(PIN_DHT, DHT_TIPO);

String redeSsid, redeSenha;
bool bombaLigada = false;
unsigned long bombaFim = 0;
unsigned long ultimoEnvio = 0, ultimaTentativaWifi = 0, ultimaTentativaMqtt = 0;
bool wifiAnterior = false, publicarJa = false;
uint8_t falhasWifi = 0;
String idsVistos[8];
uint8_t idxIds = 0;

// últimas leituras válidas
float tempAtual = 0, arAtual = 0;
int soloAtual = 0, soloBruto = 0;
float phSim = 6.5f;                                // pH segue simulado (ADR-024)
bool temLeitura = false;                           // já houve ao menos uma leitura válida

// ------------------------------------------------------------ LEDs e display ----
// Display OPCIONAL: se o módulo não responder no I2C, o firmware segue sem ele.
// Troque para 1 se o seu módulo for SH1106 (alguns "1,3 pol." são).
#ifndef TELA_SH1106
#define TELA_SH1106 0
#endif
#if TELA_SH1106
U8G2_SH1106_128X64_NONAME_F_HW_I2C tela(U8G2_R0, U8X8_PIN_NONE, PIN_SCL, PIN_SDA);
#else
U8G2_SSD1306_128X64_NONAME_F_HW_I2C tela(U8G2_R0, U8X8_PIN_NONE, PIN_SCL, PIN_SDA);
#endif
bool telaOk = false;

void indicadoresIniciar() {
  pinMode(PIN_LED_WIFI, OUTPUT);
  pinMode(PIN_LED_BLE, OUTPUT);
  pinMode(PIN_LED, OUTPUT);            // LED da placa: acende com a bomba ligada
  digitalWrite(PIN_LED_WIFI, LOW);
  digitalWrite(PIN_LED_BLE, LOW);
  digitalWrite(PIN_LED, LOW);
}

void telaIniciar() {
  Wire.begin(PIN_SDA, PIN_SCL);
  uint8_t endereco = 0;
  for (uint8_t a : {0x3C, 0x3D}) {
    Wire.beginTransmission(a);
    if (Wire.endTransmission() == 0) { endereco = a; break; }
  }
  if (!endereco) { Serial.println("[tela] nenhum display no I2C (SDA 21, SCL 22): seguindo sem tela"); return; }
  tela.setI2CAddress(endereco << 1);
  tela.begin();
  tela.setBusClock(400000);
  telaOk = true;
  Serial.printf("[tela] display encontrado em 0x%02X\n", endereco);
}

void telaDesenhar() {
  char l[32];
  tela.clearBuffer();
  tela.setFont(u8g2_font_6x10_tf);
  snprintf(l, sizeof l, "GreenSync v%s", FW_VERSION);
  tela.drawStr(0, 10, l);
  if (temLeitura) {
    snprintf(l, sizeof l, "Ar %.1fC  %.0f%%", tempAtual, arAtual);
    tela.drawStr(0, 24, l);
    snprintf(l, sizeof l, "Solo %d%%  pH %.1f", soloAtual, phSim);
    tela.drawStr(0, 36, l);
  } else {
    tela.drawStr(0, 24, "Ar --");
    tela.drawStr(0, 36, "Solo --  pH --");
  }
  snprintf(l, sizeof l, "Bomba: %s", bombaLigada ? "LIGADA" : "desligada");
  tela.drawStr(0, 48, l);
  if (bleCliente())            snprintf(l, sizeof l, "BLE: app conectado");
  else if (bleAnunciando())    snprintf(l, sizeof l, "BLE: aguardando app");
  else                         snprintf(l, sizeof l, "WiFi %s MQTT %s",
                                        WiFi.status() == WL_CONNECTED ? "ok" : "--", mqtt.connected() ? "ok" : "--");
  tela.drawStr(0, 60, l);
  tela.sendBuffer();
}

// LED Wi-Fi: apagado sem rede, piscando enquanto conecta, aceso conectado.
// LED BLE: apagado, piscando enquanto anuncia, aceso com o app conectado.
void atualizarIndicadores() {
  unsigned long t = millis();
  if (WiFi.status() == WL_CONNECTED)  digitalWrite(PIN_LED_WIFI, HIGH);
  else if (!redeSsid.isEmpty())       digitalWrite(PIN_LED_WIFI, (t / 300) % 2);
  else                                digitalWrite(PIN_LED_WIFI, LOW);

  if (bleCliente() || bleTestando())  digitalWrite(PIN_LED_BLE, HIGH);
  else if (bleAnunciando())           digitalWrite(PIN_LED_BLE, (t / 500) % 2);
  else                                digitalWrite(PIN_LED_BLE, LOW);

  static unsigned long ultimaTela = 0;
  if (telaOk && (t - ultimaTela) >= 500) { ultimaTela = t; telaDesenhar(); }
}

// ---------------------------------------------------------------- rede salva ----
void carregarRede() {
  Preferences p;
  p.begin("rede", false);
  redeSsid = p.getString("ssid", "");
  redeSenha = p.getString("senha", "");
  p.end();
  if (redeSsid.isEmpty()) {            // sem rede salva: usa a de teste (se houver)
    redeSsid = WIFI_SSID_TESTE;
    redeSenha = WIFI_SENHA_TESTE;
  }
}

// ---------------------------------------------------------------------- bomba ----
void bomba(bool ligar) {
  if (bombaLigada == ligar) return;
  bombaLigada = ligar;
  digitalWrite(PIN_LED, ligar ? HIGH : LOW);     // LED da placa acompanha a bomba
#if BOMBA_REAL
  digitalWrite(PIN_RELE, ligar ? LOW : HIGH);   // relé ativo em LOW
#endif
  publicarJa = true;
  Serial.printf("[bomba] %s%s\n", ligar ? "LIGADA" : "desligada",
                BOMBA_REAL ? "" : " (simulada: o rele fica desligado)");
}

void controlarBomba() {
  if (bombaLigada && (long)(millis() - bombaFim) >= 0) bomba(false);
}

// ---------------------------------------------------------------------- wi-fi ----
void garantirWifi() {
  bool agora = (WiFi.status() == WL_CONNECTED);
  if (agora && !wifiAnterior) Serial.printf("[wifi] conectado, IP %s\n", WiFi.localIP().toString().c_str());
  if (!agora && wifiAnterior) Serial.println("[wifi] caiu");
  wifiAnterior = agora;
  if (agora) { falhasWifi = 0; return; }
  if (bleTestando()) return;

  if (redeSsid.isEmpty()) {
    static unsigned long aviso = 0;
    if (millis() - aviso > 10000) { aviso = millis(); Serial.println("[wifi] sem rede configurada, aguardando o app pelo BLE"); }
    return;
  }
  if (ultimaTentativaWifi != 0 && (millis() - ultimaTentativaWifi) < 15000) return;
  ultimaTentativaWifi = millis();
  if (falhasWifi < 255) falhasWifi++;
  Serial.printf("[wifi] conectando em %s...\n", redeSsid.c_str());
  WiFi.disconnect();
  WiFi.mode(WIFI_STA);
  WiFi.begin(redeSsid.c_str(), redeSenha.c_str());
}

// ----------------------------------------------------------------------- mqtt ----
void aoReceber(char* topico, byte* dados, unsigned int n) {
  JsonDocument doc;
  if (deserializeJson(doc, dados, n)) { Serial.println("[mqtt] json invalido"); return; }
  const char* acao = doc["acao"] | "";
  Serial.printf("[mqtt] comando: %s\n", acao);

  if (otaOcupada()) { Serial.println("[mqtt] ocupado com OTA, comando ignorado"); return; }
  if (strcmp(acao, "atualizar") == 0 || strcmp(acao, "reverter") == 0) {
    otaProcessarComando(doc, bombaLigada);
    return;
  }

  if (strcmp(acao, "regar") == 0) {
    const char* id = doc["id"] | "";
    if (id[0]) {                                  // QoS 1 pode entregar duas vezes
      for (int i = 0; i < 8; i++) {
        if (idsVistos[i] == id) { Serial.println("[mqtt] id repetido, ignorado"); return; }
      }
      idsVistos[idxIds] = id;
      idxIds = (idxIds + 1) % 8;
    }
    if (bombaLigada) { Serial.println("[bomba] ja esta ligada, ignorado"); return; }
    unsigned long dur = (unsigned long)(doc["duracao_s"] | 5);
    if (dur < 1) dur = 1;
    if (dur > BOMBA_MAX_S) dur = BOMBA_MAX_S;     // teto do firmware, manda quem for
    bomba(true);
    bombaFim = millis() + dur * 1000UL;
  }
}

void garantirMqtt() {
  if (WiFi.status() != WL_CONNECTED || mqtt.connected()) return;
  if (bombaLigada) return;                         // nunca tenta conectar com a bomba ligada
  if (ultimaTentativaMqtt != 0 && (millis() - ultimaTentativaMqtt) < 5000) return;
  ultimaTentativaMqtt = millis();
  Serial.print("[mqtt] conectando... ");
  if (mqtt.connect(ID_VASO "-wroom", MQTT_USUARIO, MQTT_SENHA,
                   T_STATUS, 1, true, "{\"status\":\"offline\"}")) {
    Serial.println("ok");
    mqtt.subscribe(T_COMANDOS, 1);
    mqtt.publish(T_STATUS, "{\"status\":\"online\",\"fw\":\"" FW_VERSION "\"}", true);
    publicarJa = true;
  } else {
    Serial.printf("falhou (rc=%d)\n", mqtt.state());
  }
}

// -------------------------------------------------------------------- sensores ----
int lerSoloBruto() {                               // média de 16 leituras (o ADC do ESP32 é ruidoso)
  long soma = 0;
  for (int i = 0; i < 16; i++) { soma += analogRead(PIN_SOLO); delayMicroseconds(200); }
  return (int)(soma / 16);
}

int soloPercentual(int bruto) {                    // seco = 0 %, molhado = 100 %
  long p = map(bruto, SOLO_SECO, SOLO_MOLHADO, 0, 100);
  return (int)constrain(p, 0, 100);
}

// Lê DHT22 + solo. Devolve false se ainda não deu o intervalo mínimo ou se o DHT falhou.
bool lerSensores() {
  static unsigned long ultimoDht = 0;
  if (ultimoDht != 0 && (millis() - ultimoDht) < 2100) return false;   // o DHT precisa de ~2 s entre leituras
  ultimoDht = millis();

  float t = dht.readTemperature();
  float u = dht.readHumidity();
  if (isnan(t) || isnan(u)) {
    Serial.println("[dht] falhou: confira o fio DATA no D27, a alimentacao e o tipo (DHT22 ou DHT11)");
    return false;                                  // leitura inválida nunca é publicada
  }
  tempAtual = t;
  arAtual = u;
  temLeitura = true;
  soloBruto = lerSoloBruto();
  soloAtual = soloPercentual(soloBruto);
  Serial.printf("[sensores] ar %.1f C, %.0f %% | solo bruto=%d -> %d %%\n", tempAtual, arAtual, soloBruto, soloAtual);
  return true;
}

void simularPh() {
  phSim += random(-2, 3) / 100.0f;
  phSim = constrain(phSim, 6.0f, 7.0f);
}

void publicarLeitura() {
  JsonDocument doc;
  doc["ph"] = round(phSim * 10) / 10.0;
  doc["umidade_solo"] = soloAtual;
  doc["temperatura_ar"] = round(tempAtual * 10) / 10.0;
  doc["umidade_ar"] = (int)round(arAtual);
  doc["bomba_ligada"] = bombaLigada;
  char buf[200];
  size_t n = serializeJson(doc, buf, sizeof(buf));
  bool ok = mqtt.publish(T_SENSORES, (const uint8_t*)buf, n);
  Serial.printf("[mqtt] %s -> %s\n", buf, ok ? "ok" : "FALHOU");
}

// ------------------------------------------------------------------ setup/loop ----
void setup() {
  pinMode(PIN_RELE, OUTPUT);
  digitalWrite(PIN_RELE, HIGH);        // relé desligado desde o primeiro instante
  Serial.begin(115200);
  delay(200);
  Serial.printf("\nGreenSync %s v%s\n", FW_ALVO, FW_VERSION);
  randomSeed(esp_random());
  indicadoresIniciar();
  telaIniciar();
  dht.begin();
  carregarRede();
#if TLS_INSEGURO
  rede.setInsecure();
#endif
  rede.setTimeout(5);
  WiFi.persistent(false);
  mqtt.setServer(MQTT_HOST, MQTT_PORTA);
  mqtt.setBufferSize(512);
  mqtt.setKeepAlive(15);
  mqtt.setCallback(aoReceber);
  otaIniciar(mqtt, T_OTA);
  bleIniciar();
}

void loop() {
  controlarBomba();
  garantirWifi();
  garantirMqtt();
  if (mqtt.connected()) mqtt.loop();
  otaLoop(mqtt.connected());
  bleLoop(WiFi.status() == WL_CONNECTED, !redeSsid.isEmpty(), falhasWifi);
  if (bleRedeNova()) { carregarRede(); falhasWifi = 0; }
  atualizarIndicadores();

  bool devePublicar = publicarJa || ultimoEnvio == 0 || (millis() - ultimoEnvio) >= INTERVALO_MS;
  if (mqtt.connected() && devePublicar && lerSensores()) {
    publicarJa = false;
    ultimoEnvio = millis();
    simularPh();
    publicarLeitura();
  }
}