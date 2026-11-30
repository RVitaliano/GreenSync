# GreenSync — Firmware do ESP32-S3 (voz, display e BLE)

Firmware do ESP32-S3 do vaso. Escuta a palavra de ativação **"Hi, ESP"**, grava a pergunta, envia ao backend por HTTPS, toca a resposta falada e mostra no display a carinha da planta ou os dados dos sensores. Os sensores e a bomba ficam no ESP32-WROOM (ver `../Wroom/README.md`).

| Item | Valor |
|---|---|
| Alvo (`FW_ALVO`) | `s3` |
| Versão (`FW_VERSION`) | `0.3.0-ble` (definida no `platformio.ini`) |
| Placa | Seeed XIAO ESP32-S3 (`seeed_xiao_esp32s3`), framework Arduino |
| Memória | PSRAM de 8 MB (`qio_opi`) para o áudio e o modelo da palavra de ativação |
| Comunicação | HTTPS com o backend (`POST /audio`) e BLE (configuração de Wi-Fi) |

## Estrutura

```
S3/
├── platformio.ini
├── main.cpp            ← áudio, palavra de ativação, display, Wi-Fi e chamada ao backend
├── ble.cpp             ← configuração de Wi-Fi por BLE
├── partitions.csv      ← partições (inclui a "model" do ESP-SR)
└── include/
    ├── config.h.example  ← modelo (vai para o Git)
    ├── config.h          ← valores reais (NÃO vai para o Git)
    ├── pinos.h
    └── ble.h
```

> O PlatformIO espera, por padrão, os fontes em `src/`. Confira se o layout do repositório segue isso.

## O que o firmware faz

1. Fica escutando a palavra **"Hi, ESP"** (ESP-SR, detecção local: o áudio só sai do vaso depois dela).
2. Ao detectar, toca um bipe curto e grava a pergunta (até `GRAVACAO_WAKE_MS`, 3,5 s; encerra antes se houver 1 s de silêncio depois da fala).
3. Monta um WAV (16 kHz, 16 bits, mono) e envia por `POST {BACKEND_URL}/audio` com `X-API-Key` e `X-Device-Id`.
4. Recebe o WAV da resposta (24 kHz) na PSRAM e toca no alto-falante, animando a boca da carinha.
5. Lê os cabeçalhos `X-Tela` e `X-Dados`: com `dados`, mostra pH, solo, temperatura e umidade do ar por `TELA_DADOS_MS` (avisa "dados antigos" se `atuais` for `false`). Depois volta à carinha.

O botão **BOOT** também fala: segure para gravar e solte para enviar. A voz **não** é enviada sem Wi-Fi: o display mostra a carinha de erro.

### Comandos pela serial (115200 baud)

| Tecla | Ação |
|---|---|
| `f` | Grava 5 s e envia |
| `t` | Toca um bipe de 440 Hz (teste do alto-falante) |
| `b` | Abre o BLE manualmente (fecha sozinho após 3 min sem uso) |

## Ligações (Seeed XIAO ESP32-S3)

| Função | Pino da placa | GPIO |
|---|---|---|
| Microfone INMP441: SCK | D7 | 44 |
| Microfone INMP441: WS | D10 | 9 |
| Microfone INMP441: SD | D0 | 1 |
| Amplificador MAX98357A: BCLK | D8 | 7 |
| Amplificador MAX98357A: LRC | D3 | 4 |
| Amplificador MAX98357A: DIN | D1 | 2 |
| Display OLED SSD1306 128x64: SDA | D4 | 5 |
| Display OLED SSD1306 128x64: SCL | D5 | 6 |
| Botão de falar (BOOT da placa) | — | 0 |

- O INMP441 **não aceita 5 V**: alimentar em 3V3, com o pino L/R no GND.
- O display é opcional (endereço `0x3C`/`0x3D`); sem ele o firmware segue. Se o rosto aparecer de cabeça para baixo, troque `TELA_GIRO` para `U8G2_R0` em `pinos.h`.
- Alto-falante de 1 W: manter `AMP_GANHO` em 1.0.

## Configuração (`include/config.h`)

Copie `config.h.example` para `config.h` e preencha:

| Campo | O que colocar |
|---|---|
| `BACKEND_URL` | Endereço do backend, ex.: `https://greensync-bbyy.onrender.com` (sem barra no fim) |
| `API_KEY` | A chave do `/audio` (a mesma `API_KEY` do backend) |
| `ID_VASO` | O `deviceId` do vaso, igual ao do WROOM (ex.: `vaso-01`) |
| `TLS_INSEGURO` | `1` = não valida o certificado (só bancada) |
| `MIC_SHIFT` | Sensibilidade do microfone |
| `AMP_GANHO` | Volume (1.0 é seguro para o falante de 1 W) |
| `GRAVACAO_MAX_S` | Máximo de gravação (o backend aceita até 15 s) |
| `GRAVACAO_WAKE_MS` | Tempo de gravação depois da palavra de ativação |
| `TELA_DADOS_MS` | Quanto tempo os dados ficam na tela |

