# Plano do teste A/B da régua de cobrança

Os efeitos das ações de cobrança (lembrete, contato e renegociação) são a parte mais frágil da régua: vêm de estudos de outros países, porque a base não tem nenhum teste de cobrança. A análise de sensibilidade do notebook 04 mostrou que eles mudam o resultado de verdade. Com outro efeito do lembrete, ele vai para 12% ou para 50% da carteira.

Este plano descreve o teste que mediria esses efeitos na própria carteira antes de a régua virar regra. Os números saem do notebook `notebooks/05_plano_teste_ab.ipynb`, que usa a carteira atual (corte -365) como estimativa da próxima, e as contas estão em `src/experiment.py`, com testes em `tests/test_experiment.py`.

## A pergunta de cada teste

| Teste | Pergunta | Grupos | Clientes |
| --- | --- | --- | --- |
| 1. Lembrete | O lembrete reduz atrasos o bastante para se pagar? | lembrete x nenhuma mensagem (controle de 20%) | 45.332 |
| 2. Contato | A partir de que valor em risco vale ligar? | contato x lembrete, metade para cada lado | 1.596 |
| 3. Renegociação | A oferta de acordo reduz atrasos além do contato? | renegociação x contato, metade para cada lado | 465 |

Os testes 2 e 3 não perguntam "a ação funciona para quem já recebe", porque esses grupos são pequenos demais (145 e 134 clientes). Eles medem o efeito **perto do ponto de equilíbrio**, que é onde a régua decide se compensa subir de degrau.

## Métricas

**Métrica de decisão:** % de parcelas pagas com atraso por cliente no ano, entre as parcelas dos contratos que já existiam no início do teste. É contínua, então muda com efeitos menores e pede menos clientes.

**Métrica de confirmação:** taxa de clientes com atraso acima de 15 dias, o alvo do projeto e o que a régua usa para calcular o retorno. Ela precisa andar na mesma direção da métrica de decisão.

Por que não decidir direto pelo alvo: medir o efeito de 5% do lembrete pela taxa de atraso acima de 15 dias pediria **185 mil clientes por grupo, 8 vezes o grupo do lembrete de um ano**. Pela métrica contínua, o mesmo teste cabe em um ano.

![Efeito mínimo detectável no teste do lembrete](figures/05_teste_ab_lembrete.png)

## Tamanho e custo

Convenção: teste bilateral, 5% de erro e 80% de chance de detectar o efeito quando ele existe. O efeito é a queda relativa da métrica (5% leva 3,2% para 3,04%).

**Teste 1, lembrete.** O lembrete se paga se reduzir pelo menos **1,8%** dos atrasos; a premissa é 5%.

| Controle | Clientes sem lembrete | Efeito mínimo detectável (% de parcelas atrasadas) | Efeito mínimo detectável (atraso > 15 dias) | Retorno esperado que o controle deixa de dar |
| --- | --- | --- | --- | --- |
| 50% | 22.666 | 3,9% | 14,5% | 832 mil |
| **20% (escolhido)** | **9.066** | **4,9%** | **18,1%** | **333 mil** |
| 10% | 4.533 | 6,5% | 24,1% | 166 mil |

O controle de 20% enxerga a premissa (4,9% contra 5%) pela métrica de decisão e custa 40% do que custaria o de 50%, que só melhora a precisão de 4,9% para 3,9%. Os valores estão na moeda da base; 333 mil equivalem a cerca de R$ 6,7 mil pela conversão da parcela média.

**Teste 2, contato.** A premissa diz que o contato reduz 10,5% dos atrasos **além do lembrete**.

| Faixa (fração do ponto de equilíbrio) | Clientes | Taxa de atraso | Efeito mínimo (% de parcelas atrasadas) | Efeito mínimo (atraso > 15 dias) | Ligações a mais |
| --- | --- | --- | --- | --- | --- |
| 100% | 502 | 28,7% | 15,0% | 39,4% | R$ 7,2 mil |
| **50% (escolhida)** | **1.596** | **18,8%** | **9,7%** | **29,2%** | **R$ 22,8 mil** |
| 25% | 4.180 | 13,0% | 7,0% | 22,4% | R$ 59,7 mil |
| 10% | 15.719 | 6,3% | 5,0% | 17,2% | R$ 224,6 mil |

A faixa de 50% é a menor que enxerga a premissa (9,7% contra 10,5%). As faixas mais largas medem com mais precisão, mas em clientes cada vez mais longe da decisão, e o custo das ligações cresce rápido.

