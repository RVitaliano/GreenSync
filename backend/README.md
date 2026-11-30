# Backend — GreenSync

Ponte entre o vaso e o app: assina o MQTT, valida os dados, grava no Firestore e expõe o assistente de voz da planta (texto e áudio), incluindo a rega por voz com agendamento. Escrito em Python com FastAPI.

## Responsabilidade

O ESP32-WROOM só lê sensores e publica no broker MQTT; o ESP32-S3 só captura e toca áudio. Este backend é quem decide o que fazer com os dados:

- valida cada leitura e grava no Firestore (leitura atual + histórico) e detecta quando o vaso caiu (online/offline);
- responde perguntas sobre a planta, **em texto** (`POST /perguntar`) ou **em voz** (`POST /audio`), falando como a própria planta com os dados reais dos sensores;
- entende pedidos de rega ("rega daqui a 10 minutos"), valida os limites, agenda no Firestore e publica o comando no MQTT na hora marcada. **O Gemini nunca aciona a bomba**: ele só entende o pedido, e o backend decide;
- confere o login do usuário (Firebase Authentication) e só deixa cada um agir sobre os **próprios vasos**, que ele vincula com um código (ver "Login e vínculo do vaso").

## Stack

- **FastAPI** + **uvicorn** (processo único, `async`/`await`).
- **aiomqtt** — cliente MQTT assíncrono, com reconexão automática e TLS; assina sensores/status e publica os comandos.
- **Pydantic** — validação dos payloads do firmware e das configurações.
- **Firebase Admin SDK** — Firestore (síncrono, chamado com `asyncio.to_thread`).
- **google-genai** — Gemini para entender texto e áudio e para gerar a voz (TTS).
- **Redis** — limite de perguntas por chave de API.
- **Docker / Docker Compose** — ambiente local (backend + Mosquitto + Redis).

## Estrutura

```
backend/
  app/
    main.py              # FastAPI, lifespan (Firebase, MQTT, agendador, Redis)
    config.py            # todas as variáveis de ambiente (.env)
    models.py            # SensorReading, DeviceStatus (validação dos payloads MQTT)
    mqtt_client.py       # assinante MQTT (reconexão, TLS) e publicar_comando
    firebase_client.py   # Firestore: gravar leitura/status, ler leitura atual
    redis_client.py      # conexão com o Redis
    limite.py            # limite de perguntas por chave (janela fixa)
    contexto.py          # contexto curto da conversa no Redis (últimas trocas, com validade)
    seguranca.py         # X-API-Key (tempo constante) e regra do device_id
    auth.py              # ID token do Firebase, dono do vaso e modo legado
    vinculo/             # código de vínculo (HMAC) e transação no Firestore
    routes/
      vinculo.py         # POST /dispositivos/vincular
      ia.py              # POST /perguntar
      audio.py           # POST /audio
      dispositivos.py    # POST /dispositivos/{device_id}/regar (rega manual) e /atualizar (pede o OTA)
      firmware.py        # PUT /firmware/{alvo} (registro de firmware para o OTA, só administração)
    ota/                 # validação (alvo, versão, sha256, url) e registro de firmware no Firestore
    ai/
      estado.py          # estado da planta (limiares) e frescor dos dados
      prompt.py          # personalidade da planta + dados reais + regras da rega
      responder.py       # única porta para o Gemini (texto e áudio)
      resiliencia.py     # retry, timeout e modelo reserva
      audio.py           # validar/medir o áudio recebido
      voz.py             # TTS (texto -> WAV)
      tela.py            # decide a tela do display (rosto ou dados)
    agenda/
      regras.py          # limites e horário da rega (funções puras)
      fala.py            # frases faladas de confirmação/recusa
      repositorio.py     # agendamentos no Firestore
      agendador.py       # executa no horário, sem duplicar
      servico.py         # junta tudo: pedido do Gemini -> validar -> agendar
  scripts/               # criar_provisionamento.py (cadastra o código de vínculo de um vaso)
  tests/                 # testes automatizados (pytest) e scripts manuais
  firestore.rules        # regras do Firestore por dono (publicar no console do Firebase)
  mosquitto/mosquitto.conf
  Dockerfile
  docker-compose.yml
  .env.example
  requirements.txt
  serviceAccountKey.json # chave do Firebase (ignorada pelo git, NUNCA commitar)
```

## Rodando localmente

Pré-requisitos: Docker, Docker Compose e a chave de serviço do Firebase.

