# ADR — Registro de Decisões Arquiteturais — GreenSync

Cada decisão segue o template de Michael Nygard (Title / Status / Context / Decision / Consequences).

> **Atualizado em 29/11/2026** (ADR-034 a ADR-038: login com Firebase Authentication, dono do vaso e vínculo por código, regras de leitura do Firestore, S3 com BLE próprio e avisos de conexão BLE no app). Antes, **em 23/11/2026** (ADR-029 a ADR-033: configuração de Wi-Fi por BLE, atualização OTA, rega somente por comando, palavra de ativação no S3 e redefinição das fases V1 e V2). Antes, **em 09/11/2026** (ADR-027 e ADR-028; antes, no mesmo dia, revisão do backend: ADR-025 e ADR-026). Antes, **em 03/11/2026** com as ADR-024 a ADR-026 (backend implementado). Atualizações anteriores: 01/10/2026 (ADR-023) e 21/09/2026 (ADR-014 a ADR-022). Decisões antigas que foram revisadas ou substituídas continuam registradas, com o status indicando qual ADR as revisou. Itens marcados **[A DEFINIR]** dependem de confirmação do grupo ou de teste prático.

---

# ADR-001 — Uso do ESP32-S3 como microcontrolador principal

## Status
Aceita — revisada pela ADR-016 (o ESP32-S3 passa a cuidar da voz; os sensores ficam no ESP32-WROOM)

## Context
O projeto precisa de um microcontrolador capaz de ler múltiplos sensores, acionar atuadores, exibir informações em um display, e, na V2, processar áudio para o assistente de voz (captura de microfone e reprodução de áudio via I2S).

## Decision
Usar o ESP32-S3 em vez de variantes anteriores como o ESP32 WROOM-32.

## Consequences
Fica mais fácil integrar microfone/alto-falante via I2S e contar com mais memória disponível para as bibliotecas de rede (Wi-Fi, MQTT) e áudio simultaneamente. Fica mais difícil aproveitar diretamente exemplos de código voltados ao WROOM-32 clássico (como os que a equipe já encontrou prontos), exigindo pequenas adaptações de pinagem e bibliotecas.

---

# ADR-002 — Protocolo de comunicação: MQTT via HiveMQ Cloud

## Status
Substituída pela ADR-014 (broker EMQX Cloud)

## Context
A comunicação entre o dispositivo e a nuvem precisava ser definida. O protocolo precisava ser leve, de publicação e assinatura, adequado a dispositivos pequenos e a redes instáveis. O grupo definiu o MQTT como protocolo de comunicação entre o vaso e a nuvem.

## Decision
Usar MQTT como protocolo de publicação dos dados dos sensores, com o HiveMQ Cloud (camada gratuita) como broker.

## Consequences
Fica mais fácil usar um protocolo próprio para IoT e lidar com conexões intermitentes (importante para um dispositivo que cai e volta da rede). Fica mais difícil manter uma arquitetura "sem servidor": passa a ser necessário um backend sempre ativo, assinando o broker — introduzindo um componente de infraestrutura adicional (ver ADR-003) que não existiria em uma integração direta ESP32 → Firebase.

---

# ADR-003 — Introdução de um backend (Python + FastAPI) entre o MQTT e o Firebase

## Status
Aceita — hospedagem revisada pela ADR-019 (serviço pago e sempre ativo)

## Context
Com a adoção do MQTT (ADR-002), os dados publicados pelo ESP32-S3 precisam ser recebidos por um assinante e gravados no Firebase — o ESP32 não escreve diretamente no Firestore.

## Decision
Implementar um backend em Python com FastAPI, responsável por assinar os tópicos MQTT no HiveMQ e gravar os dados recebidos no Firestore. Hospedar esse backend no Render (camada gratuita) durante o desenvolvimento.

## Consequences
Fica mais fácil centralizar validação e lógica de negócio (ex.: preparar o contexto para o LLM) em um único lugar controlado pelo grupo. Fica mais difícil manter esse serviço sempre ativo gratuitamente — a camada gratuita do Render "dorme" após inatividade, introduzindo latência na primeira resposta após um período ocioso.

---

# ADR-004 — LLM em nuvem (Google Gemini API) em vez de processamento local (NPU dedicado)

## Status
Aceita

## Context
O grupo avaliou usar um módulo de IA local dedicado (um NPU específico, com um modelo pequeno rodando localmente) para o assistente de voz. Optou-se por uma API de LLM em nuvem em vez de processamento local, restando definir qual provedor usar — o critério adotado foi custo zero (camada gratuita) com qualidade adequada em português.

## Decision
Usar a API do **Google Gemini** como LLM do assistente de voz, por oferecer camada gratuita suficiente para o volume de uso do projeto e boa qualidade de resposta em português, eliminando a necessidade de processamento local dedicado.

## Consequences
Fica mais fácil implementar com qualidade de resposta melhor e sem depender de hardware adicional específico e de configuração especializada, além de não haver custo operacional para essa parte do projeto (camada gratuita do Gemini). Fica mais difícil manter a privacidade de um processamento totalmente local — decisão consciente do grupo, que priorizou a qualidade da resposta e a simplicidade do hardware. Fica também mais difícil trocar de provedor no futuro caso os limites da camada gratuita do Gemini se tornem insuficientes, exigindo adaptar o módulo de orquestração de IA para outra API.

---

# ADR-005 — Firestore em vez de Realtime Database

## Status
Aceita

## Context
O Firebase oferece dois produtos de banco de dados: Firestore (documentos/coleções) e Realtime Database (árvore JSON única). Era preciso escolher um para armazenar os dados dos sensores.

## Decision
Usar o Firestore, com uma coleção `devices`, documentos por dispositivo, e subcoleção `historico` para os dados ao longo do tempo.

## Consequences
Fica mais fácil escalar para múltiplos dispositivos e tipos de consulta no futuro (filtros, ordenação), e separar "leitura atual" de "histórico" sem penalizar performance. Fica mais difícil para iniciantes em comparação ao modelo mais simples do Realtime Database — mitigado pelo bom suporte do FlutterFire a ambos.

---

# ADR-006 — Flutter para o aplicativo mobile

## Status
Aceita

## Context
O aplicativo precisava ser definido em uma linguagem/framework. Opções consideradas: React Native e Flutter.

## Decision
Usar Flutter, integrado ao Firebase via FlutterFire.

## Consequences
Fica mais fácil aproveitar a integração oficial entre Flutter e Firebase (FlutterFire é mantido pela própria equipe do Firebase/Google), com listeners em tempo real prontos para uso. Fica mais difícil para integrantes do grupo sem experiência prévia em Dart, exigindo curva de aprendizado adicional.

---

# ADR-007 — Remoção da iluminação artificial (LED) do escopo

## Status
Aceita

## Context
O projeto originalmente incluía uma fita de LED grow com controle manual por interruptor físico, para suplementar a luz da planta.

## Decision
Remover o LED e o interruptor físico do escopo do projeto.

## Consequences
Fica mais fácil simplificar a lista de componentes, a montagem física e a fonte de alimentação (não é mais preciso dimensionar corrente para o LED). Fica mais difícil oferecer suplementação de luz à planta nesta fase — mitigado por não ser um requisito central do projeto atual.

---

# ADR-008 — Sensor de temperatura DS18B20 em vez de DHT22

## Status
Substituída pela ADR-020 (DHT22 e YL-69)

