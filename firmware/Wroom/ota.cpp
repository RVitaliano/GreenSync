#include "config.h"
#include "ota.h"
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include <Update.h>
#include <Preferences.h>
#include "esp_ota_ops.h"
#include "mbedtls/md.h"

// Padrões (podem ser trocados no config.h)
#ifndef OTA_TLS_INSEGURO
#define OTA_TLS_INSEGURO 1                      // 1 = não valida o certificado (só bancada)
#endif
#ifndef OTA_URL_PREFIXO
#define OTA_URL_PREFIXO "https://github.com/"   // só aceita baixar daqui
#endif
#ifndef OTA_MAX_BOOTS
#define OTA_MAX_BOOTS 3                         // boots sem confirmar antes de voltar
#endif
#ifndef OTA_CONFIRMA_MAX_MS
#define OTA_CONFIRMA_MAX_MS 300000UL            // 5 min para confirmar a versão nova
#endif

static PubSubClient* _mqtt = nullptr;
static const char* _topico = nullptr;
static bool _ocupada = false;

// mensagem final a publicar assim que houver conexão (ok / falhou / revertido)
static bool _msgPend = false, _msgNoNvs = false;
static String _mAlvo, _mEstado, _mId, _mVersao, _mErro;

static bool _pend = false;      // versão nova aguardando confirmação

static String _ids[8];          // ids de comando já vistos (QoS 1 pode repetir)
static uint8_t _idx = 0;

static bool jaVisto(const String& id) { for (auto& s : _ids) if (s == id) return true; return false; }
static void marcarVisto(const String& id) { _ids[_idx] = id; _idx = (_idx + 1) % 8; }

static bool hex64(const String& s) {
  if (s.length() != 64) return false;
  for (size_t i = 0; i < 64; i++) if (!isxdigit((unsigned char)s[i])) return false;
  return true;
}

static bool publicar(const String& alvo, const char* estado, const String& id,
                     const String& versao, const String& erro) {
  if (!_mqtt || !_mqtt->connected()) return false;
  JsonDocument d;
  d["alvo"] = alvo;
  d["id"] = id;
  d["estado"] = estado;
  d["versao"] = versao;
  if (erro.length()) d["erro"] = erro;
  char buf[320];
  size_t n = serializeJson(d, buf, sizeof(buf));
  bool ok = _mqtt->publish(_topico, (const uint8_t*)buf, n);
  Serial.printf("[ota] %s -> %s\n", buf, ok ? "ok" : "FALHOU");
  return ok;
}

static void deixarMsg(const String& alvo, const char* estado, const String& id,
                      const String& versao, const String& erro) {
  _msgPend = true;
  _msgNoNvs = false;
  _mAlvo = alvo; _mEstado = estado; _mId = id; _mVersao = versao; _mErro = erro;
}

// Volta para a versão anterior porque a nova não se confirmou.
static void reverterAuto(const char* motivo) {
  Preferences p;
  p.begin("ota", false);
  String id = p.getString("pid", "");
  String ver = p.getString("pver", "");
  p.putBool("pend", false);
  p.putUInt("boots", 0);
  _pend = false;
  if (Update.canRollBack() && Update.rollBack()) {
    p.putString("aviso", "revertido");
    p.putString("aalvo", FW_ALVO);
    p.putString("aid", id);
    p.putString("aver", ver);              // a versão que foi desfeita
    p.putString("aerr", motivo);
    p.end();
    Serial.printf("[ota] rollback automatico (%s)\n", motivo);
    delay(300);
    ESP.restart();
  }
  p.end();
  Serial.println("[ota] sem versao anterior para voltar");
  deixarMsg(FW_ALVO, "falhou", id, ver, "sem_versao_anterior");
}