```bash
cd backend
cp .env.example .env
# edite o .env: GEMINI_API_KEY, API_KEY (gere com: openssl rand -hex 24) e, se quiser, os modelos
# salve a chave do Firebase como backend/serviceAccountKey.json (nunca commitar)
docker compose up
```

Sobe o backend com hot-reload na porta 8000, um broker MQTT local (Mosquitto) e o Redis. Depois de mudar o `requirements.txt`, rode `docker compose build backend`.

Teste rápido, publicando uma leitura simulada:

```bash
docker compose exec mosquitto mosquitto_pub -h localhost -t "greensync/vaso-01/sensores" \
  -m '{"ph": 6.4, "umidade_solo": 42, "temperatura_ar": 24.1, "umidade_ar": 58, "bomba_ligada": false}'
```

A leitura aparece no log (`leitura válida` e `leitura gravada no Firestore`) e em `devices/vaso-01` no Firestore.

Teste do assistente em texto (o `curl` com `X-API-Key` abaixo só funciona com `AUTH_LEGADO_API_KEY=true` no seu `.env` local; sem isso, troque o cabeçalho por `Authorization: Bearer <idToken>` de um usuário dono do vaso):

```bash
curl -s -X POST http://localhost:8000/perguntar \
  -H "Content-Type: application/json" -H "X-API-Key: SUA_CHAVE" \
  -d '{"device_id":"vaso-01","pergunta":"Como você está?"}'
```

Teste da rega por voz (em texto): troque a pergunta por `"Rega a planta daqui a 1 minuto"` e, em outro terminal, escute os comandos:

```bash
docker compose exec mosquitto mosquitto_sub -t 'greensync/+/comandos' -v
```

### Conectando no EMQX Cloud (em vez do Mosquitto local)

No `.env`, preencha host, porta (8883), usuário e senha do cluster e defina `MQTT_USE_TLS=true`. A conexão TLS usa o contexto padrão do sistema, sem certificado customizado.

## Testes

```bash
docker compose run --rm --no-deps backend python -m pytest tests/ -q
```

A suíte (1154 testes) roda sem Gemini, Firestore, Firebase Authentication, Redis ou MQTT reais: tudo é simulado, e cada teste usa os valores padrão de `app/config.py` (o `.env` não influencia o resultado). Cobre o estado e o frescor dos dados, o prompt, a resiliência do Gemini, a validação do áudio, a voz, as duas rotas, o limite de perguntas, as regras da rega, o agendador (inclusive reinício sem duplicar), a publicação do comando e a entrada MQTT (id do vaso, timestamp, reconexão).

Scripts **manuais** (gastam cota do Gemini, por isso não rodam no pytest; precisam do `.env` com `GEMINI_API_KEY`):

| Script | O que faz |
|---|---|
| `python -m tests.manual_gemini` | Faz perguntas em texto e mostra as respostas da planta |
| `python -m tests.manual_audio` | Testa o áudio de ponta a ponta: pergunta falada, entendimento e voz de resposta (WAV) |
| `python -m tests.manual_rega` | Mostra como o Gemini entende 11 pedidos de rega e se o backend aceitaria; não grava nem aciona nada |

Rodar com `docker compose run --rm backend python -m tests.<nome>`. Gravações de voz e áudios gerados ficam em `tests/amostras/` e `tests/saida/`, que o `.gitignore` ignora: **a voz de ninguém deve ir para o GitHub**.

## API

### `POST /perguntar` (texto)

Cabeçalho `Authorization: Bearer <idToken>` do **dono do vaso** (esta rota também rega por texto). Corpo: `{"device_id": "vaso-01", "pergunta": "..."}`. Responde `{texto, estado, tela, modelo, rega}`. Erros: 401, 403, 404, 422, 429 (limite por usuário), 502. Com `AUTH_LEGADO_API_KEY=true`, aceita também a `X-API-Key` antiga.

### `POST /audio` (voz)

Cabeçalhos `X-API-Key`, `X-Device-Id` e `Content-Type: audio/wav`. Corpo: WAV 16 kHz, 16 bits, mono, até 15 s e 1 MB. Responde um WAV (a voz da planta) com os cabeçalhos `X-Tela` (`rosto` ou `dados`) e `X-Dados` (JSON com `ph`, `solo`, `temp`, `ar` e `atuais`). Com `?debug=true` traz também `X-Ouviu`, `X-Texto` e `X-Modelo`.

