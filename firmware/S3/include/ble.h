#pragma once
#include <Arduino.h>

void bleIniciar();
void bleLoop(bool wifiOk, bool temRede, uint8_t falhasWifi);
void bleAbrirManual();

bool bleTestando();
bool bleCliente();
bool bleAnunciando();
bool bleRedeNova();