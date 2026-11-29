# iPhone Biblioteca

App para Windows que lê o iPhone **pelo cabo USB** e mostra fotos, vídeos e arquivos de um jeito organizado, em vez das pastas confusas (`202611_a`, `100APPLE`…) que o Explorador de Arquivos mostra. Escolha o que quer e copie para o PC com barra de progresso.

## O que faz

- **Vídeos e Fotos por data**: miniaturas agrupadas por dia, como o app Fotos. Live Photos ficam fora da aba Vídeos.
- **Pastas do iPhone**: mostra como o Windows divide o aparelho, para você entender onde cada coisa está.
- **Arquivos**: acessa as pastas dos apps que aparecem em *No meu iPhone* no app Arquivos — por exemplo **Blackmagic Cam** (Media, LUT, Presets).
- **Identificação do aparelho**: selo verde com modelo e nome (ex.: *iPhone 15 de Fulano*); clicando, mostra iOS, armazenamento e nº de série.
- **Pré-visualização em alta qualidade**: vídeo original (até 4K HEVC) e fotos em alta (HEIC incluso), com ← → para navegar e espaço para tocar/pausar.
- **Botão direito**: Pré-visualizar · Exportar · Exportar para… (qualquer pasta do PC) · Mover para o PC (copia, confere e só então apaga do iPhone) · Mover para pasta no iPhone (aba Arquivos) · Nova pasta · Mostrar no Explorador · Apagar do iPhone (com confirmação).
- **Cópia segura**: mantém a data original, organiza por mês/dia, confere o tamanho de cada arquivo e pula o que já está no PC (selo *no PC*).

Aplicativo próprio (`iPhoneBiblioteca.exe`, com ícone próprio na barra de tarefas — sem navegador e sem console), com botões de janela no estilo Apple, modo escuro e visual minimalista. Abre em menos de 1 segundo. **Funciona 100% offline** — a internet só é usada uma vez, na instalação.

## Instalar

1. Baixe **`iPhoneBiblioteca-Setup.exe`** da [última release](../../releases/latest).
2. Dê dois cliques e clique em **Instalar**. A janela mostra o progresso de cada etapa; no fim, **Abrir o iPhone Biblioteca**.

> Como o instalador não tem assinatura digital paga, o Windows pode mostrar *"O Windows protegeu o computador"*. Clique em **Mais informações → Executar assim mesmo**.

O instalador cuida de tudo, pula o que já estiver instalado e serve também para **atualizar**:

| Dependência | Para quê | Como é instalada |
| --- | --- | --- |
| Python 3 | componente que fala com o iPhone | `winget` (Python.Python.3.13, só para o usuário) |
| Dispositivos Apple | driver e serviço oficial da Apple | Microsoft Store via `winget` |
| [pymobiledevice3](https://github.com/doronz88/pymobiledevice3) | nome/modelo e arquivos dos apps | `pip`, num ambiente próprio em `%LOCALAPPDATA%\iPhoneBiblioteca` |
| WebView2 (runtime + SDK) | janela do app | já vem no Windows 11; SDK oficial da Microsoft baixado do NuGet |

Ao final, monta o aplicativo `iPhoneBiblioteca.exe`, cria o atalho **iPhone Biblioteca** na Área de Trabalho e no Menu Iniciar e registra o app em **Configurações › Aplicativos** (de onde dá para desinstalar). Se alguma dependência sumir depois, o app a reinstala sozinho ao abrir.

**Desinstalar:** Configurações › Aplicativos › iPhone Biblioteca › Desinstalar. Remove o app, os atalhos e os dados internos; os vídeos copiados para o PC ficam. Python e Dispositivos Apple continuam instalados (outros programas podem usar).

## Usar

1. Conecte o iPhone pelo cabo e desbloqueie.
2. Se aparecer **Confiar neste computador?**, toque em **Confiar**.
3. Abra o atalho **iPhone Biblioteca**.

Os arquivos vão para `Vídeos\iPhone` (dá para trocar em **Alterar**). Fechar a janela fecha o app — as cópias em andamento terminam antes.

Atalhos: clique seleciona · Shift+clique seleciona um intervalo · Ctrl+A seleciona tudo · duplo clique ou **Espaço** pré-visualiza · botão direito abre as opções.

> **Apagar do iPhone é definitivo** pelo app. Ao *mover*, o app só apaga depois de conferir que a cópia no PC chegou inteira.

## Tela inicial

O app abre no **Início**, com as pastas fixadas (por padrão: Vídeos, Fotos e a pasta do PC onde os arquivos são salvos). Fixe qualquer pasta pelo **botão direito → Fixar na tela inicial** — pastas dos apps (ex.: *Blackmagic Cam › LUT*), pastas do iPhone ou pastas do PC. Botão direito num cartão: abrir, renomear, mudar de posição ou desafixar.

## Atualizações automáticas

Ao abrir, o app procura (em segundo plano) a release mais nova deste repositório. Se houver, baixa o instalador, confere o SHA-256 informado pelo GitHub e mostra o selo **Atualização X**: clique para atualizar na hora (o app fecha, instala e abre de novo) ou deixe — ela é instalada sozinha quando você fechar o app. Sem internet, nada acontece.

### Lançar uma versão nova

1. Faça as mudanças na `main`.
2. No GitHub: **Releases → Draft a new release**, crie a tag no formato **`v1.4.0`** e clique em **Publish release** (ou `gh release create v1.4.0 --title "…" --notes "…"`).
3. O robô (`.github/workflows/release.yml`) gera o `iPhoneBiblioteca-Setup.exe` com essa versão e anexa à release em ~1 minuto. Sem o robô: ponha a versão no `versao.txt`, rode `.\build.ps1` e anexe `dist\iPhoneBiblioteca-Setup.exe` à release.
4. Pronto: os apps instalados se atualizam na próxima vez que abrirem.

## Limitações

- **Downloads do Safari** e **iCloud Drive** não ficam acessíveis pelo cabo — o iOS não libera essas pastas para nenhum programa. Atalho: no app Arquivos, toque e segure no arquivo → **Mover** → *No meu iPhone › Blackmagic Cam*; ele passa a aparecer no app.
- Só aparecem fotos e vídeos guardados no aparelho. Com *Otimizar armazenamento* do iCloud ativo, os originais ficam na nuvem.
- Vídeos HEVC (`.MOV`) precisam da extensão HEVC do Windows para tocar no player padrão.

## Como funciona

| Arquivo | Papel |
| --- | --- |
| `iPhoneBiblioteca.ps1` | servidor local (só `localhost`) que lê a galeria pelo driver do Windows (Shell/MTP) e serve a interface |
| `IphoneShell.cs` | miniaturas e cópia em streaming direto do iPhone (compilado na hora pelo PowerShell) |
| `iphone_helper.py` | nome/modelo e arquivos dos apps via serviço da Apple (pymobiledevice3) |
| `ui.html` | interface |
| `iPhoneBibliotecaApp.cs` | o aplicativo (`iPhoneBiblioteca.exe`): janela WinForms + WebView2 sem moldura, botões estilo Apple; sobe o serviço em segundo plano e o encerra ao fechar. Compilado pelo instalador com o compilador do .NET Framework que já vem no Windows |
| `app.ico` | ícone |
| `Instalar.ps1` | instala/verifica as dependências, monta o `.exe` e cria os atalhos |
| `Setup.cs` + `build.ps1` | o instalador `iPhoneBiblioteca-Setup.exe` (um arquivo só, com o app embutido, janela de progresso e desinstalador). `build.ps1` gera em `dist\` |

O serviço roda no Windows PowerShell 5.1 (já vem no Windows). Requer Windows 10 ou 11. `check.ps1` roda as checagens do projeto.