| Código | Quando |
|---|---|
| 401 | `X-API-Key` ausente ou inválida |
| 413 | corpo maior que o máximo |
| 422 | `device_id` inválido ou áudio vazio, ilegível, de formato não aceito ou longo demais |
| 429 | limite de perguntas atingido (traz `Retry-After`) |
| 502 | Gemini ou voz indisponíveis |

Contrato completo (e o que o firmware do S3 precisa saber, como o timeout de pelo menos 30 s): `documents/SDD_GreenSync.md`, Seção 8.4.

**Palavra de ativação (opcional, `WAKE_WORD_ATIVA=true`).** O S3 manda cada fala detectada; o backend só responde se ela **começar** com "GreenSync" (aceita "ei", "oi", "ok", "e aí" antes e erros de transcrição como "green sync" ou "greensinc"; "como está o greensync" não vale). Com a palavra ligada:

- cada fala (ativada ou não) conta no limite de `WAKE_LIMITE_CLIPES_POR_MIN` por minuto, por chave de API (estourou: o mesmo 429 de sempre; sem Redis, ou com ele fora do ar, o limite é ignorado);
- fala **sem** a palavra: `204` sem corpo e `X-Ativada: nao`. Sem voz, sem rega, sem contar no limite de perguntas, sem gravar no contexto, e o texto da fala não vai para o log;
- fala **com** a palavra: fluxo normal (a pergunta segue sem a palavra, ex.: "como ela está?"), com `X-Ativada: sim` na resposta.

O Gemini é chamado também para as falas ignoradas (é ele que transcreve). Desligada (padrão), nada muda: sem `204`, sem cabeçalho novo e sem limite novo. O firmware do S3 precisa tratar o `204` como "nada a tocar".

> A palavra de ativação principal do vaso é detectada no próprio S3 ("Hi ESP", ESP-SR), antes de enviar o áudio. Esta opção do backend continua disponível como camada extra e fica desligada por padrão.

### Rega por voz

Funciona nas duas rotas: se a pessoa pedir ("regar daqui a 1 minuto", "cancela a rega"), o backend valida e a resposta falada já traz a confirmação ou a recusa. Limites padrão: atraso máximo de 24 h, duração máxima de 10 s (padrão 5 s; a demonstração usa 15 s no `.env`), 10 min entre regas, recusa com o vaso offline ou o solo acima de 80%. A configuração usada nos testes e na demonstração define, no `.env`, duração de 15 s e `REGA_INTERVALO_MIN_S=30`, para repetir a rega em sequência. Ver Seção 8.5 de `documents/SDD_GreenSync.md`.

### `POST /dispositivos/{device_id}/regar` (botão "Regar agora" do app)

Cabeçalho `Authorization: Bearer <idToken>` do dono do vaso (401/403/404; no modo legado também a `X-API-Key`); corpo opcional `{"duracao_s": 7}` (sem ele vale o padrão; menor que 1 ou não inteiro dá 422). Responde `{"resultado": "agendada" | "recusada" | "falhou", "id", "motivo"}`; em `recusada`, `motivo` é o código da regra (`sem_dados`, `offline`, `solo_encharcado`, `bomba_ligada`, `intervalo`, `duracao_grande`...). Erro inesperado: 502. Não usa Gemini nem o limite de perguntas; valem as mesmas regras da rega por voz.

### `POST /dispositivos/{device_id}/atualizar` (pede ao vaso para se atualizar)

Cabeçalho `Authorization: Bearer <idToken>` do dono do vaso (401/403/404; no modo legado também a `X-API-Key`); corpo `{"alvo": "wroom" | "s3"}` (outro valor: 422). Versão, URL e hash vêm sempre do registro `firmware/{alvo}`; o app não consegue enviá-los. Responde `{"resultado": "solicitada" | "recusada" | "falhou", "id", "motivo", "versao"}`; recusas: `sem_firmware`, `firmware_invalido`, `sem_dados`, `offline`, `bomba_ligada`, `versao_igual`, `ota_em_curso` (nada é publicado). Grava `devices/{id}.ota` (`solicitada`) numa transação antes de publicar `{"acao":"atualizar",...}` no MQTT (QoS 1, sem retain); atualização parada há mais de `OTA_TIMEOUT_S` (600 s) é considerada travada. Os estados seguintes (baixando, aplicando, ok...) ainda não são escritos.

### `POST /dispositivos/{device_id}/reverter` (administração: volta o vaso para a cópia anterior)