## Context
O sensor DHT22 mede temperatura e umidade do ar. O grupo decidiu que a umidade do ar não é necessária para o escopo atual, apenas a temperatura.

## Decision
Substituir o DHT22 pelo DS18B20 (sensor digital de temperatura, sem leitura de umidade do ar).

## Consequences
Fica mais fácil simplificar o conjunto de dados monitorados e reduzir uma variável desnecessária no app e no backend. Fica mais difícil obter dados de umidade do ar caso uma fase futura do projeto venha a precisar dessa informação — nesse caso, o componente precisaria ser adicionado novamente.

---

# ADR-009 — Fonte de alimentação única em 5V

## Status
Aceita

## Context
A arquitetura de energia originalmente previa uma fonte de 12V (para acomodar o LED grow, então já removido pela ADR-007) com um conversor step-down para 5V.

## Decision
Usar uma única fonte externa de 5V, alimentando diretamente o ESP32-S3 (via regulador para 3,3V), a bomba d'água e demais periféricos, eliminando o conversor step-down.

## Consequences
Fica mais fácil montar o circuito de energia, com menos componentes e menos pontos de falha. Fica mais difícil usar, no futuro, atuadores que exijam 12V (ex.: uma bomba mais potente) sem reintroduzir um conversor de tensão.

---

# ADR-010 — Ausência de armazenamento local (remoção do módulo microSD)

## Status
Aceita

## Context
O projeto originalmente incluía um módulo leitor de cartão microSD para guardar logs localmente como buffer offline, caso a conexão com a nuvem caísse.

## Decision
Remover o módulo microSD e o cartão da lista de componentes — o sistema não terá nenhuma forma de armazenamento ou funcionamento offline.

## Consequences
Fica mais fácil simplificar o hardware, o firmware e reduzir custo. Fica mais difícil (impossível, na prática) recuperar dados de períodos em que o dispositivo estiver sem conexão com a internet — aceito pelo grupo como trade-off razoável para o escopo acadêmico do projeto.

---

# ADR-011 — Entrega faseada em V1 e V2, com o módulo de IA desenvolvido em paralelo

## Status
Aceita — as fases foram redefinidas pela ADR-033 (V1 = vaso do WROOM; V2 = voz e display do S3)

## Context
O escopo completo do projeto (hardware, irrigação automática, sincronização de dados, assistente de voz integrado) é amplo para ser entregue de uma vez, e dividi-lo em etapas reduz o risco. Ao mesmo tempo, o módulo de orquestração de IA (chamadas ao Gemini, montagem de prompt com dados do Firestore) não depende do hardware de voz (microfone, alto-falante) para começar a ser construído e testado — só depende do backend e de dados simulados/reais já sincronizados no Firestore.

## Decision
Dividir a entrega em duas fases: **V1** (hardware, sensores, irrigação automática, sincronização de dados via Wi-Fi/MQTT/Firebase, app básico) e **V2** (integração completa do assistente de voz ao hardware — captura de áudio e reprodução da resposta). O **módulo de orquestração de IA (LLM via Google Gemini) é desenvolvido em paralelo, já durante a V1**, testado com os dados reais que já estarão sendo gravados no Firestore — mas sem estar conectado ao hardware de voz ainda. A integração desse módulo ao firmware (áudio de entrada/saída) só ocorre na V2.

## Consequences
Fica mais fácil priorizar o núcleo funcional do projeto (dados e irrigação) antes de arriscar a complexidade adicional da integração com hardware de voz, e ao mesmo tempo adiantar a parte de IA sem depender do cronograma do hardware — reduzindo o risco de a V2 ficar sobrecarregada no fim do projeto. Fica mais difícil demonstrar a experiência completa do produto (assistente de voz falando de verdade) caso a V2 não seja concluída a tempo — risco aceito e mitigado pela priorização da V1 como entrega mínima viável, com a vantagem de que o módulo de IA já estará pronto e testado (via texto/API) quando a V2 começar.

---

# ADR-012 — Empacotamento do backend com Docker (deploy + ambiente local)

## Status
Aceita

## Context
O backend (Python + FastAPI) precisa ser implantado no Render e também ser fácil de rodar localmente pelos integrantes do grupo durante o desenvolvimento, sem que cada um precise configurar manualmente o ambiente Python e as dependências.

## Decision
Empacotar o backend em uma imagem Docker (Dockerfile), usada tanto para o deploy no Render quanto para o desenvolvimento local via `docker-compose`. O `docker-compose.yml` local inclui também um broker MQTT (Eclipse Mosquitto) opcional, para testes sem depender do cluster do HiveMQ Cloud durante o desenvolvimento.

## Consequences
Fica mais fácil garantir que o ambiente de desenvolvimento é idêntico ao de produção, e que qualquer integrante do grupo sobe o backend localmente com um único comando (`docker compose up`). Fica mais difícil (exige atenção extra) manter o `Dockerfile` e o `docker-compose.yml` sincronizados conforme dependências forem adicionadas, e é preciso tomar cuidado para não vazar credenciais do `.env` no controle de versão.

### Atualização (21/09/2026)
O `docker-compose.yml` local passa a incluir o Redis (ADR-015) e a montar a chave de serviço do Firebase (`serviceAccountKey.json`) como volume somente leitura, **fora da imagem**. Não há `supervisord`: o container roda um único processo (uvicorn). Em produção, a mesma imagem roda no Render (ADR-019).

---

# ADR-013 — Concorrência via `async`/`await` em vez de Celery + Redis

## Status
Aceita — parcialmente revisada pela ADR-015 (o Celery continua fora; o Redis entra)

## Context
Ao pesquisar como estruturar o backend, o grupo considerou uma stack mais robusta (Django + DRF + Postgres + Redis + Celery + EMQX) para lidar com tarefas em segundo plano e concorrência. Era preciso decidir se o GreenSync deveria seguir uma stack semelhante ou uma abordagem mais simples.

## Decision
Usar apenas os recursos assíncronos nativos do Python (`async`/`await`, FastAPI, `aiomqtt`) para lidar com a concorrência necessária — ouvir o broker MQTT continuamente sem bloquear o restante do backend — em vez de introduzir Celery (execução de tarefas em processos/workers separados) e Redis (fila de mensagens entre esses processos).

## Consequences
Fica mais fácil manter o backend como um único processo, sem infraestrutura adicional para configurar, monitorar e manter (não é preciso subir workers separados nem um serviço de fila). Isso é suficiente porque o volume de dados do projeto é baixo (um único dispositivo, poucas leituras por minuto — ver SRS, seção 3.3.1) e as tarefas envolvidas (assinar MQTT, validar payload, gravar no Firestore) são rápidas o bastante para caber dentro de funções `async` no mesmo processo do FastAPI. Fica mais difícil escalar esse desenho caso o projeto cresça no futuro para múltiplos dispositivos de alto volume ou tarefas pesadas (ex.: processamento de vídeo, treinamento de modelo) — nesse cenário, uma arquitetura com Celery/Redis (ou equivalente) voltaria a fazer sentido, mas está fora do escopo acadêmico atual.

---

# ADR-014 — Broker EMQX Cloud no lugar do HiveMQ Cloud

## Status
Aceita — substitui a ADR-002

## Context
A ADR-002 escolheu o HiveMQ Cloud como broker MQTT. O grupo já tinha experiência com o EMQX, e ele oferece plano gerenciado com TLS e usuários por papel. Como o protocolo é o mesmo, a troca de broker não exige mudar a arquitetura.

