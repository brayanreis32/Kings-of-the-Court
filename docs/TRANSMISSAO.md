# Transmissão ao vivo (OBS + YouTube)

Como funciona: a **câmera** entra no **OBS**; o **grafismo** (placar, patrocinadores, enquete) entra no OBS como um link; o **OBS** manda tudo junto para o **YouTube**. Quem opera usa **Painel → Transmissão ao vivo**, em outro computador ou no celular.

## 1. Colocar no ar (uma vez)

1. Junte esta versão na `main`.
2. GitHub → **Actions → Deploy Supabase backend → Run workflow**. Ele cria as tabelas, publica a função do YouTube e atualiza o site. Sem este passo o painel da transmissão não abre.

## 2. Ligar no OBS

1. Painel → **Transmissão ao vivo → Conectar → Copiar**.
2. No OBS, em **Fontes**, clique em **+ → Navegador**. Cole o link, **largura 1920, altura 1080**.
3. Deixe **desmarcado** "Desligar a fonte quando não estiver visível".
4. Na lista de fontes, deixe o navegador **acima** da câmera.
5. No YouTube Studio, crie a transmissão e copie a **chave de transmissão**.
6. No OBS: **Configurações → Transmissão → YouTube**, cole a chave. Em **Vídeo**, use 1920 × 1080. Depois, **Iniciar transmissão**.
7. Copie o link da live e cole em **Conectar → Live do YouTube**.

No vMix: **Add Input → Web Browser**, mesmo link, 1920 × 1080, em um Overlay.

O link do grafismo funciona como senha. Se vazar, use **Trocar o link** e cole o novo no OBS.

### Tela em L com o jogo encolhido

A tela em L cobre a direita e a base da imagem. Para o jogo encolher em vez de ficar coberto, duplique a cena no OBS, coloque a câmera na posição 0, 0 com tamanho **1520 × 855** e troque para essa cena quando soltar o L.

## 3. Chat do YouTube na tela (opcional)

Sem a chave, o chat aparece no painel só para leitura e o comentário pode ser digitado à mão.

1. console.cloud.google.com → crie um projeto.
2. **APIs e serviços → Biblioteca → YouTube Data API v3 → Ativar**.
3. **Credenciais → Criar credenciais → Chave de API**. Restrinja a chave à YouTube Data API v3.
4. GitHub → **Settings → Secrets and variables → Actions → New repository secret**: nome `YOUTUBE_API_KEY`, valor a chave.
5. Rode de novo **Deploy Supabase backend**.
6. Com a live no ar: painel → **Chat → Ligar o chat do YouTube**, em **um** aparelho só. A cota gratuita é diária.

## 4. No dia do jogo

| Momento | O que apertar |
|---|---|
| Antes | Jogo → escolher o jogo. Telas → contagem de 10 min |
| Bola rolando | Jogo → **Começar 1º tempo** |
| Gol, cartão, troca | Botões embaixo da prévia; errou, **Desfazer último lance** |
| Falar de um patrocinador | Patrocinadores → Tela cheia, Tela em L ou Barra. O texto do narrador aparece no painel |
| Intervalo | Jogo → **Intervalo**: placar e patrocinadores em rodízio |
| Volta | Jogo → **Começar 2º tempo** |
| Craque do jogo | Enquete → Nova enquete → Craque do jogo → Abrir votação → Tela cheia |
| Fim | Jogo → **Fim de jogo** e confirmar o resultado na súmula |

Faça um **teste completo com a live como "Não listada"** antes do primeiro jogo real.

## Se algo der errado

- **Fundo preto no OBS:** a fonte precisa ser *Navegador*, não captura de janela.
- **Grafismo parado:** botão direito na fonte → Atualizar. Ele volta como estava.
- **Internet caiu:** o placar fica na tela, o relógio continua e tudo se acerta quando ela voltar.