Cabeçalho `X-Admin-Key` (a `X-API-Key` do app não vale; `ADMIN_API_KEY` vazia = 403); corpo `{"alvo": "wroom" | "s3"}`. Mesmas recusas e mesmo fluxo do `atualizar` (`sem_firmware`, `sem_dados`, `offline`, `bomba_ligada`, `versao_igual`, `ota_em_curso`), mas publica `{"acao":"reverter","alvo","id","versao"}` (a versão boa do registro; sem url nem hash) e grava `ota.tipo = "reverter"`. O `atualizar` passa a gravar `ota.tipo = "atualizar"`.

### `POST /firmware/{alvo}/retirar` (administração: retira a versão atual do registro)

`X-Admin-Key`. A versão atual entra em `bloqueadas` (o `PUT /firmware/{alvo}` passa a recusá-la com 409 `versao_bloqueada`) e a `anterior` volta a ser a atual. Sem `anterior`: 409 `sem_versao_anterior`. Responde com o registro novo e a lista de `bloqueadas`.

### OTA automático (`OTA_AUTO`, desligado por padrão)

Com `OTA_AUTO=true`, o backend manda o comando `atualizar` sozinho, reaproveitando o mesmo serviço da rota `/atualizar` (todas as recusas valem: offline, `bomba_ligada`, `ota_em_curso`...). Dois gatilhos, ambos em segundo plano (não atrasam o `PUT` nem o MQTT):

- **`PUT /firmware/{alvo}`** com versão nova: tenta cada vaso `online` cuja versão instalada (`fw` para `wroom`, `fw_s3` para `s3`) seja **menor**.
- **Status MQTT `online`**: confere o vaso que acabou de conectar. Se já alcançou a versão do registro, zera as tentativas.

Só **sobe** de versão (comparação semver; `1.0.0-rc1` < `1.0.0`). Não atualiza se a versão instalada é desconhecida, se a do registro está em `bloqueadas`, se há atualização em andamento (solicitada, baixando, aplicando, com menos de `OTA_TIMEOUT_S`) ou se já houve `OTA_AUTO_TENTATIVAS` tentativas (padrão 2) dessa versão. As tentativas ficam em `devices/{id}.ota_auto.{alvo} = {versao, tentativas, ultimo_erro}` (um mapa por alvo: `wroom` e `s3` contam separado; o formato antigo, um mapa só, é ignorado); recusas (vaso offline, bomba ligada) não contam, só comandos realmente publicados. O `POST /dispositivos/{id}/reverter` passa a pôr a versão revertida (a instalada no vaso) em `bloqueadas` do registro.

**Retentativa.** Se o despacho for recusado por `sem_dados` (vaso recém-conectado, sem leitura) ou `bomba_ligada`, o vaso entra numa lista **em memória** (`id -> alvos pendentes + contador`). A próxima leitura de sensores dele roda a verificação de novo, no máximo `OTA_AUTO_RETENTATIVAS` vezes (padrão 3; 0 desliga), e ele sai da lista ao resolver, ao esgotar as retentativas ou ao reiniciar o backend (um novo status `online` recomeça). A leitura de um vaso fora da lista só consulta esse dicionário: nenhum acesso ao Firestore. Outras recusas (offline, `versao_igual`, `ota_em_curso`...) não são retentadas.

### `PUT /firmware/{alvo}` (administração do OTA)

Alvo `wroom` ou `s3` (outro: 404). Cabeçalho `X-Admin-Key` (a `API_KEY` do app não vale); `ADMIN_API_KEY` vazia = rota desligada (403). Corpo `{"versao": "1.0.0", "url": "https://github.com/...", "sha256": "<64 hex>", "notas": "opcional"}`; só https, com host em `OTA_HOSTS_PERMITIDOS` (padrão `github.com`). Corpo inválido: 422; versão igual à atual: 409; sucesso: 200 com o registro gravado em `firmware/{alvo}` (o anterior vai para o campo `anterior`). Só registra: nenhum comando é enviado ao vaso (salvo com `OTA_AUTO` ligado, veja abaixo). O status MQTT aceita `fw` e `fw_s3` opcionais, gravados em `devices/{id}`.

## Login e vínculo do vaso

O app faz login com **e-mail e senha** (Firebase Authentication) e manda o ID token em `Authorization: Bearer <idToken>`. Cada vaso tem um dono (`devices/{id}.ownerUid`); um usuário pode ter vários vasos.

| Rota | Como autentica |
|---|---|
| `POST /dispositivos/vincular` | token |
| `POST /dispositivos/{id}/regar` e `/atualizar`, `POST /perguntar` | token **do dono** (ou, no modo legado, `X-API-Key`) |
| `POST /audio` | `X-API-Key`, como antes (o S3 não faz login) |
| `/firmware/...` e `POST /dispositivos/{id}/reverter` | `X-Admin-Key`, como antes |

