#pragma once
#include <Arduino.h>

void bleIniciar();                                                       // no setup
void bleLoop(bool wifiOk, bool temRede, uint8_t falhasWifi);             // no loop
bool bleTestando();                                                      // true = testando uma rede nova
bool bleRedeNova();                                                      // true uma vez após gravar rede nova
bool bleCliente();                                                       // true = o app está conectado ao BLE
bool bleAnunciando();                                                    // true = BLE aberto, esperando o app