**Teste 3, renegociação.** Só para quem teve atraso acima de 30 dias nos 6 meses anteriores, a mesma regra de elegibilidade da régua. A premissa diz que a renegociação reduz 17,6% dos atrasos além do contato. Na faixa mais larga (25% do ponto de equilíbrio), os 465 elegíveis permitem enxergar 17,4%, praticamente a premissa. O teste roda junto, mas uma resposta firme pode precisar de dois ciclos somados.

Os tamanhos acima são conservadores. Usar o % de parcelas atrasadas antes do início do teste como variável de ajuste na análise (CUPED) reduz a variância da métrica e, com ela, o efeito mínimo detectável, porque o comportamento passado do cliente explica boa parte do futuro.

## Como rodar

1. **Sorteio no início do ciclo.** No dia em que a régua é aplicada, os clientes de cada teste são sorteados para os grupos, estratificados por decil de risco, com a semente registrada. Um cliente fica no mesmo grupo o ano inteiro.
2. **Conferência antes de começar.** Os grupos precisam ter o mesmo perfil nas variáveis anteriores ao início (atraso recente, parcelas em aberto, valor a receber, score), com diferença padronizada abaixo de 0,1. Se não tiverem, o sorteio é refeito.
3. **Duração de 12 meses**, o mesmo período de previsão do modelo. A decisão só é tomada no fim; olhar o resultado no meio e parar quando parecer bom aumenta o erro do teste.
4. **Acompanhamento mensal só dos cuidados** (abaixo), não do efeito.
5. **Análise:** diferença relativa da métrica de decisão entre os grupos, com intervalo de 95%, ajustada pelo % de parcelas atrasadas antes do início. A métrica de confirmação é lida do mesmo jeito.

## Regras de decisão, definidas antes do teste

**Para todos os testes:** o efeito medido substitui a premissa em `src/strategy.py` e a régua é recalculada. Os pontos de equilíbrio sobem ou descem com o resultado, sem decisão manual.

**Para o lembrete, que é a ação que mais clientes recebe:**

| Resultado (intervalo de 95% do efeito) | Decisão |
| --- | --- |
| Limite inferior acima de 1,8% | O lembrete se paga: mantém e usa o efeito medido na régua |
| Limite superior abaixo de 1,8% | Não se paga: suspende e testa outro canal ou outra mensagem |
| Intervalo cruza 1,8% | Inconclusivo: mantém a régua atual e soma um segundo ciclo |

Se a métrica de confirmação andar no sentido contrário ao da métrica de decisão, o resultado é tratado como inconclusivo, qualquer que seja o intervalo.

## Cuidados (guardrails)

O teste para antes do fim se algum destes sinais piorar no grupo tratado em relação ao controle:

- pedidos para não receber mensagens e bloqueios do número no WhatsApp;
- reclamações (ouvidoria, Procon, sites de reclamação);
- número de contatos por cliente acima do limite da política de cobrança;
- proporção dos grupos diferente da sorteada (sinal de erro na aplicação).

## Ética e conformidade

- **Ninguém perde o que é obrigatório.** O controle continua recebendo boletos, extratos e avisos exigidos. O teste varia só o que é extra: a mensagem de lembrete, a ligação e a oferta de acordo.
- **Cobrança sem constrangimento.** As ações seguem o Código de Defesa do Consumidor (art. 42), nos dois grupos.
- **Dados pessoais.** O lembrete por WhatsApp só vai para quem tem autorização de contato registrada, conforme a LGPD.
- **Acordo não é negado a quem pede.** No teste 3, um cliente do grupo de contato que procurar a empresa para negociar é atendido pela política normal. O teste mede o efeito de **oferecer** o acordo.
- **Sorteio justo.** O sorteio é feito só por decil de risco, sem nenhuma variável de cadastro.

## O que o teste não responde

- **Efeitos de longo prazo,** como o cliente se acostumar com a mensagem depois de alguns anos.
- **A tradução exata entre as métricas.** A régua usa a queda do atraso acima de 15 dias; o plano supõe que a queda relativa nas duas métricas é parecida e confere isso com a métrica de confirmação. Com dois ciclos somados, o efeito pode ser medido direto no alvo.
- **Outros desenhos de ação** (horário, texto, número de mensagens). Cada um seria um teste à parte, depois deste.
