#pragma once
#define PIN_RELE        23  // relé da bomba (ativo em LOW)
#define PIN_DHT         27  // DHT22
#define PIN_SOLO        33  // YL-69 AO, ADC1
#define PIN_PH          34  // reservado: pH real (hoje simulado)
#define PIN_BOTAO_REDE   4  // botão externo: 5 s apaga a rede e abre o BLE (se o ble.cpp usar)
#define PIN_UART_TX     17  // para o S3
#define PIN_UART_RX     16  // do S3
#define PIN_LED          2  // LED da placa: acende com a bomba ligada
#define PIN_LED_WIFI    26  // LED externo: Wi-Fi (resistor 220-330 ohm ao GND)
#define PIN_LED_BLE     25  // LED externo: BLE (resistor 220-330 ohm ao GND)
#define PIN_SDA         21  // display OLED I2C
#define PIN_SCL         22  // display OLED I2C