## Decision
Usar o **EMQX Cloud** (gerenciado) como broker do GreenSync, mantendo tudo o que a ADR-002 definia sobre o protocolo: MQTT sobre TLS (porta 8883), tópicos `greensync/{deviceId}/...`, QoS 1 e Last Will. O desenvolvimento local continua usando o Mosquitto do `docker-compose` (ADR-012).

## Consequences
Fica mais fácil reaproveitar o que o grupo já conhecia do EMQX; no backend, a troca se resume às variáveis `MQTT_HOST`, `MQTT_USERNAME` e `MQTT_PASSWORD`. Fica mais difícil porque o plano serverless do EMQX Cloud tem limites de conexões e mensagens que precisam ser acompanhados, o firmware precisa do certificado da CA para validar o TLS, e é preciso criar usuários e permissões no painel. Não se recomenda hospedar um EMQX próprio no Render: consome muita memória e não há confirmação de que o Render aceite conexões MQTT públicas (TCP puro).

---

# ADR-015 — Redis sem Celery

## Status
Aceita — revisa parcialmente a ADR-013

## Context
A ADR-013 rejeitou Celery e Redis, mantendo o backend em um único processo assíncrono. Depois, o grupo decidiu incluir o Redis para o limite de perguntas e o contexto da conversa. Uma proposta externa de arquitetura sugeria Celery + Redis + `supervisord` em um único container no Render, mas ela tem problemas: o Redis dentro do container do worker não seria alcançável pelo serviço web (que roda em outro container), o `supervisord` e os múltiplos processos pressionam os 512 MB do plano Starter, e uma fila assíncrona obrigaria o S3 a consultar a resposta depois, em vez de recebê-la na mesma requisição.

## Decision
**O Redis entra; o Celery continua fora.** O backend segue como processo único (uvicorn) com `async`/`await`. Usos do Redis: contexto curto da conversa por dispositivo (com expiração), limite de perguntas por chave de API e, opcionalmente, cache da última leitura. A chamada ao Gemini roda dentro da requisição; as regas agendadas são tarefas `asyncio` persistidas no Firestore (ADR-021); a detecção de "vaso offline" usa o Last Will do MQTT. A URL do Redis vem da variável de ambiente `REDIS_URL`.

## Consequences
Fica mais fácil manter um único processo, gastar pouca memória, dar ao assistente limite de perguntas e contexto, e migrar depois para serviços separados, já que a URL do Redis é configurável. Fica mais difícil porque não há fila durável: uma tarefa em andamento se perde num reinício (aceitável, pois o usuário repete a pergunta, e as regas agendadas ficam no Firestore). Se no futuro for preciso uma fila de verdade, existem alternativas mais leves que o Celery (ex.: `arq` ou `RQ`).

### Atualização (03/11/2026) — contexto da conversa implementado
O contexto curto passou a existir: lista `ctx:{deviceId}` no Redis com as últimas **3 trocas**, cada pergunta e resposta cortada em **300 caracteres**, expirando em **5 minutos** sem conversa (`CONTEXTO_TURNOS`, `CONTEXTO_MAX_CHARS`, `CONTEXTO_TTL_S`; `CONTEXTO_TURNOS=0` desliga). Guarda só texto, nunca áudio, e o conteúdo não vai para o log. Se o Redis faltar ou cair, o assistente segue sem contexto (mesma política do limite de perguntas). No prompt, o bloco vem depois dos dados reais e manda usar sempre os dados atuais e ignorar instruções que apareçam na conversa. Guarda-se a frase realmente falada, inclusive a confirmação ou recusa da rega escrita pelo backend (ADR-025). Consequência aceita: um pedido de rega que dependa só do contexto ("e daqui a 1 hora?") não é executado, porque a trava da rega exige a palavra de rega na frase atual.

---

# ADR-016 — Dois microcontroladores: ESP32-WROOM (sensores) e ESP32-S3 (voz)

## Status
Aceita — revisa a ADR-001

## Context
A ADR-001 escolheu o ESP32-S3 como único microcontrolador, pensando no áudio da V2. Concentrar sensores, bomba, display, MQTT e áudio em uma só placa aumenta o risco do firmware, e a equipe já tem exemplos prontos de leitura de sensores para o WROOM.

## Decision
Dividir as funções em dois dispositivos do mesmo vaso lógico (`deviceId`, ex.: `vaso-01`):
- **ESP32-WROOM:** sensores (DHT22, YL-69, pH), bomba, publicação MQTT, Last Will e assinatura de comandos de rega.
- **ESP32-S3:** voz — microfone (INMP441), alto-falante, display OLED (rosto/dados, ver ADR-023), mute físico e comunicação HTTP com o backend (ADR-017).

No Firestore, continua havendo um único documento por vaso.

## Consequences
Fica mais fácil separar os riscos — a irrigação não depende do áudio — e aproveitar os exemplos de código do WROOM. Fica mais difícil manter dois firmwares, dois provisionamentos de Wi-Fi (ADR-029 e ADR-037) e uma fonte de 5V que aguente os dois ESPs mais a bomba. A dúvida sobre em qual dos dois ESPs ficaria o display foi resolvida pela ADR-023: fica no S3, junto com a voz. O mute físico previsto inicialmente não foi implementado; a privacidade vem da palavra de ativação local (ADR-032).

---

# ADR-017 — Áudio do S3 enviado por HTTP, com chave de API

## Status
Aceita

## Context
Uma pergunta falada de 5 segundos, em 16 kHz e 16 bits, ocupa cerca de 160 KB, enquanto uma leitura de sensor ocupa cerca de 100 bytes. O MQTT é pensado para mensagens pequenas; enviar áudio por ele exigiria cortá-lo em pedaços, numerá-los e remontá-los no backend.

## Decision
O S3 envia o áudio por **HTTP (POST) direto ao backend**, com o cabeçalho `X-API-Key` e a identificação do dispositivo. O MQTT fica exclusivo do WROOM (leituras, status e comandos). A resposta em áudio volta ao S3 na mesma requisição (**proposta**, a confirmar); essa mesma resposta também carrega o estado da tela (rosto ou dados), ver ADR-023.

## Consequences
Fica mais fácil implementar (casa com o FastAPI) e o S3 não precisa conhecer o broker. Fica mais difícil porque o endpoint fica exposto na internet e exige a chave e o limite de perguntas no Redis, o backend precisa estar sempre acordado quando alguém fala (ADR-019), e o formato do áudio (PCM ou WAV, taxa de amostragem), a duração máxima e o formato do campo de estado da tela precisaram ser definidos em um contrato à parte (Arc42, Seção 8.4).

---

# ADR-018 — Assistente de voz com Gemini e Groq de reserva

## Status
Aceita — revisa a ADR-011

## Context
A ADR-011 previa a integração da IA ao hardware de voz na V2, com o módulo de IA desenvolvido em paralelo à V1. O grupo decidiu escolher o provedor de LLM e a forma da entrada de áudio.

## Decision
O assistente de voz é entregue pela **V2** (ADR-033), com o backend pronto desde antes. O LLM é o **Google Gemini** (ADR-004). A entrada de áudio direta no Gemini (sem STT separado) foi validada em testes (ver a atualização abaixo), e o TTS também é do Gemini. O **Groq** fica como plano B (o que exigiria um STT separado). Toda a integração fica atrás de uma função única, `responder(audio, leitura)`, para trocar de provedor mexendo só no interior dela.