Respostas de autenticação: **401** sem token, com token inválido ou expirado; **403** vaso de outro usuário ou sem dono; **404** vaso inexistente; **502** não deu para conferir o dono (nada é executado); **503** não deu para conferir o token (Google/Firebase fora). O token não é conferido contra revogação: um token revogado vale até expirar (cerca de 1 h). E-mail verificado não é exigido.

> A `X-API-Key` continua abrindo o `/audio`, que lê e rega **qualquer** vaso. Guarde-a só no S3.

### `POST /dispositivos/vincular`

Cabeçalho `Authorization: Bearer <idToken>`; corpo `{"device_id": "vaso-01", "codigo": "ABCD-2345"}` (minúsculas, espaços e hífen são aceitos).

| Código | Quando |
|---|---|
| 200 | `{"device_id": "vaso-01", "vinculado": true}` |
| 401 | sem token válido |
| 404 | `"código ou vaso inválido"` (não revela se o vaso não existe, já tem dono ou o código está errado) |
| 409 | o vaso já é seu |
| 422 | `device_id` ou `codigo` fora do formato |
| 429 | muitas tentativas (traz `Retry-After`): `VINCULO_MAX_TENTATIVAS` por usuário ou `VINCULO_MAX_TENTATIVAS_IP` por IP, a cada `VINCULO_JANELA_S` |
| 502 | Firestore indisponível |
| 503 | `CODIGO_PEPPER` vazio ou Redis indisponível (sem contador, o vínculo é **negado**) |

### Cadastrar o código de um vaso

```bash
# no seu computador (usa o .env e o serviceAccountKey.json locais; grava no Firestore de verdade)
docker compose run --rm --no-deps backend python -m scripts.criar_provisionamento vaso-01

# desvincular um vaso que já tem dono (venda, troca, engano) e gerar um código novo
docker compose run --rm --no-deps backend python -m scripts.criar_provisionamento vaso-01 --redefinir
```

O código (8 caracteres, sem `0 O 1 I L`) aparece **uma única vez**; no Firestore fica só o HMAC dele em `provisionamento/{deviceId}`. Perdeu? Rode de novo. O `CODIGO_PEPPER` do script precisa ser **igual ao do servidor**, senão o código não será aceito (no Render, dá para rodar `python -m scripts.criar_provisionamento vaso-01` no Shell do serviço). `--redefinir` apaga o dono, mas **não** apaga histórico nem cancela regas já agendadas: o próximo dono vê o histórico.

### Regras do Firestore (`firestore.rules`)

Cada usuário lê só os próprios vasos (documento, `historico` e `agendamentos`, com o dono lido no documento pai; `leitura_atual` é um campo do documento) e o próprio `users/{uid}`. A única escrita permitida ao app é mudar o `status` de um agendamento de `pendente` para `cancelada`. `provisionamento` e `firmware` ficam fechados. O backend usa o Admin SDK, que ignora as regras.

Para publicar: Console do Firebase → Firestore Database → Regras → colar o conteúdo de `firestore.rules` → Publicar. O app precisa listar os vasos com `collection('devices').where('ownerUid', isEqualTo: uid)`; sem o filtro, a consulta é negada.

### Ordem segura de ativação

Antes de começar, no Console do Firebase, ative **Authentication → Sign-in method → E-mail/senha**.

1. **(a) Deploy do backend com `AUTH_LEGADO_API_KEY=true`**, junto com `CODIGO_PEPPER` (`openssl rand -hex 32`) e `PROXIES_CONFIAVEIS=1`. O app antigo continua funcionando. Confira o IP (abaixo) e gere o código de cada vaso.
2. **(b) Instale o app novo** em todos os celulares; cada pessoa cria a conta e vincula os vasos. Confira no Firestore que todo vaso em uso tem `ownerUid`.
3. **(c) Publique o `firestore.rules`.** Daqui em diante o app antigo **não lê mais nada**, e vaso sem dono não aparece para ninguém: só publique com o passo (b) completo.
4. **(d) Desligue o legado** (`AUTH_LEGADO_API_KEY=false`) **e troque a `API_KEY`.** A chave nova fica **só no S3** (a antiga está dentro do APK antigo). Até o firmware do S3 receber a chave nova, o `/audio` dele responde 401.

Enquanto o legado estiver ligado, quem tiver a `X-API-Key` age sobre qualquer vaso sem login: encurte essa fase.

