# Kysona M600 para macOS

Port nativo (Swift + SwiftUI + IOKit) do software Windows **"KYSOAN Gaming Mouse"** (v1.0.0.4) para o
**Kysona M600** e os outros modelos do mesmo pacote (Aztec, M511, M600 V2). Segue o
[port para Linux](https://github.com/gsllucas/kysona-m600-linux): mesmo protocolo, mesmo mapa da flash, mesmos
arquivos de dados do fabricante e mesmo formato de arquivo de configuração. Não precisa de driver nem de extensão
de kernel, e não pede nenhuma permissão do macOS: o app só abre a interface de comandos do receptor (usage page
`0xFFxx`), nunca as interfaces de teclado/mouse.

[Read in English](README.md)

| Botões | DPI / Sensor |
|---|---|
| ![Botões](docs/screenshots/buttons.png) | ![DPI e sensor](docs/screenshots/performance.png) |

> Projeto não oficial, sem vínculo com a Kysona/Compx. Testado com um Kysona M600 (`3554:f57c`, firmware do
> mouse v1.15, receptor v1.11) no macOS 26. Use por sua conta e risco: o app grava na memória flash do mouse.

## Funcionalidades

Todas as funções do software Windows, como no port para Linux:

- **Botões:** clique, DPI em ciclo/+/−, rolagem, teclas de mídia, combinações de até 3 teclas, tecla de disparo,
  troca de polling rate, DPI lock, macros e desativado, com a proteção "manter ao menos um clique esquerdo".
- **Debounce:** tempo de debounce do clique.
- **DPI:** estágios de 1 a 6, de 50 a 32000, com cor por estágio.
- **Polling rate:** de 125 a 1000 Hz no receptor 1K.
- **Sensor:** LOD, modo LP/HP, motion sync, angle snapping, ripple control e peak performance.
- **Luz de DPI:** efeito, brilho e velocidade.
- **Macros:** biblioteca com gravação de teclado/mouse, atraso automático, edição, modos de ciclo e
  importação/exportação.
- **Perfis e manutenção:** perfis 1–4, modo longa distância, pareamento e restauração de fábrica.
- **Informações:** bateria e versões de firmware.
- **Configuração:** exportação e importação da configuração.
- **Idiomas:** English, 한국어, 简体中文 e Português (Brasil).

Específico do macOS: um item na barra de menus (bateria, DPI, polling rate, troca de perfil) e um item de início.
Aberto no login, o app fica só na barra de menus. A janela abre pela barra de menus ou abrindo o app de novo.

## Compilar e instalar

Requer Xcode 15+ (Swift 5.10) e macOS 14+.

```bash
git clone https://github.com/gsllucas/kysona-m600-macos.git
cd kysona-m600-macos

scripts/build-app.sh     # gera dist/Kysona M600.app (release, assinatura ad-hoc)
scripts/install.sh       # copia para /Applications, registra o item de início e abre o app
```

O início com o macOS pode ser ligado e desligado em Configurações → "Iniciar com o sistema", ou pela linha
de comando:

```bash
"/Applications/Kysona M600.app/Contents/MacOS/KysonaM600" --enable-autostart   # ou --disable-autostart
```

## Idiomas

O idioma da interface segue o idioma preferido do macOS na primeira execução e pode ser trocado em
Configurações → Idioma; a escolha fica salva. Os arquivos XML de idioma do fabricante ficam em
`Sources/KysonaCore/Resources/Language/`. Os textos que só existem nos ports ficam na seção `App`. Chaves que
faltam caem para o inglês.

## Testes

```bash
swift test                                         # protocolo, flash, DPI, catálogo, idiomas, botões, armazenamento
.build/debug/kysona-hwtest --read                  # relatório somente leitura do mouse conectado
.build/debug/kysona-hwtest --full hwtest-backups   # faz backup da flash, grava e relê cada função, restaura
.build/debug/kysona-hwtest --controller            # caminho assíncrono do app e eventos ao vivo do mouse
.build/debug/kysona-hwtest --restore hwtest-backups/<arquivo>.bin   # regrava um backup
```

O `--full` guarda o backup da flash em `hwtest-backups/`, que fica fora do git. A restauração deixa a configuração
idêntica ao backup. Bytes de slots de macro/atalho que nenhum botão usa podem manter resíduos do teste, porque o
firmware não aceita regravar bytes apagados (`0xFF`) no meio de um slot. O firmware nunca lê esses slots.

## Estrutura

```
Sources/KysonaCore/     protocolo, mapa da flash, DPI, catálogo de dispositivos, idiomas, botões, armazenamento,
                        transporte IOKit (HIDTransport), DeviceSession (operações síncronas), MouseController (assíncrono)
Sources/KysonaM600/     app SwiftUI: páginas da janela, barra de menus, item de início
Sources/kysona-hwtest/  ferramenta de teste em hardware
Tests/KysonaCoreTests/  testes unitários
```

## Licença

O código-fonte é licenciado sob MIT (veja [LICENSE](LICENSE)). Os arquivos em `Sources/KysonaCore/Resources/` vêm
do software Windows do fabricante e pertencem aos seus donos; estão incluídos apenas para interoperabilidade. Os
arquivos de idioma em inglês e português trazem textos `App_*` extras usados só pelos ports.