A rede Wi-Fi **não** vem do `config.h`: é configurada pelo app por BLE e fica na NVS.

> **Nunca** commite o `config.h`: ele guarda a `API_KEY`. Se a chave vazar, troque-a no backend e regrave o S3.

## Gravar

1. `pio run` para compilar. A primeira compilação baixa o toolchain e pode demorar.
2. `pio run -t upload` com a placa por USB (se não gravar, segure BOOT ao conectar).
3. `pio device monitor` a 115200 baud.

Saída esperada: `GreenSync s3 v0.3.0-ble | PSRAM: ...`, `[sr] ESP-SR ativo (aguardando 'Hi, ESP')` e `[vivo] wifi=ok sr=ok ble=off` a cada 5 s.

## Wi-Fi e BLE

- A rede fica na NVS (namespace `rede`). Sem rede salva, o S3 espera a configuração pelo app.
- O BLE abre quando **não há rede salva** ou depois de **4 falhas seguidas** de conexão (uma tentativa a cada 15 s), ou pela tecla `b`.
- O nome do BLE e os UUIDs do serviço e da característica ficam no topo do `ble.cpp` (`BLE_NOME`, `BLE_SERVICO`, `BLE_CARAC`) e **vêm em branco no repositório**: preencha com os valores combinados com o app (`documents/SDD_GreenSync.md`, Seção 8.12) antes de compilar. A característica é de escrita e notificação.
- O app escreve `ssid,senha`. O S3 testa a rede por até 20 s e notifica `conectando`, `ok`, `erro:senha`, `erro:rede` ou `erro:timeout`. Só grava na NVS depois de conectar.
- Durante a configuração, o display mostra "Configurar Wi-Fi" e "BLE: GreenSync_BLE".
- O S3 tem o próprio BLE: **não há ponte UART** com o WROOM (ADR-037).

## Contrato com o backend

Detalhes em `documents/SDD_GreenSync.md`, Seção 8.4.

| | |
|---|---|
| Requisição | `POST /audio`, `Content-Type: audio/wav`, WAV 16 kHz, 16 bits, mono, até 15 s e 1 MB |
| Cabeçalhos | `X-API-Key`, `X-Device-Id` |
| Resposta | WAV 24 kHz mono, mais `X-Tela` (`rosto` ou `dados`) e `X-Dados` |
| Erros | 401 chave inválida; 422 áudio recusado; 429 limite de perguntas (esperar); 502 Gemini fora |
| Prazo | O cliente espera até 45 s (o caso típico leva cerca de 9 s) |

## Limitações conhecidas

- **TLS sem validação** na bancada (`TLS_INSEGURO`).
- A `API_KEY` fica dentro do firmware e permite consultar e regar qualquer vaso pelo `/audio`. Ela deve ser trocada ao fim da transição de autenticação (exige regravar o S3).
- A frase de ativação é fixa ("Hi, ESP") e em inglês: pode falhar com sotaque ou ruído.
- Uma resposta tem cerca de 350 a 380 KB e cabe na PSRAM de 8 MB.
- Uma pergunta bloqueia o aparelho até a resposta terminar, e a detecção da palavra fica pausada nesse tempo.
- O S3 não atualiza o firmware pela rede (OTA): a gravação é por cabo USB.
- Não há botão físico de mute no código atual.

## Problemas comuns

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| `ERRO: sem PSRAM` | `memory_type` errado | Conferir `qio_opi` e `-DBOARD_HAS_PSRAM` no `platformio.ini` |
| `[sr] ERRO ao iniciar ESP-SR` | Falta a partição `model` | Usar o `partitions.csv` do projeto |
| `[mic] pico muito baixo` | Ligação do microfone | Conferir SCK/WS/SD, 3V3, GND e L/R no GND |
| Nada toca | Ligação do amplificador, volume | Testar com a tecla `t` e conferir BCLK/LRC/DIN |
| `[http] resposta 401` | `API_KEY` diferente da do backend | Conferir `API_KEY` no `config.h` e no Render |
| `[http] resposta 429` | Limite de perguntas | Esperar um pouco |
| `[voz] sem Wi-Fi` | Sem rede salva | Configurar pelo app via BLE |
| Rosto de cabeça para baixo | Orientação do display | Trocar `TELA_GIRO` para `U8G2_R0` |

## Atualização futura

- OTA do ESP32-S3 e ponte UART com o WROOM (ADR-030, ADR-037).
- Botão físico de mute do microfone.