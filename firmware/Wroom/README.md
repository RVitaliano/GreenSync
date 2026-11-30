# GreenSync — Firmware do ESP32-WROOM (sensores e bomba)

Firmware do ESP32-WROOM do vaso. Lê os sensores, aciona a bomba **somente por comando** e fala MQTT com o backend (via EMQX Cloud, com TLS). A voz e o display ficam no ESP32-S3 (ver `../S3/README.md`).

| Item | Valor |
|---|---|
| Alvo (`FW_ALVO`) | `wroom` |
| Versão (`FW_VERSION`) | `2.2.0` (definida no `platformio.ini`) |
| Placa | ESP32 Dev Module (`esp32dev`), framework Arduino |
| Partições | `min_spiffs.csv` (dois slots de OTA) |
| Comunicação | MQTT sobre TLS (porta 8883) e BLE (configuração de Wi-Fi) |

## Estrutura

```
Wroom/
├── platformio.ini
├── main.cpp            ← sensores, bomba, Wi-Fi, MQTT, display e LEDs
├── ota.cpp             ← atualização OTA com SHA-256 e rollback
├── ble.cpp             ← configuração de Wi-Fi por BLE
└── include/
    ├── config.h.example  ← modelo (vai para o Git)
    ├── config.h          ← valores reais (NÃO vai para o Git)
    ├── pinos.h
    ├── ota.h
    └── ble.h
```

> O PlatformIO espera o `platformio.ini` com esse nome exato e, por padrão, os fontes em `src/`. Confira se o layout do repositório segue isso.

## O que o firmware faz

- Conecta ao Wi-Fi e ao broker EMQX (`ID_VASO-wroom`), com TLS.
- Publica a leitura em `greensync/{ID_VASO}/sensores` a cada `INTERVALO_MS` (10 s na bancada; 30 s na versão final). Se o DHT22 falhar, **não publica**.
- Publica `{"status":"online","fw":"2.2.0"}` em `greensync/{ID_VASO}/status` (retain) e registra o **Last Will** `{"status":"offline"}`.
- Assina `greensync/{ID_VASO}/comandos` (QoS 1) e executa `regar`, `atualizar` e `reverter`.
- **Nunca rega sozinho** (ADR-031): a bomba só liga com um comando `regar` validado pelo backend.
- Configura o Wi-Fi por BLE (`GreenSync_BLE`) e se atualiza pela rede (OTA).
- Mostra o estado em um display OLED opcional e em dois LEDs externos.

### Leitura publicada

```json
{"ph": 6.5, "umidade_solo": 42, "temperatura_ar": 24.1, "umidade_ar": 58, "bomba_ligada": false}
```

| Campo | Origem |
|---|---|
| `temperatura_ar`, `umidade_ar` | DHT22 (real). Exige cerca de 2 s entre leituras |
| `umidade_solo` | YL-69 (real): média de 16 leituras do ADC1, convertida para % entre `SOLO_SECO` e `SOLO_MOLHADO` |
| `ph` | **Simulado** (ADR-024): varia entre 6,0 e 7,0 |
| `bomba_ligada` | Estado da bomba |

### Comando de rega

```json
{"acao": "regar", "duracao_s": 5, "id": "abc"}
```

- Um `id` já visto (últimos 8) é **ignorado**, porque o QoS 1 pode entregar duas vezes.
- Se a bomba já está ligada, o comando é ignorado.
- A duração fica entre 1 s e `BOMBA_MAX_S` (15 s), mesmo que o comando peça mais. Sem `duracao_s`, usa 5 s.
- Com a bomba ligada, o firmware não tenta conectar ao MQTT.
- Com `BOMBA_REAL 0`, a bomba é **simulada**: o LED da placa acende, mas o relé nunca liga.

## Pinagem (ESP32-WROOM)