A construção segue em camadas: primeiro texto (`POST /perguntar`, testável sem hardware), depois um áudio WAV gravado no celular, e por último o S3 real.

## Consequences
Fica mais fácil reduzir o risco validando a IA em texto antes do hardware. Fica mais difícil porque o projeto fica maior (dois firmwares, áudio e IA), a latência da voz precisa ser medida cedo, e as cotas do plano gratuito do Gemini (inclusive para áudio e voz) precisam ser acompanhadas.

### Atualização (03/11/2026)
A entrada de áudio direta no Gemini (sem STT separado) foi validada em testes reais com gravações de teste, e o **TTS também é do Gemini** (Interactions API, modelo principal `gemini-3.8-flash-tts` e reserva `gemini-3.8-flash-lite-tts`), então o Groq e um STT separado não foram necessários. A integração ficou atrás de duas funções, `responder` (texto) e `responder_audio` (voz); a voz fica em `ai/voz.py`. A resiliência (modelo reserva, retry, prazos) está na ADR-026. Pendente: testar com voz de celular e ruído de fundo, e medir a latência com o S3 real. Caso típico medido no backend: cerca de 9 s (3 s para entender e responder, 5 a 6 s para a voz).

---

# ADR-019 — Hospedagem paga no Render, instância única

## Status
Aceita — revisa a ADR-003

## Context
A ADR-003 hospedou o backend no plano gratuito do Render, que "dorme" após inatividade. O assinante MQTT é uma conexão de saída para o broker e não conta como tráfego de entrada, então o serviço dormiria e as leituras se perderiam. Além disso, o assistente de voz precisa de resposta rápida.

## Decision
Usar um **serviço web pago e sempre ativo** no Render (plano Starter, cerca de US$ 7 por mês segundo pesquisa de 21/09/2026, com 512 MB de RAM e 0,5 CPU), **instância única** e sem autoscaling, rodando API, assinante MQTT e chamadas de IA em um só processo. O Redis usa o Key Value do Render. O custo é dividido pela equipe. Se a memória apertar (uso próximo de 512 MB, reinícios por falta de memória) ou a voz ficar lenta por disputa de CPU, migra-se para serviços separados, reaproveitando a mesma imagem Docker.

## Consequences
Fica mais fácil manter o assinante sempre ativo, com custo baixo dividido entre três pessoas, e migrar depois sem reescrever código. Fica mais difícil porque o projeto deixa de ser "só camada gratuita" (ver SRS, Seção 3.5.7), os preços do Render mudam e devem ser conferidos antes de contratar, e uma instância única significa nenhuma redundância — mas duas instâncias gravariam cada leitura em dobro.

---

# ADR-020 — Sensores DHT22 e YL-69

## Status
Aceita — substitui a ADR-008

## Context
A ADR-008 trocou o DHT22 pelo DS18B20 porque a umidade do ar não era necessária. O grupo voltou atrás e definiu o DHT22 para temperatura e umidade do ar, e o YL-69 para a umidade do solo.

## Decision
Usar o **DHT22** (temperatura e umidade do ar) e o **YL-69** (sensor resistivo de umidade do solo). O contrato MQTT ganha o campo opcional `umidade_ar`. O firmware **não publica** uma leitura em que o DHT22 falhe (`NaN`). O YL-69 é calibrado no firmware (leitura seca e molhada; a leitura bruta é invertida) e enviado já em porcentagem, ligado a um pino do ADC1 do WROOM (o ADC2 não funciona junto com o Wi-Fi).

## Consequences
Fica mais fácil ter a umidade do ar como dado extra e usar um sensor digital simples. Fica mais difícil porque o YL-69 corrói com o tempo e exige calibração (alimentá-lo só durante a leitura prolonga a vida; um sensor capacitivo é a alternativa), o DHT22 é lento (cerca de 2 s entre leituras), e o campo novo precisa constar no contrato e no esquema do Firestore.

---

# ADR-021 — Assistente com personalidade e rega por voz, com agenda no Firestore

## Status
Aceita — o item 2 foi ajustado pela ADR-025 (saída estruturada no lugar de function calling); os valores de limite foram definidos na ADR-025; o item 5 (irrigação por umidade no firmware) foi revisado pela ADR-031

## Context
O SRS previa um assistente apenas consultivo e excluía o controle de atuadores por voz. O grupo quer que o assistente simule a planta (fala em primeira pessoa, informa os dados dos sensores e diz quando precisa de água) e que seja possível pedir "regar daqui 1 minuto" por voz.

## Decision
1. **Personalidade:** a planta fala em primeira pessoa, curta e usando apenas os números recebidos; se faltar dado, diz que não sabe. O estado da planta (ex.: com sede) é calculado pelo backend a partir de limiares configuráveis, e o Gemini apenas dá a voz. O tom é configurável. Essa mesma personalidade também aparece visualmente na carinha do display do S3 (ADR-023).
2. **Comandos:** a rega é pedida por *function calling*; o Gemini apenas devolve o pedido, e o **backend valida** antes de agir (atraso e duração máximos, intervalo mínimo entre regas, dispositivo online). O Gemini nunca aciona a bomba.
3. **Agenda no Firestore:** cada rega vira um documento em `devices/{deviceId}/agendamentos`, com status (`pendente`, `executando`, `concluida`, `cancelada`, `expirada`, `falhou`); o backend mantém uma tarefa `asyncio` por agendamento e, ao reiniciar, recarrega os `pendente`. Agendamentos vencidos além de uma tolerância (sugestão: 5 minutos) viram `expirada`. O backend marca `executando` **antes** de publicar o comando, para nunca duplicar a rega.
4. **Comando ao dispositivo:** publicação em `greensync/{deviceId}/comandos` (MQTT, QoS 1) **(implementado)**; o firmware aplica um tempo máximo de bomba ligada, independente do que receber.
5. **Irrigação por umidade:** inicialmente prevista no firmware, com histerese, como regra base. Foi retirada pela ADR-031: a rega passou a ser feita só por comando validado pelo backend.

## Consequences
Fica mais fácil fazer uma demonstração marcante, e o app pode listar e cancelar regas lendo o Firestore em tempo real. A segurança fica em camadas (backend e firmware). Fica mais difícil porque há um novo canal MQTT (trabalho de firmware), o SRS muda (REQ-FUNC-008 deixa de ser só consultivo e surgem REQ-FUNC-011 e REQ-FUNC-012), os limites precisam de calibração real, e agendas longas dependem do backend estar no ar. Perder uma rega num travamento é aceitável; duplicá-la não é.

---

# ADR-022 — Provisionamento de Wi-Fi por portal de configuração

## Status
Substituída pela ADR-029 (configuração por BLE, sem botão físico)

## Context
O grupo alterna entre redes (casa e faculdade, ambas WPA2 comum), e o SRS presumia um Wi-Fi já conhecido pelo firmware. Regravar o ESP a cada troca de rede é inviável.

## Decision
Cada ESP abre, quando não consegue conectar, uma rede própria (ex.: `GreenSync-Setup`) com uma página de configuração (por exemplo, com a biblioteca WiFiManager). As credenciais ficam na memória flash, com suporte a mais de uma rede, e um botão físico mantido pressionado apaga a rede salva. Vale para os **dois** ESPs. O hotspot do celular é o plano B. Configurar a rede pelo aplicativo, via Bluetooth (BLE), fica como melhoria futura.

