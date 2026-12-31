# Resumo executivo: priorização de cobrança

**Pergunta:** numa carteira de crédito parcelado, quanto do caixa previsto está em risco, e qual ação de cobrança cada cliente deve receber?

**Base:** 156.333 clientes da base pública Home Credit, com 41,1 bilhões previstos para vencer no ano analisado (valores na moeda da base). O modelo foi treinado só com o ano anterior, como seria usado em operação, e tudo abaixo foi medido com o que de fato aconteceu.

## O que encontramos

1. **O risco é pequeno no total e concentrado.** 2.621 clientes (1,68%) atrasaram mais de 15 dias, somando 745,6 milhões, 1,8% do caixa previsto.
2. **Dá para achar esse dinheiro cedo.** Ordenando a carteira por valor esperado em risco (chance de atraso × valor a receber), cobrar 10% dos clientes alcança 54,7% do valor que ficou em risco; 30% dos clientes alcançam 81,5%.
3. **Ligar para muita gente dá prejuízo.** Cortes fixos (contato e renegociação para os 10% de maior risco, lembrete para os 20% seguintes) custariam 23,1 milhões e terminariam com retorno de -15,4 milhões: na maioria dos clientes, o atraso evitado vale menos que as ligações.
4. **A régua por retorno resolve isso.** Cada cliente recebe a ação que mais devolve depois de pagar o custo dela:

| Ação | Clientes | Atraso real | Valor em risco coberto |
| --- | --- | --- | --- |
| Renegociação | 134 | 42,5% | 4,2% |
| Contato pessoal | 145 | 28,3% | 4,4% |
| Lembrete automático | 45.332 | 3,2% | 72,3% |
| Só monitorar | 110.722 | 1,0% | 19,2% |

Resultado: custo de 1,4 milhão e **retorno líquido de 2,6 milhões**, contra 0,5 milhão mandando lembrete para todos e -15,4 milhões nos cortes fixos. Com o modelo, a régua rende 14% mais que com a melhor regra manual.

## Quanto confiar

- **O modelo foi testado no ano seguinte ao do treino**, não em clientes sorteados do mesmo ano. Esse teste mostrou que parte do ganho aparente desaparece no tempo; os números acima já são os que se sustentam.
- **Os efeitos das ações são premissas** de estudos de outros países. A régua continua melhor que os cortes fixos em todos os cenários testados, mas o tamanho do lembrete muda bastante com elas (de 12% a 50% da carteira).
- **O nível de risco muda de um ano para outro** (de 4,6% para 1,7% entre os três anos analisados), por isso o modelo precisa ser retreinado todo ano.

## O que decidir

1. **Adotar a régua por retorno no lugar dos cortes fixos.** O esforço pessoal se concentra em menos de 300 clientes e o lembrete automático cobre a maior parte do valor em risco.
2. **Aprovar o teste A/B de 12 meses** para medir os efeitos na própria carteira: 20% dos clientes do lembrete como controle, contato contra lembrete em 1.596 clientes perto do ponto de decisão e renegociação contra contato em 465 elegíveis. Custo: cerca de 333 mil em retorno esperado do controle e R$ 22,8 mil em ligações a mais. O lembrete se paga se reduzir 1,8% dos atrasos; a regra para manter ou suspender está definida antes do teste.
3. **Retreinar o modelo a cada ano**, acompanhando a taxa de atraso real junto com a estabilidade da carteira.

*Detalhes, método e premissas: [README](../README.md), [decisões](decisoes.md) e [plano do teste A/B](teste_ab.md).*
