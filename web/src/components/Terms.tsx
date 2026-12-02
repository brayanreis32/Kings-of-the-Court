import { Markdown } from "./ui";

export interface Terms {
  tournament: string; edition: number; version: string;
  points: { win: number; draw: number; loss: number };
  tiebreakers: string[]; knockout_tie: string; walkover: string; conduct: string;
  liability: string; payment: string; rules: string;
}

/** The exact terms a captain accepts (also used on the public Regulamento page and the acceptance proof). */
export function TermsView({ t, full = true }: { t: Terms; full?: boolean }) {
  return (
    <div className="stack lg">
      <div className="stack" style={{ gap: 8 }}>
        <h3>Classificação e critérios de desempate</h3>
        <p className="muted">Vitória {t.points.win} pontos · empate {t.points.draw} · derrota {t.points.loss}. Na fase de grupos, havendo empate, decide nesta ordem:</p>
        <ol style={{ margin: 0, paddingLeft: 24, color: "#d7d9dd" }}>{t.tiebreakers.map((x, i) => <li key={i}>{x}</li>)}</ol>
        <p className="muted">{t.knockout_tie}</p>
      </div>
      <div className="stack" style={{ gap: 8 }}>
        <h3>Horário e W.O.</h3>
        <p style={{ color: "#d7d9dd" }}>{t.walkover}</p>
      </div>
      <div className="stack" style={{ gap: 8 }}>
        <h3>Código de conduta</h3>
        <p style={{ color: "#d7d9dd", whiteSpace: "pre-wrap" }}>{t.conduct}</p>
      </div>
      <div className="stack" style={{ gap: 8 }}>
        <h3>Pagamento</h3>
        <p style={{ color: "#d7d9dd" }}>{t.payment}</p>
      </div>
      <div className="stack" style={{ gap: 8 }}>
        <h3>Responsabilidade e uso de imagem</h3>
        <p style={{ color: "#d7d9dd" }}>{t.liability}</p>
      </div>
      {full && t.rules && (
        <div className="stack" style={{ gap: 8 }}>
          <h3>Regulamento completo</h3>
          <Markdown text={t.rules} />
        </div>
      )}
    </div>
  );
}

/** Regulation template for the Kings of the Court (tie-breakers, W.O. and conduct are added automatically). */
export const RULES_TEMPLATE = `# Regulamento — Kings of the Court

## 1. Formato
- 12 times em 4 grupos (A, B, C e D) com 3 times cada, definidos por sorteio ao vivo.
- Classificam os 2 melhores de cada grupo (8 times) para as quartas de final.
- Mata-mata: quartas de final, semifinais e final, conforme o cronograma oficial.

## 2. Duração dos jogos
- Fase de grupos: 15 minutos (7'30" + 7'30") com 3 minutos de intervalo.
- Quartas de final e semifinais: 20 minutos (10' + 10').
- Final: 30 minutos (15' + 15').
- O cronômetro só para a critério do árbitro.

## 3. Elenco e inscrição
- Cada time inscreve até o limite de jogadores definido pela organização. Só jogam atletas inscritos no sistema.
- Um jogador só pode defender um time na edição.
- Alterações de elenco só com aprovação da organização e até a data limite divulgada.
- Todo jogador deve apresentar documento com foto quando solicitado. Jogador irregular: o time perde o jogo por W.O.
- Não há idade mínima. Cada time é responsável pelos seus jogadores, inclusive pela autorização dos pais ou responsáveis no caso de menores de idade.

## 4. Uniforme e calçados
- Camisas da mesma cor e numeradas, iguais ao número cadastrado. Cores parecidas: o time indicado pela organização usa colete.
- Goleiro com cor diferente dos dois times.
- Calçado adequado ao piso da quadra. Proibido chuteira de trava alta e qualquer acessório que ofereça risco (brincos, relógios, correntes).

## 5. Substituições
- Ilimitadas e volantes, feitas na zona de substituição, com o jogo em andamento ou parado.

## 6. Cartões e suspensões
- 2 cartões amarelos acumulados: suspensão automática no jogo seguinte.
- Cartão vermelho: suspensão no jogo seguinte. Em caso de agressão, expulsão do torneio.
- Cartões não são zerados entre a fase de grupos e o mata-mata, exceto os amarelos acumulados, que zeram ao final da fase de grupos.

## 7. Mata-mata
- Empate no tempo normal: disputa de pênaltis com 3 cobranças por time e, persistindo o empate, cobranças alternadas até haver vencedor.
- Só podem bater os jogadores que terminaram o jogo em campo.

## 8. Arbitragem e reclamações
- As decisões do árbitro em campo são finais.
- Só o capitão conversa com o árbitro, com respeito.
- Reclamações formais devem ser feitas pelo capitão à organização em até 15 minutos após o fim do jogo. A organização decide em até 1 hora.

## 9. Premiação
- Campeão: troféu, medalhas e o prêmio em dinheiro divulgado. Vice-campeão: medalhas.
- Prêmios individuais: artilheiro, melhor jogador e melhor goleiro.
- O prêmio em dinheiro é pago ao capitão do time campeão.

## 10. Casos omissos
- Situações não previstas neste regulamento são decididas pela organização, e a decisão é final.
`;