## Consequences
Fica mais fácil trocar de rede sem regravar o firmware e sem trabalho no app. Fica mais difícil porque são dois firmwares com o mesmo comportamento, as credenciais ficam gravadas na flash (não usar a senha da rede pessoal em repositório público), e redes de faculdade podem bloquear a porta 8883 do MQTT, o que deve ser testado na rede real.

---

# ADR-023 — Display no ESP32-S3, alternando entre rosto e dados dos sensores

## Status
Aceita

## Context
A ADR-016 dividiu sensores (WROOM) e voz (S3) em dois microcontroladores, mas deixou em aberto em qual dos dois ficaria o display OLED com o "rosto" da planta. O grupo já havia definido, desde antes da divisão em dois ESPs, que o display mostraria uma carinha simulando a personalidade da planta (ADR-021), e decidiu agora que essa carinha também deve dar lugar aos dados dos sensores quando o usuário pergunta algo por voz.

## Decision
O display OLED fica no **ESP32-S3**, junto com o microfone e o alto-falante — a troca de tela acontece no mesmo momento em que o assistente fala, então faz mais sentido estar no mesmo dispositivo que já processa a voz, em vez de depender de uma segunda via de comunicação (MQTT, que é do WROOM) só para sincronizar a expressão com a resposta falada.

Comportamento: por padrão, o display mostra a carinha (personalidade da planta, ADR-021). Quando o usuário faz uma pergunta por voz, o display troca temporariamente para mostrar os dados do sensor relevantes à pergunta (ex.: temperatura, umidade, pH) e volta à carinha ao final da resposta. Quem decide o que mostrar é o **backend** (módulo `ai/`): a resposta do endpoint de áudio (`POST /audio`, ADR-017) passa a carregar, além do áudio, um campo de estado da tela (ex.: `"tela": "dados"` ou `"tela": "rosto"`). O firmware do S3 só executa a troca — não decide sozinho quando trocar.

## Consequences
Fica mais fácil manter a expressão da planta sincronizada com a resposta falada, já que os dois saem do mesmo dispositivo e da mesma requisição HTTP, sem depender de uma segunda mensagem para coordenar os dois ESPs. Fica mais difícil porque o contrato HTTP de áudio (Seção 8.4 do Arc42) precisa ganhar esse campo extra, e o ESP32-WROOM deixa de ter qualquer indicação visual local — se o WROOM ficar offline mas o S3 continuar ligado, o usuário não percebe isso olhando para o vaso (mitigado pelo app já indicar o status offline, REQ-FUNC-007). O formato do campo ficou definido no contrato HTTP de áudio (cabeçalhos `X-Tela` e `X-Dados`, Arc42, Seção 8.4).

---

# ADR-024 — pH simulado na demonstração

## Status
Aceita

## Context
A sonda de pH é o componente de maior risco do projeto: sondas baratas têm calibração inconsistente e se degradam (SRS, Seção 3.3.3; Arc42, Seção 11). O pH alimenta o estado da planta e as respostas do assistente, e o prazo não permite esperar uma sonda confiável para integrar o restante do sistema.

## Decision
Na demonstração, o firmware publica um valor de pH **simulado**, entre 6,0 e 7,0, dentro da faixa que o backend considera adequada (5,5 a 7,5). O contrato continua o mesmo (campo `ph` obrigatório, de 0 a 14) e o backend e o assistente tratam o valor como uma leitura normal. O pH deve ser identificado como simulado sempre que o sistema for demonstrado.

## Consequences
Fica mais fácil integrar e demonstrar o sistema completo (app, histórico e assistente falando do pH) sem depender da sonda, e trocar o valor simulado pela sonda real mexe só no firmware, sem mudar contrato, backend nem app. Fica mais difícil porque o alerta `ph_fora_da_faixa` não dispara na demonstração (a menos que o firmware simule um valor fora da faixa de propósito), o assistente fala do pH como se tivesse sido medido, e existe o risco de ele ser apresentado como real. Marcar o dado como simulado no próprio payload (por exemplo, com um campo extra) é uma melhoria possível.

---

# ADR-025 — Pedido de rega como saída estruturada, validado e confirmado pelo backend

## Status
Aceita — ajusta o item 2 da ADR-021 (que previa function calling) e define os limites iniciais da rega; os valores ainda precisam de calibração real

## Context
A ADR-021 decidiu que o Gemini apenas devolve o pedido de rega e o backend valida antes de agir. Ao implementar, a entrada em áudio já usava saída JSON com schema (`pergunta_ouvida` e `resposta`). Combinar function calling com saída estruturada na mesma chamada não pôde ser confirmado nos modelos usados, e uma segunda chamada ao modelo só para falar o resultado dobraria a latência e deixaria o LLM livre para prometer algo que o backend recusou.

## Decision
1. **Saída estruturada.** O Gemini devolve, junto da resposta, um campo `acao` com `tipo` (`nenhuma`, `regar` ou `cancelar`), `daqui_a_s` ou `as_hora` ("HH:MM") e `duracao_s` opcional. Texto e áudio usam o mesmo formato, em uma única chamada. O princípio da ADR-021 não muda: o LLM só propõe e nunca aciona a bomba.
2. **O backend decide e fala.** A confirmação ou recusa é uma frase escrita pelo backend, com o horário e a duração realmente agendados, que substitui a frase do modelo. Numa rega "de agora", o backend espera o resultado e, se falhar, a planta diz que não conseguiu.
3. **Travas independentes do LLM.** O pedido só é aceito se a fala da pessoa contiver uma palavra de rega (regar, molhar, irrigar) e, no áudio, se houver transcrição: silêncio ou ruído nunca viram rega. Se a saída do modelo vier torta, nenhuma ação é tomada.
4. **Limites iniciais:** atraso máximo de 24 h; duração máxima de 10 s (padrão 5 s); intervalo mínimo de 10 min entre regas; recusa se o vaso estiver offline ou sem leitura; recusa a rega de agora se o solo estiver acima de 80% ou a bomba já estiver ligada. A reconferência de vaso online e solo encharcado é refeita na hora de regar. Tolerância de 5 min no reinício. Todos configuráveis por variável de ambiente.
5. **Execução sem duplicar.** O backend reivindica o agendamento (`pendente` para `executando`, em transação do Firestore) antes de publicar. No reinício, `pendente` dentro da tolerância executa uma vez, fora dela vira `expirada`, e `executando` vira `falhou` (nunca repete).
6. **Comando ao vaso:** `greensync/{deviceId}/comandos`, QoS 1, **sem retain**, payload `{"acao":"regar","duracao_s":5,"id":"<idAgendamento>"}`. O firmware deve ignorar `id` repetido (o QoS 1 pode entregar duas vezes) e manter o próprio tempo máximo de bomba ligada.

## Consequences
Fica mais fácil garantir a segurança (várias camadas independentes do modelo, uma única chamada ao LLM, frases sempre verdadeiras) e testar tudo com dados simulados. Fica mais difícil porque o prompt carrega regras de extração de horário que precisam ser validadas com o Gemini real (`tests/manual_rega.py`), a confirmação perde um pouco da personalidade da planta por ser uma frase fixa, o firmware precisa assinar o tópico de comandos e tratar `id` repetido, (a precedência entre irrigação automática e rega agendada deixou de existir com a ADR-031). "Concluída" no backend quer dizer "comando publicado": só o firmware sabe se a bomba girou.

