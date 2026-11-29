#include "ble.h"
#include <WiFi.h>
#include <Preferences.h>
#include <NimBLEDevice.h>

#define BLE_NOME     ""
#define BLE_SERVICO  ""
#define BLE_CARAC    ""

#ifndef BLE_FALHAS_PARA_ABRIR
#define BLE_FALHAS_PARA_ABRIR 4          // tentativas de Wi-Fi seguidas sem sucesso
#endif
#ifndef BLE_JANELA_MANUAL_MS
#define BLE_JANELA_MANUAL_MS 180000UL    // aberto manualmente: fecha após 3 min sem uso
#endif
#ifndef BLE_TESTE_MS
#define BLE_TESTE_MS 20000UL             // tempo máximo para testar uma rede
#endif

enum Estado : uint8_t { DESLIGADO, ANUNCIANDO, TESTANDO, FECHANDO };

static volatile Estado _est = DESLIGADO;
static bool _origemManual = false;
static bool _pediuManual = false;
static unsigned long _tEstado = 0, _tAdv = 0;

static NimBLECharacteristic* _carac = nullptr;
static volatile bool _cliente = false;
static volatile bool _chegou = false;
static String _recebido;
static String _ssidTeste, _senhaTeste;
static volatile int _falhasSenha = 0, _falhasRede = 0;
static bool _novaRede = false;

// ---------------------------------------------------------------- callbacks BLE ----
class CbServidor : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer*, NimBLEConnInfo&) override {
    _cliente = true;
    Serial.println("[ble] celular conectou");
  }
  void onDisconnect(NimBLEServer*, NimBLEConnInfo&, int) override {
    _cliente = false;
    Serial.println("[ble] celular saiu");
  }
};

class CbCarac : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* c, NimBLEConnInfo&) override {
    if (_chegou || _est == TESTANDO) return;
    NimBLEAttValue v = c->getValue();
    String s;
    s.reserve(v.size());
    for (size_t i = 0; i < v.size(); i++) s += (char)v.data()[i];
    _recebido = s;
    _chegou = true;                       // quem trata é o loop, não esta callback
  }
};

// ------------------------------------------------------------- eventos do Wi-Fi ----
static void aoEventoWifi(arduino_event_id_t ev, arduino_event_info_t info) {
  if (ev != ARDUINO_EVENT_WIFI_STA_DISCONNECTED) return;
  if (_est != TESTANDO || millis() - _tEstado < 800) return;   // ignora eventos velhos
  uint8_t r = info.wifi_sta_disconnected.reason;
  if (r == WIFI_REASON_NO_AP_FOUND) _falhasRede++;
  else if (r == WIFI_REASON_AUTH_FAIL || r == WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT ||
           r == WIFI_REASON_HANDSHAKE_TIMEOUT || r == WIFI_REASON_MIC_FAILURE) _falhasSenha++;
}

// ------------------------------------------------------------------- utilitários ----
static void avisar(const char* texto) {
  Serial.printf("[ble] -> %s\n", texto);
  if (_carac) {
    _carac->setValue((const uint8_t*)texto, strlen(texto));
    _carac->notify();
  }
}

static void abrir(const char* motivo) {
  Serial.printf("[ble] abrindo (%s): anunciando %s\n", motivo, BLE_NOME);
  NimBLEDevice::init(BLE_NOME);
  NimBLEDevice::setMTU(247);
  NimBLEServer* srv = NimBLEDevice::createServer();
  srv->setCallbacks(new CbServidor());
  NimBLEService* svc = srv->createService(BLE_SERVICO);
  _carac = svc->createCharacteristic(BLE_CARAC, NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::NOTIFY);
  _carac->setCallbacks(new CbCarac());
  svc->start();

  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  NimBLEAdvertisementData dados, resposta;
  dados.setFlags(BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP);
  dados.addServiceUUID(BLE_SERVICO);
  resposta.setName(BLE_NOME);
  adv->setAdvertisementData(dados);
  adv->setScanResponseData(resposta);
  adv->enableScanResponse(true);
  adv->start();

  _cliente = false;
  _chegou = false;
  _est = ANUNCIANDO;
  _tEstado = millis();
}

