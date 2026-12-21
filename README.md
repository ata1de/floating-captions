# Floating Captions para macOS

## Teste local no Mac com Apple Silicon e macOS 26

Abra **Floating Captions.app** e clique em **Iniciar** ou use ⌥⇧L. Aceite o download dos idiomas e o reconhecimento de fala. Se a autorização permanente de captura não estiver disponível, escolha a tela ou o aplicativo no seletor do macOS. A escolha pode ser solicitada novamente ao retomar. Para o YouTube, selecione o navegador. Caso o macOS peça para reiniciar o app, encerre pelo menu de legendas e abra novamente. Se a solicitação de idiomas não aparecer, baixe inglês e português em Ajustes do Sistema → Geral → Idioma e Região → Idiomas de Tradução.

Reproduza um vídeo em inglês. Para um teste sem reunião, execute no Terminal `say -v Samantha "Can you see my screen? We need to move the meeting to Friday."`. A captura inclui o áudio dos aplicativos do Mac, com microfone opcional. O app salva o texto localmente, sem arquivos de áudio ou vídeo. Parar encerra a sessão e preserva a conversa no histórico. O X encerra o app.

Arraste pelo texto ou pelo ícone de quatro setas no canto superior esquerdo. O painel guarda a posição ao soltar. Redimensione nas bordas. Passe o mouse para ajustar opacidade e fonte. Use a mira para voltar ao alto da tela. A geometria salva é compartilhada entre monitores.

Compile com `./build.sh` nas ferramentas de linha de comando do Xcode 26. A assinatura é local. Recompilar pode exigir nova autorização. Para verificar idiomas, use `swiftc -parse-as-library check.swift -o .build/check && .build/check` após compilar.

## Plano original e metas de validação

O atalho configurável ⌥⇧L inicia ou encerra as legendas sem tirar o foco da chamada. A primeira versão prioriza áudio do Mac em inglês e tradução para português brasileiro.

## Experiência

Abrir no alto, centralizado logo abaixo da câmera. Arrastar pelo corpo em qualquer direção, inclusive sobre o rosto na chamada. Redimensionar pelas bordas e cantos, com largura e altura independentes. Salvar posição, dimensões e opacidade por monitor. Ao desconectar uma tela, recuperar o painel na área visível. Incluir ação para recentralizar perto da câmera.

Fundo grafite com 45% de opacidade inicial, ajustável no painel. Evitar desfoque forte para preservar o rosto. Texto opaco com sombra para contraste. Raio de 22 pt e largura inicial de 540 pt. Original em 16 pt e português em 22 pt. Ajustar fonte separadamente, recalcular quebras e limitar o tamanho mínimo para manter ambos os idiomas legíveis. Ocultar controles quando o ponteiro sair. Oferecer fundo opaco com Reduzir Transparência.

Mostrar até duas linhas por idioma. Dividir fala longa em trechos de sentido completo. Atualizar só o final provisório da fala. Cada trecho tem identificador e revisão. Trocar o par de legendas junto, descartar traduções atrasadas e sinalizar quando a tradução estiver pendente. Manter a última frase por quatro segundos de silêncio. Parar encerra a captura e salva a hora de término.

## Ordem de implementação

1. Validar o maior risco com áudio conhecido. Testar captura de áudio de um app via ScreenCaptureKit, reconhecimento incremental com Speech e tradução local com Translation. Conferir disponibilidade de idiomas, variantes de português e modelos no Mac antes de prometer PT-BR. Se indisponíveis, explicar como habilitar os recursos e evitar envio automático à nuvem.
2. Criar o painel com SwiftUI e NSPanel sem ativação. Testar foco, atalho, tela cheia, múltiplos monitores e contraste sobre slides e vídeos.
3. Integrar o fluxo. Indicar fonte, silêncio, pausa, permissão negada e falha de tradução. Manter o original disponível se a tradução falhar. Persistir texto em SQLite sem gravar áudio.
4. Medir em chamada e vídeo com fones, sotaques e fala contínua. Registrar mediana e percentil 95 sem armazenar conteúdo. Metas iniciais de mediana de até 1 s da primeira palavra audível ao original parcial e até 2 s do fim do trecho à tradução. Conferir manualmente números, negações e trocas de falante. Verificar que pausar corta o áudio e que nenhum par fica desalinhado.