### Conferir em produção se o IP real está sendo lido (`PROXIES_CONFIAVEIS=1`)

O log nunca escreve o IP: a cada tentativa de vínculo sai uma linha com o começo do SHA-256 dele, `tentativa de vínculo: ip#<16 caracteres>, X-Forwarded-For com N entrada(s)`.

1. No Render, com `PROXIES_CONFIAVEIS=1` e `CODIGO_PEPPER` preenchido, faça o deploy.
2. No computador, descubra seu IP público: `curl -4 -s https://api.ipify.org`
3. Calcule a marca dele: `printf '%s' "SEU_IP" | sha256sum | cut -c1-16`
4. Faça uma tentativa **com um código errado** a partir desse computador (o token é o de qualquer usuário do app):
   ```bash
   curl -4 -i -X POST https://SEU-BACKEND.onrender.com/dispositivos/vincular \
     -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
     -d '{"device_id":"vaso-teste","codigo":"AAAAAAAA"}'
   ```
   Para obter um `TOKEN` sem o app: `curl -s "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=CHAVE_WEB_DO_FIREBASE" -H "Content-Type: application/json" -d '{"email":"...","password":"...","returnSecureToken":true}'` e use o campo `idToken`.
5. Nos **Logs** do Render, procure `tentativa de vínculo`. A marca deve ser **igual** à do passo 3. Se for diferente, aumente `PROXIES_CONFIAVEIS` para 2 (no máximo o número de entradas mostrado), faça o deploy e repita.
6. Teste contra falsificação: repita o passo 4 com `-H "X-Forwarded-For: 1.2.3.4"`. A marca tem que **continuar a mesma** (só o número de entradas sobe). Se virar a de `1.2.3.4`, o valor está alto demais.
7. Opcional: repita de outra rede (4G); a marca deve mudar.

São até 5 tentativas por usuário a cada 5 minutos; a linha do log sai mesmo quando a resposta é 429.

## Contrato MQTT

Detalhes completos em `documents/SDD_GreenSync.md`, Seção 8.1.

- **Leituras** — `greensync/{deviceId}/sensores`, QoS 1:
  ```json
  {
    "ph": 6.4,
    "umidade_solo": 42,
    "temperatura_ar": 24.1,
    "umidade_ar": 58,
    "bomba_ligada": false,
    "timestamp": 1735000000
  }
  ```
  `umidade_ar` e `timestamp` são opcionais; sem `timestamp`, o backend usa a hora do servidor.
- **Status** — `greensync/{deviceId}/status` → `{"status": "online"}` (retido, ao conectar) ou `{"status": "offline"}` (Last Will do broker).
- **Progresso do OTA** (vaso → backend) — `greensync/{deviceId}/ota`, QoS 1 → `{"alvo": "wroom", "id": "<id do comando>", "estado": "baixando" | "aplicando" | "ok" | "falhou" | "revertido", "versao": "1.2.0", "erro": "hash"}` (`erro` é um código curto, só em falhou/revertido). Só vale para a atualização atual (mesmo `id` e `alvo`), em ordem, e é refletido em `devices/{id}.ota`; a versão instalada continua vindo do status (`fw`, `fw_s3`).
- **Comandos** (backend → vaso) — `greensync/{deviceId}/comandos`, QoS 1, **sem retain**:
  ```json
  {"acao": "regar", "duracao_s": 5, "id": "<idAgendamento>"}
  ```
  O firmware deve assinar esse tópico, **ignorar `id` repetido** e manter o próprio tempo máximo de bomba ligada.

Payload que não bate com o modelo é logado e descartado, sem derrubar o backend.

## Firestore

```
devices/{deviceId}
  status, last_seen
  ownerUid                uid do dono (vazio ou ausente = sem dono)
  leitura_atual: { ph, umidade_solo, temperatura_ar, umidade_ar, bomba_ligada, updated_at }
  historico/{autoId}      ph, umidade_solo, temperatura_ar, umidade_ar, bomba_ligada, timestamp
  agendamentos/{id}       quando, duracao_s, status, origem, motivo, criado_em, atualizado_em
users/{uid}               email, criado_em
provisionamento/{deviceId}  codigo_hash (HMAC), vinculado, atualizado_em
firmware/{alvo}           registro do OTA
```

`leitura_atual` é sobrescrito a cada mensagem e o `historico` acumula, no mesmo batch. Os agendamentos têm status `pendente`, `executando`, `concluida`, `cancelada`, `expirada` ou `falhou` (`concluida` = comando publicado). O app pode cancelar uma rega mudando o status de `pendente` para `cancelada`.