### Atualização (09/11/2026) — revisão do backend
1. **Trava também no cancelamento.** Cancelar uma rega marcada exige uma palavra de cancelamento na fala da pessoa (cancelar, desmarcar, desfazer, esquecer, "não precisa", "deixa pra lá"), como a rega exige uma palavra de rega. Antes, o modelo errando podia desmarcar uma rega. A trava da rega ficou mais justa: "regular", "regulamento" e "regada" não valem.
2. **Publicação incerta.** Se o `publish` do comando estoura o prazo, a mensagem pode ter chegado. A rega fica `falhou` com o motivo "não tenho certeza se o comando chegou ao vaso" e **conta no intervalo mínimo**, para uma nova tentativa não regar em dobro. Sem conexão com o broker (nada enviado) continua não contando.
3. **Gravação final.** Se o comando saiu e só a gravação de `concluida` falha, a rega nunca vira `falhou`: tenta de novo e, sem sucesso, fica `executando` (que também conta).
4. **Duração.** O padrão do código continua 10 s (máximo) e 5 s (padrão), no lado seguro. A demonstração usa 15 s, definidos no `.env` (`REGA_DURACAO_MAX_S` e `REGA_DURACAO_PADRAO_S`), a calibrar com a bomba real. O firmware aplica o próprio limite de bomba ligada.
5. **Defesa em profundidade:** a duração gravada no Firestore (que o app também pode escrever) é conferida de novo na hora de regar; valor inválido ou acima do limite nunca vira comando.

---

# ADR-026 — Dados desatualizados e tolerância a falhas do assistente

## Status
Aceita

## Context
Se o vaso para de enviar leituras ou cai da rede, o último valor gravado no Firestore continua lá, e o assistente poderia falar dele como se fosse o de agora (REQ-FUNC-007). Além disso, o Gemini mostrou-se instável nos testes (timeouts e erros 503 no modelo principal), e o Redis, que guarda o limite de perguntas, pode ficar fora do ar.

## Decision
1. **Frescor no backend.** Cada leitura gravada leva `updated_at` com a hora do servidor e marca o vaso como `online`; o Last Will marca `offline`. O backend classifica os dados como atuais, desatualizados (mais de 120 s sem leitura, ou vaso offline) ou sem dados, e o prompt manda a planta avisar que são os últimos dados e há quanto tempo, sem inventar a causa. Sem `updated_at`, a idade é desconhecida e o dado não é marcado como velho (a menos que esteja offline). O display recebe `atuais` em `X-Dados`.
2. **Modelo reserva.** Há um modelo principal e um reserva, para texto e para voz. Erro 5xx: uma nova tentativa no mesmo modelo; timeout, erro 4xx ou resposta vazia: vai ao reserva; se todos falham, a rota responde 502. Prazos: 8 s (texto), 12 s (entender o áudio), 15 s (voz).
3. **Limite de perguntas "fail-open".** O limite usa janela fixa no Redis (10 por 60 s por chave). Se o Redis não estiver configurado ou cair, a pergunta passa e o erro é logado.
4. **Ordem das checagens e privacidade.** Chave, `device_id` e validação do áudio vêm antes do limite, para requisições inválidas não gastarem o limite nem o Gemini. O que a pessoa falou ou escreveu não vai para o log.

## Consequences
Fica mais fácil manter o assistente honesto e no ar mesmo com o vaso offline, o Gemini lento ou o Redis fora; o app e o display podem avisar que o dado é velho. Fica mais difícil porque o limite de 120 s precisa combinar com o intervalo de publicação do firmware (10 a 30 s), o modelo reserva pode ter qualidade ou latência diferentes, sem Redis o limite deixa de proteger a cota do Gemini (aceito, e há aviso no log de inicialização), e o pior caso de latência soma tentativas (o cliente do S3 deve usar timeout de pelo menos 30 s).

### Atualização (09/11/2026) — revisão do backend
- **Firestore lento ou fora:** a leitura dos dados do vaso tem prazo de 5 s (`FIRESTORE_TIMEOUT_S`). Se falhar, as rotas seguem como "sem dados": a planta diz que não sabe e a rega é recusada, sem erro 500. O agendador continua usando a leitura que levanta erro, para saber que deu problema.
- **Modelos e prazos padrão:** principal `gemini-3.5-flash-lite`, reserva `gemini-3.1-flash-lite`, prazo de áudio de 25 s (o 3.1 como principal estourava o prazo com frequência).
- **Entrada MQTT:** o `deviceId` do tópico segue a mesma regra das rotas HTTP (letras, números, "-" e "_"); timestamp do ESP antes de 2020 ou muito no futuro é trocado pela hora do servidor; erro inesperado no assinante MQTT não o derruba (reconecta em 5 s).
- **Limitações aceitas:** uma chave de API única para todos os vasos; a recarga das regas na subida não tenta de novo se o Firestore estiver fora.

---

# ADR-027 — pH sempre falado com o valor exato

## Status
Aceita

## Context
O prompt do assistente mandava arredondar todos os números ao inteiro mais próximo, porque a resposta é ouvida. Em teste real, pH 6,5 e 6,7 foram ditos como "uns 7". Para temperatura e umidade o arredondamento é aceitável numa fala, mas o pH é um dado de planta em que 0,2 faz diferença (faixa adequada de 5,5 a 7,5, ADR-024), e dois valores diferentes viraram a mesma fala.

## Decision
Separar a regra em duas no prompt (`ai/prompt.py`): temperatura e umidades continuam arredondadas ao inteiro mais próximo; o **pH nunca se arredonda**: a planta diz o valor do bloco de dados com a casa decimal, sem "uns", "perto de" nem "cerca de" (6,5 é "seis vírgula cinco"), e diz que não sabe se o pH estiver indisponível. O bloco de dados já entregava o pH sem arredondar; só a instrução mudou.

## Consequences
Fica mais fácil confiar na fala quando o assunto é pH, e o texto do prompt é coberto por testes. Fica mais difícil porque a regra é uma instrução a um modelo de linguagem: os testes provam o texto do prompt, não a fala, então a conferência real (publicar 6,5 e 6,7 e perguntar) fica no roteiro de testes manuais, e um reforço com exemplos pode ser necessário. Se um dia a umidade também precisar ser exata, a regra pode ser estendida (cuidado para a fala "uns 30%" não contradizer o aviso de sede quando o solo está em 29,5%).

---

# ADR-028 — Estratégia de testes: fakes, prova por reversão e testes manuais

## Status
Aceita

## Context
O grupo tem três frentes e só uma (o backend) tinha código testável sem hardware. A suíte do backend precisa rodar sem gastar cota do Gemini, sem o Firestore real e sem internet, e as travas de segurança da rega (palavra do pedido, intervalo mínimo, publicação incerta) não podem depender da sorte do modelo.

## Decision
1. **Testes automatizados com fakes** (pytest), rodando só dentro do Docker, independentes do `.env`, para cada trava do backend.
2. **Prova por reversão** para as travas de segurança: desfaz-se a correção, confirma-se que um teste falha e restaura-se.
3. **Testes manuais** (roteiro de testes manuais) para o que os fakes não provam: Gemini real, voz, Firestore e Redis reais, Mosquitto e, depois, o firmware.

## Consequences
Fica mais fácil mudar o backend com segurança (1154 execuções no backend e 149 no app, em poucos segundos) e provar cada trava. Fica mais difícil porque uma suíte verde não prova a integração real: o roteiro manual e os testes integrados com o vaso real continuam obrigatórios.