| Função | GPIO | Observação |
|---|---|---|
| Relé da bomba | 23 | Ativo em nível baixo |
| DHT22 | 27 | |
| YL-69 (AO) | 33 | ADC1 (o ADC2 não funciona com o Wi-Fi ligado) |
| pH | 34 | Reservado (hoje simulado) |
| LED da placa | 2 | Acende com a bomba ligada |
| LED externo de Wi-Fi | 26 | Apagado sem rede, piscando ao conectar, aceso conectado |
| LED externo de BLE | 25 | Piscando enquanto anuncia, aceso com o app conectado |
| Display OLED (I2C) | SDA 21, SCL 22 | Opcional. `TELA_SH1106 1` se o módulo for SH1106 |
| Botão externo de rede | 4 | Previsto no código (`INPUT_PULLUP`, ligar ao GND; segurar por 5 s abre o BLE), mas **não existe no hardware do vaso**: o BLE abre só por falta de rede ou por falhas seguidas |
| UART para o S3 | TX 17, RX 16 | Declarado em `pinos.h`, **não usado**: a ponte UART fica para uma atualização futura (ADR-037) |

Resistores de 220 a 330 ohm nos LEDs externos. Diodo de roda-livre na bomba e fonte de 5 V com folga.

## Configuração (`include/config.h`)

Copie `config.h.example` para `config.h` e preencha:

| Campo | O que colocar |
|---|---|
| `ID_VASO` | Ex.: `"vaso-01"` |
| `MQTT_HOST` / `MQTT_PORTA` | Endereço do cluster EMQX (sem `mqtts://`) e `8883` |
| `MQTT_USUARIO` / `MQTT_SENHA` | Credenciais do EMQX |
| `WIFI_SSID_TESTE` / `WIFI_SENHA_TESTE` | Rede usada só se não houver rede salva (pode ficar vazia) |
| `TLS_INSEGURO` | `1` = não valida o certificado (só bancada) |
| `BOMBA_REAL` | `0` simula; **`1` aciona o relé de verdade** |
| `INTERVALO_MS` | 10000 na bancada; 30000 na versão final |
| `BOMBA_MAX_S` | Teto de tempo da bomba (15) |
| `DHT_TIPO`, `SOLO_SECO`, `SOLO_MOLHADO` | Tipo do DHT (`DHT22`) e calibração do YL-69 (leitura seca e molhada). O `main.cpp` usa os três; o `config.h.example` ainda não os traz, então acrescente-os ao `config.h` |

> **Nunca** commite o `config.h`. Se uma senha for parar no repositório, troque-a imediatamente.

## Gravar

1. `pio run` para compilar.
2. `pio run -t upload` com o ESP32 por USB (se travar em `Connecting...`, segure o botão BOOT).
3. `pio device monitor` a 115200 baud.

Saída esperada: `[wifi] conectado`, `[mqtt] conectando... ok` e uma linha `[mqtt] {...} -> ok` a cada ciclo.

## Wi-Fi e BLE

- A rede fica na NVS (namespace `rede`). Sem rede salva, usa `WIFI_SSID_TESTE`, se houver. Com essa rede de teste preenchida, o BLE só abre depois das 4 falhas; deixe-a vazia na versão final.
- Reconecta a cada 15 s. O BLE abre quando **não há rede salva**, depois de **4 falhas seguidas** de conexão, ou, se houver um botão ligado ao GPIO 4, ao segurá-lo por 5 s (o vaso atual não tem esse botão).
- Aberto pelo botão (se existir), o BLE fecha sozinho após 3 min sem app conectado. Aberto por falta de rede, fecha quando o Wi-Fi volta.
- O nome do BLE e os UUIDs do serviço e da característica ficam no topo do `ble.cpp` (`BLE_NOME`, `BLE_SERVICO`, `BLE_CARAC`) e **vêm em branco no repositório**: preencha com os valores combinados com o app (`documents/SDD_GreenSync.md`, Seção 8.12) antes de compilar. A característica é de escrita e notificação.
- O app escreve `ssid,senha`. O vaso notifica `conectando`, `ok`, `erro:senha`, `erro:rede` ou `erro:timeout`.
- As credenciais só vão para a NVS depois de uma conexão bem-sucedida, então uma senha errada não apaga a rede anterior.

