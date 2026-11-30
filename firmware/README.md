# GreenSync — Firmware

Código dos dois microcontroladores do vaso. Os dois ESP32 pertencem ao mesmo vaso lógico (`deviceId`, ex.: `vaso-01`) e só se encontram no backend.

| Placa | Função | Comunicação | Estado |
|---|---|---|---|
| **ESP32-WROOM** (`Wroom/`) | Sensores, bomba, configuração de Wi-Fi e atualização de firmware | MQTT (EMQX Cloud, TLS) e BLE | Versão 2.2.0, testada de ponta a ponta |
| **Seeed XIAO ESP32-S3** (`S3/`) | Voz (microfone, alto-falante), palavra de ativação "Hi, ESP", display e BLE | HTTPS com o backend e BLE | Versão 0.3.0, testada de ponta a ponta |

Cada pasta tem o próprio README com pinagem, configuração, gravação e problemas comuns:

- [`Wroom/README.md`](Wroom/README.md)
- [`S3/README.md`](S3/README.md)

## Como as peças conversam

```
ESP32-WROOM ──MQTT/TLS──> EMQX Cloud ──> Backend ──> Firestore ──> App
ESP32-S3 ──HTTPS + X-API-Key (POST /audio)──> Backend ──> Gemini
App ──BLE──> cada ESP (configuração do Wi-Fi)
```

- O **WROOM** só lê sensores, aciona a bomba **por comando** e fala MQTT. Não rega sozinho (ADR-031).
- O **S3** só captura e toca áudio, mostra o display e fala HTTP. Quem decide o que responder e o que mostrar é o backend.
- Cada ESP tem o **próprio BLE**. Não há ligação UART entre eles (ADR-037).
- Os contratos (tópicos MQTT, JSON, HTTP de áudio) estão em `documents/SDD_GreenSync.md`, Seções 8.1 e 8.4. Qualquer mudança precisa ser combinada com o backend antes.

## Configuração (vale para os dois)

1. Em cada pasta, copie `include/config.h.example` para `include/config.h` e preencha.
2. **Nunca** commite o `config.h`: ele guarda senhas e a chave da API. Se um segredo for parar no repositório, troque-o imediatamente.
3. O nome do BLE e os UUIDs ficam no topo de cada `ble.cpp` e **vêm em branco no repositório**: preencha com os valores combinados com o app (`documents/SDD_GreenSync.md`, Seção 8.12).
4. A rede Wi-Fi **não** vai no `config.h`: é configurada pelo app por BLE e fica na memória do ESP.

Gravação (em cada pasta):

```bash
pio run -t upload          # compila e grava
pio device monitor         # monitor serial (115200)
```

- Feche o monitor antes de gravar, senão o upload acusa "port busy".
- Se parar em `Connecting...`, segure o botão **BOOT** até aparecer a porcentagem.
- A versão vem de `-DFW_VERSION=\"X.Y.Z\"` no `platformio.ini`.
- Não commite a linha `upload_port` do `platformio.ini`, pois a porta varia de computador para computador.
- O S3 precisa do `partitions.csv` na mesma pasta do `platformio.ini` (partição `model` da palavra de ativação).

## Ligação da bomba (WROOM)

- Módulo relé: VCC em 5 V, GND comum, IN2 no GPIO 23 (ativo em nível baixo).
- Bomba: 5 V da fonte externa → COM do relé 2; NO → fio + da bomba; fio − da bomba → GND da fonte.
- Diodo 1N4007 em paralelo com a bomba, com a faixa no lado +.
- Todos os GND ficam juntos (ESP, módulos e fonte da bomba). Nunca ligue o 5 V da fonte da bomba em pinos do ESP.
- No primeiro teste, use um copo d'água e nunca a planta.
- No `config.h`, `BOMBA_REAL 1` aciona o relé de verdade; com `0` só acende o LED da placa.

## Calibração do solo (WROOM)

A calibração atual do YL-69 usa ar seco e água (`SOLO_SECO 3300`, `SOLO_MOLHADO 1400`). Para uso na planta, recalibre com o próprio solo (seco e encharcado).

## Publicar uma versão do WROOM (OTA)

1. Ajuste `FW_VERSION` no `platformio.ini` e compile (`pio run`).
2. Copie `.pio/build/wroom/firmware.bin` para `greensync-wroom-X.Y.Z.bin`. Use **o mesmo binário** compilado com aquela versão: a versão do registro precisa ser igual à `FW_VERSION` embutida no `.bin`, senão o vaso não se confirma depois de atualizar e volta à versão anterior.
3. Crie um *release* no GitHub com a tag `firmware-wroom-vX.Y.Z` e anexe o `.bin`.
4. A GitHub Action registra a versão no backend (`PUT /firmware/wroom`). Depois, `POST /dispositivos/{id}/atualizar` (ou o OTA automático, se ligado) manda o vaso atualizar.
5. Para voltar, `POST /dispositivos/{id}/reverter` ou `POST /firmware/wroom/retirar` (as duas só com `X-Admin-Key`).

O vaso só baixa por HTTPS de `github.com`, confere o SHA-256 enquanto grava, recusa com a bomba ligada e volta sozinho à versão anterior se a nova não se confirmar. O **S3 ainda não se atualiza pela rede**: a gravação dele é por cabo USB.

## TLS

- `TLS_INSEGURO 1` **não valida o certificado**. Use só em bancada.
- Para validar de verdade: baixe o certificado da CA no painel do EMQX e configure-o no firmware (e `OTA_TLS_INSEGURO 0` para o download do OTA). No S3, o mesmo vale para o certificado do backend.

## Como testar

1. **Conexão:** no painel do EMQX, em *Monitor → Clients*, deve aparecer o `ID_VASO-wroom`.
2. **Mensagens:** em *Diagnostics → Online Test*, assine `greensync/#`; as leituras chegam no intervalo configurado.
3. **Last Will:** desligue o WROOM. O status passa para `offline` em alguns segundos.
4. **Rega:** publique em `greensync/vaso-01/comandos`:
   ```json
   {"acao": "regar", "duracao_s": 3, "id": "t1"}
   ```
   A bomba liga por 3 s. Repetir o mesmo `id` não liga de novo.
5. **Voz:** diga "Hi, ESP" (ou segure o botão BOOT do S3) e faça uma pergunta; a resposta toca e o display muda.
6. **Ponta a ponta:** com o backend rodando, a leitura aparece em `devices/vaso-01` no Firestore e o app mostra os dados.

## Cuidados

- **Não ligue o USB e a fonte de 5 V ao mesmo tempo** no pino VIN do ESP.
- O alto-falante de 1 W não suporta tom contínuo em volume alto: mantenha `AMP_GANHO` em 1.0.
- O INMP441 não aceita 5 V: alimentar em 3V3.
- A biblioteca `PubSubClient` publica apenas em QoS 0; se for preciso QoS 1 na publicação, migrar para `espMqttClient`.
- O `NimBLE-Arduino` 2 exige `-std=gnu++17`.

## Atualização futura

- OTA do ESP32-S3.
- Ponte UART entre o WROOM e o S3 (hoje cada ESP tem o próprio BLE).
- Calibrar o YL-69 no solo real e trocar o pH simulado pela sonda.