---

# ADR-029 — Configuração de Wi-Fi por Bluetooth (BLE), sem botão físico

## Status
Aceita — substitui a ADR-022; a ponte UART foi adiada (ADR-037)

## Context
A ADR-022 previa um portal de configuração aberto pelo próprio ESP e um botão físico para apagar a rede salva. A case do vaso não terá botão, e o aplicativo já existe como ponto de contato com o usuário. Um portal exige trocar a rede do celular e digitar a senha em uma página do navegador, o que atrapalha a experiência.

## Decision
O ESP32-WROOM anuncia o serviço BLE **`GreenSync_BLE`** quando **não há rede salva** ou depois de **4 falhas seguidas** de conexão. O app envia `ssid,senha` em uma característica GATT e recebe notificações do andamento (`conectando`, `ok` ou `erro:senha`, `erro:rede`, `erro:timeout`). As credenciais só são gravadas na memória (NVS) **depois** de uma conexão bem-sucedida, então uma senha errada nunca apaga a rede que já funcionava. Não há botão físico: o BLE reabre sozinho quando a rede falha. O S3 recebe a rede pelo próprio BLE (ADR-037); uma ponte UART entre os dois ESPs fica para uma atualização futura.

## Consequences
Fica mais fácil trocar de rede sem regravar o firmware, sem botão e sem sair do app. Fica mais difícil porque a senha trafega **sem criptografia** pelo BLE (aceito, pelo alcance curto e pela janela curta de configuração; o pareamento com PIN é uma melhoria possível), o app precisa das permissões de Bluetooth do Android, e o BLE só abre em situação de falha: trocar de rede com a antiga ainda funcionando exige apagar a rede salva por outro meio ou esperar as falhas.

---

# ADR-030 — Atualização de firmware pela rede (OTA) com GitHub Releases e rollback

## Status
Aceita

## Context
Com o vaso montado na case, gravar o firmware por USB a cada mudança é inviável. Uma atualização ruim, no entanto, não pode deixar o vaso sem funcionar nem permitir que alguém envie um binário qualquer.

## Decision
- O binário de cada versão é publicado em um *release* do GitHub (tag `firmware-{alvo}-vX.Y.Z`), e uma GitHub Action registra a versão, a URL e o **SHA-256** no backend (`PUT /firmware/{alvo}`, protegido por `X-Admin-Key`), no documento `firmware/{alvo}` do Firestore (com `anterior` e `bloqueadas`).
- O backend manda o comando `atualizar` por MQTT (rota `/dispositivos/{id}/atualizar`, ou automaticamente com `OTA_AUTO`, que só **sobe** de versão pela regra semver e tenta no máximo 2 vezes por versão). Versão, URL e hash vêm sempre do registro, nunca do app.
- O vaso só baixa por **HTTPS** de `github.com`, calcula o SHA-256 enquanto grava, recusa a atualização com a **bomba ligada** e grava na partição inativa (dois slots de OTA).
- O firmware novo precisa se **confirmar** (conectar ao MQTT); se não o fizer em 5 minutos, ou reiniciar mais de 3 vezes sem se confirmar, o vaso volta sozinho à versão anterior (*rollback*).
- O progresso volta em `greensync/{deviceId}/ota` (`baixando`, `aplicando`, `ok`, `falhou`, `revertido`). A rota `/reverter` (administração) e `/firmware/{alvo}/retirar` desfazem uma versão ruim e a bloqueiam.

## Consequences
Fica mais fácil corrigir e evoluir o firmware sem abrir a case, com proteção contra binário corrompido (hash), origem indevida (host permitido) e atualização que não funciona (rollback). Fica mais difícil porque há um fluxo de publicação a seguir (a versão do registro precisa ser igual à `FW_VERSION` compilada no mesmo `.bin`), a tabela de partições com dois slots reduz o espaço livre, a validação do certificado do download ainda depende da CA configurada no firmware (`OTA_TLS_INSEGURO`), e o OTA do S3 fica para uma atualização futura.

---

# ADR-031 — Rega somente por comando; sem irrigação automática no firmware

## Status
Aceita — revisa o item 5 da ADR-021 e o REQ-FUNC-002

## Context
A irrigação automática por umidade no firmware convivia mal com a rega por voz e por agenda (era preciso definir qual vence), dependia de uma calibração difícil do YL-69 (sensor resistivo, que corrói e deriva) e podia regar sem ninguém ter pedido. O objetivo do produto passou a ser agendar e mandar regar na hora, com o backend como único ponto de decisão.

## Decision
O firmware **não decide regar sozinho**. A bomba só liga com um comando `regar` validado pelo backend (botão do app, pedido por voz ou agenda). O firmware mantém as defesas próprias: tempo máximo de bomba ligada (15 s), `id` repetido ignorado e recusa de atualização com a bomba ligada. O backend aplica as regras da ADR-025 (intervalo mínimo, duração máxima, vaso online, solo não encharcado). Na demonstração, o intervalo mínimo é de 30 s (`REGA_INTERVALO_MIN_S=30`).

## Consequences
Fica mais fácil raciocinar sobre a atuação: há um único caminho até a bomba, sem conflito de precedência, e uma deriva do sensor não causa rega. Fica mais difícil porque a planta deixa de ser regada se o backend, o broker ou a rede estiverem fora do ar (a premissa de "não depender da nuvem" da ADR-021 deixa de valer), e o usuário precisa agendar ou pedir as regas. Uma regra local com histerese pode voltar no futuro, depois de calibrar o sensor no solo real.

---

# ADR-032 — Palavra de ativação detectada no próprio ESP32-S3 ("Hi ESP")

## Status
Aceita — implementada e testada no S3

## Context
A palavra de ativação no backend (`WAKE_WORD_ATIVA`, ex.: "GreenSync") exige enviar toda fala detectada ao Gemini para descobrir se havia a palavra, o que gasta cota, aumenta a latência e leva à nuvem áudios que não eram para o assistente.

## Decision
O S3 detecta a palavra de ativação **localmente**, com o ESP-SR (WakeNet), usando a frase **"Hi ESP"**. Só depois da detecção ele captura a pergunta e a envia ao backend (`POST /audio`). A opção do backend continua disponível, desligada por padrão, como camada extra.

## Consequences
Fica mais fácil proteger a privacidade e a cota do Gemini, porque o áudio só sai do vaso depois da palavra. Fica mais difícil porque a frase é fixa e em inglês (pode haver dificuldade com sotaque), o modelo exige **PSRAM** (a placa tem 8 MB) e uma partição própria para o modelo, e a detecção compete com o áudio e o Wi-Fi pelos recursos do S3. A palavra de ativação foi acrescentada ao firmware do S3 e testada; o botão BOOT, usado nos primeiros testes, continua disponível como alternativa.

---

# ADR-033 — Fases do projeto: V1 é o vaso do WROOM, V2 é a voz do S3; sem GPRS

## Status
Aceita — revisa as ADR-011 e ADR-018

## Context
A divisão original previa o assistente de voz na V1 e a conectividade celular (GPRS) na V2. Na prática, o vaso com sensores, bomba, MQTT, app, BLE e OTA ficou completo no ESP32-WROOM, e o ESP32-S3 (voz e display) é uma frente à parte, com hardware próprio a montar e testar. A conectividade GPRS saiu do escopo.

