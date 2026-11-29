#pragma once
#include <Arduino.h>
#include <ArduinoJson.h>
#include <PubSubClient.h>

void otaIniciar(PubSubClient& mqtt, const char* topicoOta);   // no setup
void otaProcessarComando(JsonDocument& doc, bool bombaLigada); // "atualizar" e "reverter"
void otaLoop(bool mqttConectado);                              // no loop
bool otaOcupada();