Depois de validar inglês, adicionar seleção de outros idiomas, detecção automática e microfone opcional para conversas presenciais.

## Referências de interação

- [ChatGPT para Mac](https://help.openai.com/en/articles/9703738-chatgpt-macos-app-release-notes) — janela sempre à frente.
- [Wispr Flow](https://docs.wisprflow.ai/articles/1790396454-move-and-dock-the-flow-bar-on-desktop) — indicador móvel de atividade.
- [Live Captions](https://support.apple.com/en-gb/guide/mac-help/mchldd11f4fd/mac) — controle da fonte de áudio e pausa.

## Tradução opcional

Ative ou desative **Traduzir ao vivo** no histórico ou clique em **PT** (tradução ligada) ou **EN** (somente original) no painel. A opção fica salva para a próxima sessão. Ao trocar de modo, o app inicia outro trecho de reconhecimento na mesma sessão. Em inglês, o app não prepara o tradutor. As traduções já recebidas permanecem salvas.

## Histórico da conversa

Abra pelo ícone dos dois balões ou pelo menu de legendas. Antes de iniciar, ative **Minha voz** e clique em **Iniciar**. A autorização de microfone é independente da permissão de áudio do sistema. Os dois canais esperam inglês e oferecem tradução opcional para português. O microfone pode ouvir você mesmo se estiver no mudo no aplicativo da chamada. Use fones para evitar que o som dos alto-falantes seja transcrito duas vezes.

À direita, **Você** representa o microfone. À esquerda, **Áudio do Mac** inclui qualquer som reproduzido por outros apps e agrupa todos os participantes remotos. Só o áudio do Mac aparece na legenda flutuante. Role para ler e clique em **Ir ao fim** para acompanhar novamente. Cada clique em **Iniciar** cria uma sessão, mesmo antes da primeira fala. **Parar** registra seu término. Ao reabrir, o app mostra o último histórico sem retomar a captura. Use a barra lateral para consultar conversas anteriores e a busca para filtrar falas em inglês ou português na sessão aberta. A lixeira pede confirmação.

## Armazenamento e fluxo

O arquivo local `~/Library/Application Support/Floating Captions/History.sqlite` contém sessões e mensagens. Não há criptografia adicional do aplicativo nem expiração automática. Não compartilhe o arquivo se houver conversas confidenciais. A versão antiga mantinha os dados só na memória, sem arquivo para importar.

1. Speech envia hipóteses cumulativas independentes para microfone e sistema. Uma revisão altera os blocos daquela fonte. O fim do reconhecimento encerra os blocos ativos. Enquanto faltam tempos do áudio, a ordem é aproximada pela chegada.
2. Pausas acima de 850 ms, pontuação e o limite de 14 palavras delimitam os blocos. A ordem visual usa o início de cada bloco. Traduções tardias só entram no histórico se o original ainda coincidir. Parar ou desligar a tradução descarta pendências, sem traduzir o histórico retroativamente.
3. A fila serial grava as linhas modificadas numa transação SQLite em modo WAL. O encerramento normal aguarda as gravações. A interface usa uma lista de carregamento progressivo. Consultar outra sessão não desvia a gravação da conversa atual.

Referências de comportamento, sem integração com esses serviços, incluem [Granola](https://docs.granola.ai/help-center/taking-notes/transcription), [Wispr Flow](https://docs.wisprflow.ai/articles/5096240724-navigating-the-wispr-flow-app-desktop-ios-and-android) e [Deepgram](https://developers.deepgram.com/docs/understand-endpointing-interim-results/).

## Testes

Execute `swiftc -module-cache-path .build/modules Archive.swift Tests/ArchiveTests.swift -o .build/archive-tests && .build/archive-tests` e `"Floating Captions.app/Contents/MacOS/Captions" --smoke-test`. O segundo teste abre janelas temporárias e usa banco em memória.

## Segurança do repositório

O aplicativo não precisa de chaves de API nem lê arquivos de ambiente. Reserve `.env` para configurações locais futuras. Mantenha `.env.example` sem valores privados. Não publique bancos de dados, exportações de conversas, áudio, credenciais, certificados ou relatórios de diagnóstico. Antes de enviar alterações, confira `git diff --cached` e `git status --short`.