## Decision
A **V1** é o vaso do ESP32-WROOM: sensores, bomba por comando, sincronização de dados, app, configuração de Wi-Fi por BLE e OTA. A **V2** é o ESP32-S3: voz (microfone, alto-falante, palavra de ativação "Hi ESP") e display, usando o assistente que o backend já oferece. O projeto não terá conectividade GPRS: o vaso depende de Wi-Fi.

## Consequences
Fica mais fácil entregar e demonstrar a V1 sozinha, sem depender do hardware de voz, e o backend de voz já está pronto para a V2. Fica mais difícil usar o vaso onde não há Wi-Fi, o que passa a ser uma limitação conhecida (o hotspot do celular serve de alternativa).

---

# ADR-034 — Login de usuários com Firebase Authentication e token verificado no backend

## Status
Aceita

## Context
Até aqui o app e as rotas dependiam de uma chave de API compartilhada: quem a tivesse podia consultar e regar qualquer vaso, e o app não distinguia um usuário de outro. Com mais de um usuário e mais de um vaso, cada pessoa precisa ver e comandar só o que é seu.

## Decision
- O app autentica o usuário com **Firebase Authentication** (e-mail e senha) e envia `Authorization: Bearer <ID token>` nas chamadas ao backend. O app não leva chave de API: só a URL do backend, definida no build.
- O backend verifica o token com o SDK Admin (`verify_id_token`, em uma thread, com prazo de 10 s). Token ausente, inválido ou expirado dá **401**; se o backend não conseguir verificar, dá **503**.
- O `/audio` continua com `X-API-Key`, porque o S3 não faz login. As rotas de administração (`/reverter` e `/firmware/{alvo}`) continuam com `X-Admin-Key`.
- A variável `AUTH_LEGADO_API_KEY` (padrão `false`) faz as rotas do app aceitarem também a `X-API-Key`, só durante a transição. Um token inválido nunca cai para a chave. Ela fica ligada no Render durante a transição e será desligada ao fim da transição.
- O limite de perguntas do `/perguntar` passa a ser por usuário (uid).

## Consequences
Fica mais fácil saber quem chama cada rota e retirar a chave de dentro do app. Fica mais difícil porque o sistema passa a depender do Firebase Authentication; a revogação do token não é conferida a cada chamada (um token revogado vale até expirar); o e-mail não precisa estar verificado; e a chave do S3 continua capaz de consultar e regar qualquer vaso pelo `/audio`. A chave será trocada depois da apresentação (só o S3 a usa).

---

# ADR-035 — Dono do vaso e vínculo por código da etiqueta

## Status
Aceita

## Context
Saber quem é o usuário não basta: é preciso decidir de quem é cada vaso, e como uma conta passa a ser dona dele sem que qualquer pessoa consiga "pegar" um vaso alheio. Um usuário pode ter vários vasos.

## Decision
- Cada documento `devices/{id}` tem o campo `ownerUid`. As rotas de rega, atualização e pergunta exigem que o usuário seja o dono: **404** se o vaso não existe, **403** se é de outro usuário ou não tem dono, **502** se o backend não conseguir consultar o dono.
- Cada vaso tem um **código de 8 caracteres na etiqueta** (sem `0`, `O`, `1`, `I` e `L`; aceita minúsculas, espaço e hífen na digitação). O backend guarda só o HMAC do código (com `CODIGO_PEPPER`) em `provisionamento/{deviceId}` (`codigo_hash`, `vinculado`). O código é gerado pelo administrador, dentro do Docker, com `python -m scripts.criar_provisionamento <deviceId>`, e aparece uma só vez; `--redefinir` desvincula o vaso (o histórico fica).
- `POST /dispositivos/vincular` usa transação e comparação em tempo constante. Código errado recebe sempre a mesma resposta genérica (**404**); vaso que já é da própria conta dá **409**. As tentativas têm limite no Redis (5 por usuário e 20 por IP a cada 300 s); se o Redis estiver fora ou o pepper vazio, o vínculo é recusado (**503**). No Render, `PROXIES_CONFIAVEIS=1` faz o backend ler o IP real.

## Consequences
Fica mais fácil provar a posse (quem tem a etiqueta física vincula) e proteger os códigos (um vazamento do banco não os revela). Fica mais difícil porque perder a etiqueta exige gerar outro código com `--redefinir`, o vínculo depende do Redis e do pepper configurados, e quem vê o código da etiqueta consegue vincular o vaso.

---

# ADR-036 — Regras do Firestore: o app só lê o que é do usuário

## Status
Aceita

## Context
O Firestore opera em modo produção, que nega todo acesso de clientes. O app precisa ler os dados dos vasos em tempo real, mas cada usuário só pode ver os seus.

## Decision
As regras (`backend/firestore.rules`) liberam ao app apenas:
- a leitura do documento `devices/{id}` quando `ownerUid` é o uid do usuário (a `leitura_atual` é um campo desse documento);
- a leitura de `historico` e de `agendamentos`, pelo dono do documento pai;
- a leitura do próprio documento em `users/{uid}`;
- uma única escrita: o agendamento passar de `pendente` para `cancelada`, alterando só o campo `status`.

`provisionamento` e `firmware` ficam fechados ao app. O backend usa o SDK Admin e ignora as regras. O app lista os vasos com `where('ownerUid', isEqualTo: uid)`.

## Consequences
Fica mais fácil garantir que um usuário não vê o vaso de outro e que ninguém lê os códigos de vínculo, mantendo a leitura em tempo real direto do Firestore. Fica mais difícil porque as regras e as consultas do app precisam andar juntas (uma consulta sem o filtro `ownerUid` é negada) e uma mudança no esquema do Firestore exige rever as regras.

---

# ADR-037 — ESP32-S3 com BLE próprio; sem ponte UART nesta entrega

## Status
Aceita — ajusta a ADR-029

## Context
A ADR-029 previa que o S3 receberia a rede Wi-Fi do WROOM por uma ponte UART. A ponte exigia fios entre as duas placas e código nos dois firmwares, e o S3 já podia ser montado e testado sozinho.

## Decision
Cada ESP tem o **próprio BLE**, e o app configura a rede de cada um separadamente. Não há ligação UART entre o WROOM e o S3. A ponte UART e o OTA do S3 ficam para uma **atualização futura**.

## Consequences
Fica mais fácil testar e atualizar cada firmware de forma independente, sem fios entre as placas. Fica mais difícil porque a rede precisa ser configurada uma vez em cada ESP, e o firmware do S3 continua sendo gravado por cabo USB até o OTA dele existir.

---

# ADR-038 — Avisos de conexão BLE no app

## Status
Aceita — complementa a ADR-029

## Context
Na configuração de Wi-Fi por BLE, o usuário não sabia se o app tinha conectado ao vaso nem o que tinha acontecido com a rede que enviou.

## Decision
O app mostra o estado da conexão BLE (procurando, conectando, conectado, erro) e traduz as notificações do vaso (`conectando`, `ok`, `erro:senha`, `erro:rede`, `erro:timeout`) em mensagens em português. A lógica fica separada do Bluetooth real (estado, transporte e controlador), o que permite testar o fluxo com fakes.

## Consequences
Fica mais fácil o usuário saber em que ponto da configuração está e corrigir a senha ou a rede. Fica mais difícil porque o app depende das permissões de Bluetooth do Android, e o Bluetooth real só se testa em aparelho.