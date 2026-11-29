# GreenSync Mobile App

Aplicativo móvel desenvolvido em Flutter para o ecossistema GreenSync. Permite o monitoramento em tempo real dos dados do vaso, o pedido de rega e a configuração da rede Wi-Fi do ESP32 via Bluetooth Low Energy (BLE).

## 🛠️ Tecnologias Utilizadas
- **Framework:** Flutter / Dart
- **Banco de Dados:** Firebase Firestore (leitura atual e histórico, em tempo real)
- **Comunicação de Hardware:** FlutterBluePlus (BLE)
- **Gráficos:** fl_chart

## ✨ Funcionalidades
- **Login:** conta com e-mail e senha (Firebase Authentication).
- **Meus vasos:** cada usuário vê só os próprios vasos e adiciona um novo pelo id e pelo código.
- **Painel em tempo real:** temperatura do ar, umidade do ar, umidade do solo, pH e estado da bomba, atualizados por listeners do Firestore, sem recarregar a tela.
- **Status do vaso:** indica online, offline ou dados desatualizados, para o usuário não confundir um dado antigo com um dado atual.
- **Histórico em gráficos:** evolução das leituras dos sensores ao longo do tempo.
- **Provisionamento BLE:** envio das credenciais Wi-Fi para o ESP32 e acompanhamento do resultado da conexão.

## 📶 Configuração de Wi-Fi por BLE

O vaso aparece como **`GreenSync_BLE`** quando não tem rede salva ou depois de falhas seguidas de conexão.

| Item | Valor |
|---|---|
| Serviço | `4fafc201-1fb5-459e-8fcc-c5c9c331914b` |
| Característica | `beb5483e-36e1-4688-b7f5-ea07361b26a8` (escrita e notificação) |
| Escrita | `ssid,senha` |
| Notificações | `conectando`, `ok` ou `erro:senha`, `erro:rede`, `erro:timeout` |

Passo a passo no app:
1. Abra o painel do vaso, informe a rede (2,4 GHz) e a senha.
2. Toque em **Enviar para o vaso**. O app pede as permissões de Bluetooth (e de localização, em versões antigas do Android), procura o `GreenSync_BLE` por até 15 s, conecta, envia e espera a resposta por até 45 s.
3. O vaso só salva a rede depois de conectar com sucesso; com a senha errada, ele avisa `erro:senha` e mantém a rede anterior.

A tela mostra cada etapa (procurando, encontrado, conectando, **conectado**, enviando, resposta e desconectado) e avisa na hora ao conectar e se a conexão cair. Nas falhas há **Tentar de novo** e, conforme o caso, **Ligar Bluetooth** ou **Abrir configurações**. Qualquer texto do vaso fora da lista acima aparece como **Resposta inesperada do vaso**, do jeito que chegou.

No código: `lib/ble_transporte.dart` (Bluetooth), `lib/ble_controlador.dart` (fluxo), `lib/ble_estado.dart` (estado por aparelho; um novo ESP entra como outro `PerfilBle`) e `lib/ble_wifi_card.dart` (tela).

> **Segurança:** a senha trafega sem criptografia pelo BLE, e a conexão é curta e feita ao lado do vaso. O pareamento com PIN fica como melhoria futura.

## 🚀 Como Executar o Projeto Localmente
1. Tenha o Flutter SDK instalado (compatível com Android SDK 37+).
2. Na pasta do app, instale as dependências: `flutter pub get`
3. Configure o Firebase localmente: `dart pub global run flutterfire_cli:flutterfire configure`
4. No Console do Firebase, ative **Authentication → Sign-in method → E-mail/senha**.
5. Execute, informando o endereço do backend:

```bash
flutter run --dart-define=API_URL=https://greensync-bbyy.onrender.com
flutter build apk --release --dart-define=API_URL=https://greensync-bbyy.onrender.com
```

- `API_URL` é o **único** `--dart-define`. Se estiver vazia, a rega e o cadastro de vaso mostram "Backend não configurado" e não chamam nada.
- HTTP sem TLS só funciona em **debug** (`android/app/src/debug/AndroidManifest.xml`). Para release, use um backend com HTTPS.

## 👤 Login e vasos

1. Crie uma conta (e-mail e senha) ou entre.
2. Em **Meus vasos**, toque em **Adicionar vaso** e informe o id (ex.: `vaso-01`) e o código do vaso (ex.: `ABCD-2345`; minúsculas, espaços e hífen são aceitos). Quem gera o código é o administrador, no backend.
3. Toque no vaso para abrir o painel.

A lista usa `devices` filtrado por `ownerUid`: sem esse filtro, as regras do Firestore negam a consulta. O botão de sair fica no topo da lista.

## 🔌 Backend e Firestore

- O app chama só `POST /dispositivos/vincular` e `POST /dispositivos/{id}/regar`, com `Authorization: Bearer <ID token do Firebase>` (um único ponto: `lib/api.dart`). **Não há chave compartilhada** no app, nem chave de administrador.
- Num 401, o app renova o token uma vez e repete; se continuar 401, volta ao login. Um 503 é temporário: só pede para tentar de novo.
- Do Firestore o app **só lê** (vaso, histórico e estado do OTA); não grava nada.
- **O app não atualiza firmware.** Quando sai uma versão nova, o backend atualiza os vasos sozinho. A tela **Versão do Firmware** só mostra a versão instalada de cada placa (`fw`, `fw_s3`) e o andamento (`devices/{id}.ota.estado`): "Atualizando o vaso...", "Vaso atualizado (versão X)", "A atualização falhou, o vaso continua na versão anterior" e "Vaso voltou para a versão anterior". Atualização parada há mais de 10 minutos deixa de mostrar "Atualizando".
- Cancelar regas agendadas pelo app ainda não existe.

### Testes

```bash
flutter test
```

Os testes em `test/` rodam sem Firebase, rede nem Bluetooth: mensagens, cliente do backend (com `MockClient` e token falso), login e vínculo, status do vaso, estado do OTA, validação do Wi-Fi e o fluxo e a tela do BLE (com o Bluetooth falso de `test/ble_falso.dart`).