// Baixa o .bin, grava na outra partição e confere o SHA-256 enquanto grava.
static bool baixarEGravar(const String& url, const String& shaEsperado, String& erro) {
  WiFiClientSecure cli;
#if OTA_TLS_INSEGURO
  cli.setInsecure();
#endif
  HTTPClient http;
  http.setFollowRedirects(HTTPC_STRICT_FOLLOW_REDIRECTS);   // o GitHub redireciona
  http.setTimeout(15000);
  if (!http.begin(cli, url)) { erro = "http_inicio"; return false; }
  int code = http.GET();
  if (code != HTTP_CODE_OK) { erro = "http_" + String(code); http.end(); return false; }
  int total = http.getSize();
  if (total <= 0) { erro = "tamanho_desconhecido"; http.end(); return false; }
  if (!Update.begin(total)) { erro = "sem_espaco"; http.end(); return false; }

  mbedtls_md_context_t ctx;
  mbedtls_md_init(&ctx);
  mbedtls_md_setup(&ctx, mbedtls_md_info_from_type(MBEDTLS_MD_SHA256), 0);
  mbedtls_md_starts(&ctx);

  WiFiClient* s = http.getStreamPtr();
  uint8_t buf[1024];
  int escrito = 0, ultimoPct = -10;
  unsigned long ultimoDado = millis();

  while (escrito < total) {
    if (_mqtt) _mqtt->loop();                // mantém a conexão MQTT viva
    int disp = s->available();
    if (disp > 0) {
      int n = s->readBytes(buf, disp < (int)sizeof(buf) ? disp : (int)sizeof(buf));
      if (n <= 0) continue;
      if (Update.write(buf, n) != (size_t)n) { erro = "gravacao"; break; }
      mbedtls_md_update(&ctx, buf, n);
      escrito += n;
      ultimoDado = millis();
      int pct = escrito * 100 / total;
      if (pct >= ultimoPct + 10) { ultimoPct = pct; Serial.printf("[ota] %d%%\n", pct); }
    } else {
      if (!http.connected() && s->available() == 0) break;
      if (millis() - ultimoDado > 20000) { erro = "timeout"; break; }
      delay(2);
    }
  }
  http.end();

  uint8_t dig[32];
  mbedtls_md_finish(&ctx, dig);
  mbedtls_md_free(&ctx);

  if (erro.length()) { Update.abort(); return false; }
  if (escrito != total) { Update.abort(); erro = "incompleto"; return false; }
  char hex[65];
  for (int i = 0; i < 32; i++) sprintf(hex + 2 * i, "%02x", dig[i]);
  if (!shaEsperado.equalsIgnoreCase(String(hex))) { Update.abort(); erro = "hash"; return false; }
  if (!Update.end()) { erro = "finalizar"; return false; }
  return true;
}

static void executar(const String& id, const String& versao, const String& url, const String& sha) {
  _ocupada = true;
  Serial.printf("[ota] atualizar para %s\n", versao.c_str());
  publicar(FW_ALVO, "baixando", id, versao, "");
  String erro;
  if (!baixarEGravar(url, sha, erro)) {
    Serial.printf("[ota] falhou: %s\n", erro.c_str());
    deixarMsg(FW_ALVO, "falhou", id, versao, erro);
    _ocupada = false;
    return;
  }
  Preferences p;
  p.begin("ota", false);
  p.putBool("pend", true);
  p.putString("pid", id);
  p.putString("pver", versao);
  p.putUInt("boots", 0);
  p.end();
  publicar(FW_ALVO, "aplicando", id, versao, "");
  if (_mqtt) _mqtt->loop();
  delay(500);
  ESP.restart();
}

static void reverter(const String& alvo, const String& id, bool bombaLigada) {
  if (alvo != FW_ALVO) { deixarMsg(alvo, "falhou", id, "", alvo == "s3" ? "nao_suportado" : "alvo_invalido"); return; }
  if (bombaLigada)     { deixarMsg(FW_ALVO, "falhou", id, "", "bomba_ligada"); return; }
  if (!Update.canRollBack() || !Update.rollBack()) { deixarMsg(FW_ALVO, "falhou", id, "", "sem_versao_anterior"); return; }
  Preferences p;
  p.begin("ota", false);
  p.putString("aviso", "revertido");
  p.putString("aalvo", FW_ALVO);
  p.putString("aid", id);
  p.putString("aver", FW_VERSION);         // a versão que foi desfeita
  p.putString("aerr", "");
  p.end();
  Serial.println("[ota] revertendo para a versao anterior...");
  delay(300);
  ESP.restart();
}