## Variáveis de ambiente

Todas têm padrão; o `.env.example` traz as principais.

| Variável | Descrição |
|---|---|
| `MQTT_HOST` / `MQTT_PORT` | Endereço do broker (Mosquitto local ou EMQX Cloud) |
| `MQTT_USERNAME` / `MQTT_PASSWORD` | Credenciais do broker (vazias no Mosquitto local) |
| `MQTT_USE_TLS` | `false` local, `true` no EMQX Cloud |
| `MQTT_TOPIC_SENSORES` / `MQTT_TOPIC_STATUS` / `MQTT_TOPIC_OTA` | Tópicos assinados (sensores, status e progresso do OTA) |
| `MQTT_TOPIC_COMANDOS` | Tópico dos comandos (`greensync/{device_id}/comandos`) |
| `FIREBASE_CREDENTIALS_PATH` | Caminho da chave de serviço do Firebase (padrão `serviceAccountKey.json`; no Render, `/etc/secrets/<arquivo>`) |
| `PORT` | Porta do servidor (padrão 8000; o Render define sozinho). Lida pelo `Dockerfile`, não pelo Python |
| `RENDER` | Definida pelo próprio Render; liga as checagens de produção (chave vazia/fraca = não sobe). Não cadastre |
| `GEMINI_API_KEY` | Chave da API do Gemini |
| `GEMINI_MODEL` / `GEMINI_MODEL_FALLBACK` | Modelo principal (padrão `gemini-3.5-flash-lite`) e reserva (`gemini-3.1-flash-lite`, usada se o principal der timeout ou 5xx) |
| `TTS_MODEL` / `TTS_MODEL_FALLBACK` | Modelos da voz (opcionais) |
| `TTS_VOICE` / `TTS_ESTILO` / `TTS_SAMPLE_RATE` | Voz, estilo de fala e taxa de amostragem da resposta (opcionais) |
| `API_KEY` | Chave exigida no `X-API-Key` do `/audio` (e das rotas do app no modo legado). Vazia = abertas, só para desenvolvimento |
| `AUTH_LEGADO_API_KEY` | `false` (padrão): regar, atualizar e perguntar exigem o token do dono. `true`: aceitam também a `X-API-Key`, sem checar o dono (só na transição) |
| `CODIGO_PEPPER` | Segredo do HMAC do código de vínculo (`openssl rand -hex 32`). Vazio (padrão) = vínculo desligado. Trocar invalida os códigos já gerados |
| `VINCULO_JANELA_S` / `VINCULO_MAX_TENTATIVAS` / `VINCULO_MAX_TENTATIVAS_IP` | Janela do limite de vínculo (padrão 300 s), tentativas por usuário (5) e por IP (20) |
| `PROXIES_CONFIAVEIS` | Proxies na frente do backend, para achar o IP real no `X-Forwarded-For` (padrão 0; 1 no Render) |
| `REDIS_URL` | Ex.: `redis://redis:6379/0` (vazia = limite de perguntas desligado) |
| `LIMITE_PERGUNTAS` / `JANELA_LIMITE_S` | Perguntas permitidas por janela (padrão 10 por 60 s) |
| `CONTEXTO_TURNOS` / `CONTEXTO_TTL_S` / `CONTEXTO_MAX_CHARS` | Trocas lembradas (padrão 3; 0 desliga), validade em segundos (300) e tamanho máximo de cada fala guardada (300) |
| `LEITURA_VELHA_APOS_S` | Segundos sem leitura para os dados serem tratados como velhos (padrão 120) |
| `REGA_ATRASO_MAX_S`, `REGA_DURACAO_MAX_S`, `REGA_DURACAO_PADRAO_S`, `REGA_INTERVALO_MIN_S`, `REGA_TOLERANCIA_S` | Limites da rega por voz |
| `FUSO_UTC_H` | Fuso para "às 15h" (Brasília = -3) |
| `GEMINI_TIMEOUT_S` / `GEMINI_TIMEOUT_AUDIO_S` / `TTS_TIMEOUT_S` | Prazo por chamada ao Gemini, em segundos: texto (padrão 8), áudio (25) e voz (15) |
| `FIRESTORE_TIMEOUT_S` | Prazo para ler os dados do vaso no Firestore (padrão 5 s); passou disso, a pergunta segue como "sem dados" |
| `WAKE_WORD_ATIVA` / `WAKE_WORD` / `WAKE_LIMITE_CLIPES_POR_MIN` | Palavra de ativação no `/audio` (padrão desligada), a palavra (padrão `greensync`) e quantas falas por minuto, por chave de API, podem chegar ao Gemini com ela ligada (padrão 20) |
| `AUDIO_MAX_BYTES` / `AUDIO_MAX_S` | Tamanho (padrão 1000000 bytes) e duração (15 s) máximos do áudio recebido |
| `TOM_PLANTA` | `planta` (divertido, padrão) ou `informativo` |
| `SOLO_SECO_ABAIXO` / `SOLO_ENCHARCADO_ACIMA` / `TEMP_MIN` / `TEMP_MAX` / `PH_MIN` / `PH_MAX` | Limiares do estado da planta (padrão 30 %, 80 %, 10 °C, 35 °C, 5,5 e 7,5) |
| `ADMIN_API_KEY` / `OTA_HOSTS_PERMITIDOS` | Chave da rota de firmware (vazia = desligada) e hosts permitidos nas URLs dos binários, separados por vírgula (padrão `github.com`) |
| `OTA_AUTO` / `OTA_AUTO_TENTATIVAS` / `OTA_AUTO_RETENTATIVAS` | OTA automático (padrão `false`), tentativas por versão, alvo e vaso (padrão 2) e verificações extras nas próximas leituras quando o despacho é recusado por `sem_dados` ou `bomba_ligada` (padrão 3) |
| `OTA_TIMEOUT_S` | Segundos sem andamento para uma atualização (OTA) ser considerada travada (padrão 600) |
| `LOG_LEVEL` | Nível de log (`DEBUG`, `INFO`, `WARNING`...; valor desconhecido vale `INFO`) |

