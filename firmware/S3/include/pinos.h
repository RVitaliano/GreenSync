#pragma once
// Seeed XIAO ESP32-S3: D0=GPIO1, D1=GPIO2, D2=GPIO3, D3=GPIO4, D4=GPIO5, D5=GPIO6, D6=GPIO43, D7=GPIO44, D8=GPIO7, D9=GPIO8, D10=GPIO9
// Esta ligação é a que foi montada e testada na bancada com o firmware Xiaozhi (placa "seeedstudio-s3-wifi").

// Microfone INMP441 (I2S, entrada). L/R do módulo no GND; VDD em 3V3 (o INMP441 NÃO aceita 5 V)
#define PIN_MIC_SCK    44   // D7  -> SCK
#define PIN_MIC_WS     9    // D10 -> WS
#define PIN_MIC_SD     1    // D0  -> SD

// Amplificador MAX98357A (I2S, saída)
#define PIN_AMP_BCLK   7    // D8  -> BCLK
#define PIN_AMP_LRC    4    // D3  -> LRC
#define PIN_AMP_DIN    2    // D1  -> DIN

// Display OLED I2C SSD1306 128x64 (opcional, endereço 0x3C)
#define PIN_SDA        5    // D4
#define PIN_SCL        6    // D5
// O Xiaozhi gira o display em 180 graus (espelho X e Y). Se o rosto aparecer de cabeça para baixo, troque para U8G2_R0.
#define TELA_GIRO      U8G2_R2

// Botão "falar" (botão BOOT da própria placa): segure para falar, solte para enviar
#define PIN_BOTAO       0