## OTA (atualização pela rede)

- O backend manda `{"acao":"atualizar","alvo":"wroom","id":...,"versao":...,"url":...,"sha256":...}` em `comandos`.
- O firmware só baixa de URLs que começam com `https://github.com/`, exige um SHA-256 de 64 caracteres hexadecimais e **recusa** com a bomba ligada, versão igual à instalada ou `alvo` diferente de `wroom` (`s3` responde `nao_suportado`).
- Baixa para a partição inativa, calcula o SHA-256 enquanto grava e só então reinicia.
- O firmware novo precisa se **confirmar** (Wi-Fi e MQTT conectados). Sem confirmação em 5 minutos, ou depois de mais de 3 reinícios, volta sozinho à versão anterior (*rollback*).
- O progresso sai em `greensync/{ID_VASO}/ota` (`baixando`, `aplicando`, `ok`, `falhou`, `revertido`).
- `reverter` desfaz a versão atual.
- `OTA_TLS_INSEGURO` vale `1` por padrão (não valida o certificado do download).
- A versão do registro no backend precisa ser igual à `FW_VERSION` compilada no mesmo binário.

## Contrato MQTT (resumo)

| Tópico | Direção | Conteúdo |
|---|---|---|
| `greensync/{ID_VASO}/sensores` | ESP → backend (QoS 0) | Leitura |
| `greensync/{ID_VASO}/status` | ESP → backend (retain) | `online` com `fw`, ou `offline` (Last Will) |
| `greensync/{ID_VASO}/comandos` | backend → ESP (QoS 1, sem retain) | `regar`, `atualizar`, `reverter` |
| `greensync/{ID_VASO}/ota` | ESP → backend | Progresso do OTA |

Detalhes em `documents/SDD_GreenSync.md`, Seção 8.1. Qualquer mudança de contrato precisa ser combinada com o backend antes.

## Limitações conhecidas

- **pH simulado** (ADR-024). Trocar pela sonda real mexe só neste firmware.
- **TLS sem validação** na bancada (`TLS_INSEGURO` e `OTA_TLS_INSEGURO`) até a CA do broker ser configurada.
- **Senha do Wi-Fi sem criptografia** no BLE (alcance curto, janela curta de configuração).
- Sem irrigação automática (ADR-031): se o backend, o broker ou a rede caem, a bomba não liga.
- As leituras saem em QoS 0, limitação do `PubSubClient`.

## Problemas comuns

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| `config.h: No such file or directory` | Arquivo ausente ou com nome errado | Criar `include/config.h` (cuidado com `config.h.txt`) |
| `[dht] falhou` | Fio solto, sensor mal ligado ou tipo errado | Conferir o DATA no GPIO 27, a alimentação e `DHT_TIPO` |
| `[mqtt] falhou (rc=-2)` | Não alcançou o broker | Conferir `MQTT_HOST`, a porta 8883 e a rede |
| `rc=4` ou `rc=5` | Usuário ou senha do MQTT incorretos | Conferir `MQTT_USUARIO` e `MQTT_SENHA` |
| A bomba não liga com o comando | `BOMBA_REAL 0`, ou `id` repetido | Definir `BOMBA_REAL 1` e usar um `id` novo |
| `[wifi] sem rede configurada` | Nenhuma rede salva | Configurar pelo app via BLE |

## Cuidados

- Não ligue o USB e a fonte de 5 V ao mesmo tempo sem conferir a proteção da placa.
- No primeiro teste da bomba, use um copo d'água e nunca a planta.
- Não commite a linha `upload_port` do `platformio.ini`.

## Atualização futura

- OTA do ESP32-S3 e ponte UART entre os dois ESPs (cada ESP tem hoje o próprio BLE).
- Sonda de pH real.