static void fechar(const char* motivo) {
  Serial.printf("[ble] fechando (%s)\n", motivo);
  NimBLEDevice::deinit(true);
  _carac = nullptr;
  _cliente = false;
  _est = DESLIGADO;
}

static void falhou(const char* erro) {
  avisar(erro);
  WiFi.disconnect();
  _est = ANUNCIANDO;
  _tEstado = millis();
}

static void tratarRecebido() {
  String s = _recebido;
  _chegou = false;
  while (s.length() && (s.endsWith("\n") || s.endsWith("\r"))) s.remove(s.length() - 1);

  int v = s.indexOf(',');                  // separa na PRIMEIRA vírgula
  if (v < 1) { avisar("erro:rede"); return; }
  String ssid = s.substring(0, v);
  String senha = s.substring(v + 1);
  Serial.printf("[ble] recebi rede \"%s\" (senha com %u caracteres)\n", ssid.c_str(), (unsigned)senha.length());

  if (ssid.length() > 32) { avisar("erro:rede"); return; }
  if (senha.length() > 0 && (senha.length() < 8 || senha.length() > 63)) { avisar("erro:senha"); return; }

  _ssidTeste = ssid;
  _senhaTeste = senha;
  _falhasSenha = 0;
  _falhasRede = 0;
  avisar("conectando");
  _est = TESTANDO;
  _tEstado = millis();
  WiFi.disconnect();
  WiFi.mode(WIFI_STA);
  WiFi.begin(_ssidTeste.c_str(), _senhaTeste.c_str());
}

// ------------------------------------------------------------------- interface ----
void bleIniciar() {
  WiFi.onEvent(aoEventoWifi);
}

void bleAbrirManual() {
  _pediuManual = true;
}

bool bleTestando()   { return _est == TESTANDO || _est == FECHANDO; }
bool bleCliente()    { return _cliente; }
bool bleAnunciando() { return _est == ANUNCIANDO; }

bool bleRedeNova() {
  bool r = _novaRede;
  _novaRede = false;
  return r;
}

void bleLoop(bool wifiOk, bool temRede, uint8_t falhasWifi) {
  unsigned long agora = millis();
  bool disparou = _pediuManual;
  _pediuManual = false;

  switch (_est) {
    case DESLIGADO: {
      const char* motivo = nullptr;
      if (disparou)                                            { motivo = "manual";           _origemManual = true; }
      else if (!temRede)                                       { motivo = "sem rede salva";   _origemManual = false; }
      else if (!wifiOk && falhasWifi >= BLE_FALHAS_PARA_ABRIR) { motivo = "wifi nao conecta"; _origemManual = false; }
      if (motivo) abrir(motivo);
      break;
    }

    case ANUNCIANDO: {
      if (disparou) { _origemManual = true; _tEstado = agora; }
      if (_chegou) { tratarRecebido(); break; }

      if (!_cliente && agora - _tAdv >= 1000) {
        _tAdv = agora;
        NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
        if (!adv->isAdvertising()) adv->start();
      }

      if (!_cliente) {
        if (!_origemManual && wifiOk) fechar("wifi voltou");
        else if (_origemManual && agora - _tEstado > BLE_JANELA_MANUAL_MS) fechar("janela manual acabou");
      }
      break;
    }

    case TESTANDO: {
      bool passouInicio = (agora - _tEstado) > 800;
      if (passouInicio && WiFi.status() == WL_CONNECTED) {
        Preferences p;
        p.begin("rede", false);
        p.putString("ssid", _ssidTeste);
        p.putString("senha", _senhaTeste);
        p.end();
        Serial.printf("[ble] rede \"%s\" salva\n", _ssidTeste.c_str());
        avisar("ok");
        _novaRede = true;
        _est = FECHANDO;
        _tEstado = agora;
      } else if (_falhasSenha >= 2) {
        falhou("erro:senha");
      } else if (_falhasRede >= 3) {
        falhou("erro:rede");
      } else if (agora - _tEstado > BLE_TESTE_MS) {
        falhou(_falhasSenha > 0 ? "erro:senha" : (_falhasRede > 0 ? "erro:rede" : "erro:timeout"));
      }
      break;
    }

    case FECHANDO:
      if (agora - _tEstado > 1500) fechar("rede configurada");
      break;
  }
}