## Estado atual

| Módulo | Estado |
|---|---|
| Assinante MQTT com reconexão + TLS | Implementado |
| Validação de payload e gravação no Firestore (leitura atual + histórico + status) | Implementado |
| Dados velhos e vaso offline tratados no assistente | Implementado |
| Limite de perguntas no Redis (429 + `Retry-After`) | Implementado |
| `POST /perguntar` e `POST /audio` (Gemini + voz) | Implementado |
| Rega por voz, agendamento persistente e comando MQTT | Implementado (execução no horário com o vaso real ainda não testada) |
| Last Will (`offline` no Firestore quando o vaso cai) | Implementado |
| Contexto curto da conversa no Redis (últimas 3 trocas, 5 min) | Implementado |
| Deploy no Render (`$PORT` dinâmico, chave do Firebase como Secret File, EMQX no lugar do Mosquitto) | Implementado (produção) |
| OTA (registro de firmware, `/atualizar`, `/reverter`, OTA automático) | Implementado e testado com o WROOM |
| Login (Firebase Authentication), vínculo por código, dono por vaso e `firestore.rules` | Implementado e testado com o app (as regras precisam estar publicadas no console do Firebase) |
| Teste de ponta a ponta com o WROOM e o backend | Concluído |
| Teste de ponta a ponta com o S3 e o app | Concluído |

## Produção (Render)

- **Porta:** o `Dockerfile` sobe o uvicorn em `0.0.0.0` na porta de `$PORT` (padrão 8000 localmente; o Render define `PORT`).
- **Saúde:** configure o *Health Check Path* como `/health`. A rota não acessa Firestore, MQTT nem Redis.
- **Chave do Firebase:** suba como **Secret File** no Render e aponte `FIREBASE_CREDENTIALS_PATH=/etc/secrets/<nome-do-arquivo>`. Nada de segredo entra na imagem (`.dockerignore` exclui `.env`, `serviceAccountKey*.json`, `.git` e `tests`).
- **Redis e MQTT:** use o Redis do Render (Key Value) em `REDIS_URL` e o EMQX Cloud em `MQTT_HOST`/`MQTT_PORT`/`MQTT_USERNAME`/`MQTT_PASSWORD` com `MQTT_USE_TLS=true`.
- **Chaves:** `API_KEY` aleatória (`openssl rand -hex 24`). No Render (variável `RENDER=true`, que o próprio Render define) o backend **recusa subir** com `API_KEY` vazia ou fraca (menos de 12 caracteres ou valores como `1234`) e com `ADMIN_API_KEY` preenchida e fraca. `ADMIN_API_KEY` vazia é aceita: só desliga a rota de firmware. `MQTT_USE_TLS=false` ou broker local em produção geram aviso no log.
- **Instância única:** duas instâncias gravariam cada leitura em dobro.
- As demais variáveis de ambiente vão direto no painel do Render (lista completa na seção acima).