// ------------------------------------------------------------------ interface ----
void otaIniciar(PubSubClient& mqtt, const char* topicoOta) {
  _mqtt = &mqtt;
  _topico = topicoOta;
  const esp_partition_t* r = esp_ota_get_running_partition();
  Serial.printf("[ota] rodando em %s, versao %s, voltar possivel: %s\n",
                r ? r->label : "?", FW_VERSION, Update.canRollBack() ? "sim" : "nao");

  Preferences p;
  p.begin("ota", false);
  _pend = p.getBool("pend", false);
  String aviso = p.getString("aviso", "");
  if (aviso.length()) {                       // um aviso de antes do reinício, para publicar
    _msgPend = true;
    _msgNoNvs = true;
    _mEstado = aviso;
    _mAlvo = p.getString("aalvo", FW_ALVO);
    _mId = p.getString("aid", "");
    _mVersao = p.getString("aver", "");
    _mErro = p.getString("aerr", "");
  }
  if (_pend) {
    uint32_t boots = p.getUInt("boots", 0) + 1;
    p.putUInt("boots", boots);
    Serial.printf("[ota] versao nova aguardando confirmacao (boot %u de %d)\n", (unsigned)boots, OTA_MAX_BOOTS);
    if (boots > OTA_MAX_BOOTS) { p.end(); reverterAuto("boots"); return; }
  }
  p.end();
}

void otaProcessarComando(JsonDocument& doc, bool bombaLigada) {
  String acao = doc["acao"] | "";
  String id = doc["id"] | "";
  String alvo = doc["alvo"] | FW_ALVO;
  String versao = doc["versao"] | "";
  if (_ocupada) return;
  if (id.length()) {
    if (jaVisto(id)) { Serial.println("[ota] id repetido, ignorado"); return; }
    marcarVisto(id);
  }
  if (acao == "reverter") { reverter(alvo, id, bombaLigada); return; }

  // acao == "atualizar"
  if (alvo != FW_ALVO) { deixarMsg(alvo, "falhou", id, versao, alvo == "s3" ? "nao_suportado" : "alvo_invalido"); return; }
  if (bombaLigada)     { deixarMsg(FW_ALVO, "falhou", id, versao, "bomba_ligada"); return; }
  String url = doc["url"] | "";
  String sha = doc["sha256"] | "";
  if (!url.startsWith(OTA_URL_PREFIXO)) { deixarMsg(FW_ALVO, "falhou", id, versao, "url_invalida"); return; }
  if (!hex64(sha))                      { deixarMsg(FW_ALVO, "falhou", id, versao, "hash_invalido"); return; }
  if (versao.length() == 0)             { deixarMsg(FW_ALVO, "falhou", id, versao, "versao_invalida"); return; }
  if (versao == FW_VERSION)             { deixarMsg(FW_ALVO, "falhou", id, versao, "ja_instalada"); return; }
  executar(id, versao, url, sha);
}

void otaLoop(bool conectado) {
  if (_pend && millis() > OTA_CONFIRMA_MAX_MS) { Serial.println("[ota] sem confirmacao a tempo"); reverterAuto("timeout"); }
  if (!conectado || _ocupada) return;

  if (_pend) {                                // Wi-Fi e MQTT ok: confirma a versão nova
    Preferences p;
    p.begin("ota", false);
    String id = p.getString("pid", "");
    p.putBool("pend", false);
    p.putUInt("boots", 0);
    p.end();
    _pend = false;
    deixarMsg(FW_ALVO, "ok", id, FW_VERSION, "");
    Serial.println("[ota] versao nova confirmada");
  }
  if (_msgPend && publicar(_mAlvo, _mEstado.c_str(), _mId, _mVersao, _mErro)) {
    _msgPend = false;
    if (_msgNoNvs) {
      Preferences p;
      p.begin("ota", false);
      p.remove("aviso");
      p.end();
      _msgNoNvs = false;
    }
  }
}

bool otaOcupada() { return _ocupada; }