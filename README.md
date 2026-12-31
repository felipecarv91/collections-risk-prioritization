# Priorização de cobrança por risco de atraso

*[English version](README_en.md) · [Resumo executivo em uma página](docs/resumo_executivo.md)*

Numa carteira de crédito parcelado ao consumidor, quanto do caixa previsto está em risco, e quem a equipe de cobrança deve procurar primeiro?

O projeto responde a essas duas perguntas com SQL Server, Python e Power BI, usando o histórico de pagamento parcela a parcela da base pública Home Credit. O resultado é uma régua de cobrança com quatro ações (renegociação, contato, lembrete e monitoramento): cada cliente recebe a ação que mais devolve depois de pagar o custo dela, com probabilidades de um modelo treinado só com o ano anterior, e a régua é avaliada contra o que de fato aconteceu com cada cliente.

**Status:** análise, modelo, régua, testes, painel do Power BI e plano do teste A/B concluídos.

## Principais resultados

- **O problema:** de 156.333 clientes com 41,1 bilhões previstos para vencer no ano analisado, 2.621 (1,68%) atrasaram mais de 15 dias. Eles respondem por 745,6 milhões, 1,8% do valor.
- **O modelo, testado no ano seguinte ao do treino:** os 10% de clientes com maior risco concentram 45,4% dos casos de atraso, contra 39,8% da melhor regra manual (ordenar pelo atraso recente). O mesmo teste, repetido um ano antes, dá 46,5% contra 41,4%.
- **A fila de cobrança:** ordenando pelo valor esperado em risco (probabilidade × valor a receber), contatar 10% da carteira alcança 54,7% do dinheiro que de fato ficou em risco. Com 30% da carteira, chega a 81,5%.
- **De onde vem o ganho:** olhar o valor a receber é o que mais pesa; a regra manual × valor já alcançaria 54,6% com 10% da carteira. O modelo acrescenta no topo da fila (42,4% contra 39,1% com 5% da carteira) e em clientes: para o mesmo valor, alcança 37,7% dos clientes que atrasaram, contra 29,0%.
- **O que a validação comum esconderia:** sorteando clientes do mesmo ano para treino e teste, o modelo pareceria ganhar 5 pontos de valor em risco sobre a regra × valor. No ano seguinte, esse ganho desaparece. Por isso o projeto testa o modelo no tempo.
- **A régua por custo e retorno:** contato pessoal para 10% da carteira custaria três vezes o que evita de atraso. Escolhendo a ação de cada cliente pelo retorno líquido, o esforço pessoal vai para menos de 300 clientes, o lembrete automático cobre 29% da carteira e 72% do valor em risco, e o retorno líquido passa de negativo para positivo. Nessa régua, o modelo rende 14% mais que a regra manual.
- **Como medir as premissas:** os efeitos das ações vêm de estudos de outros países. Medir o efeito do lembrete pela taxa de atraso pediria 185 mil clientes por grupo; pelo % de parcelas pagas com atraso, um controle de 20% do grupo do lembrete basta, e o teste do contato cabe em 1.596 clientes perto do ponto de equilíbrio, com R$ 22,8 mil em ligações a mais.

![Valor em risco alcançado por cada fila](docs/figures/04_fila_por_valor.png)

## Como o problema foi montado

A base não tem datas de calendário: tudo é contado em dias antes de um novo pedido de crédito do cliente (dia 0). Para simular a situação real da cobrança, o projeto "volta no tempo" até uma data de corte e monta uma fotografia da carteira naquele dia:

| Período | Dias (carteira atual) | Para que serve |
| --- | --- | --- |
| Histórico | antes de -365 | O que o modelo pode ver: como o cliente pagou até o corte |
| Previsão | de -365 a -15 | O que o modelo tenta prever: se o cliente vai atrasar mais de 15 dias |
| Fora da análise | de -15 a 0 | Parcelas recentes demais para observar um atraso de 15 dias |

A mesma fotografia é montada um e dois anos antes (cortes -730 e -1095), por um procedimento do SQL Server que recebe a data de corte como parâmetro. O modelo é **treinado na carteira de -730** e **testado na de -365**, como seria usado em operação: aprende com um ano cujo resultado já é conhecido e é aplicado no ano seguinte.

Cuidados para o modelo não "ver o futuro":

- treino e teste em anos diferentes: o resultado do treino é conhecido até o dia do corte do teste;
- uma parcela vencida antes do corte e paga depois dele conta, no histórico, como em aberto no dia do corte;
- o período de previsão só inclui contratos que já existiam no corte, porque a pergunta é "quem da carteira atual vai atrasar";
- os dados cadastrais (renda, idade, emprego) são do pedido atual, posteriores ao corte, e por isso ficam fora do modelo;
- o valor a receber de cada cliente é o previsto no dia do corte, calculado pelas condições dos contratos (primeiro vencimento, prazo e valor da parcela), e não o que acabou sendo cobrado.

Cada escolha está registrada, com as alternativas consideradas, em [`docs/decisoes.md`](docs/decisoes.md).

## Modelo

Foram comparadas uma regra simples, uma regressão logística e um gradient boosting, cada modelo com dois conjuntos de variáveis de comportamento: só o histórico de pagamento, e o histórico mais a carteira no dia do corte (parcelas vencidas e ainda em aberto, contratos ativos, saldo a vencer, tempo desde o último contrato). A base é desbalanceada, então a avaliação olha o topo da lista, não a acurácia. A escolha foi feita por validação cruzada na carteira de treino; o teste, na carteira do ano seguinte, só mede o resultado.

| Abordagem (teste: carteira do ano seguinte) | AUC | Precisão média | Casos no top 10% | Valor no top 10% |
| --- | --- | --- | --- | --- |
| Regra simples (% de atraso recente) | 0,721 | 0,065 | 39,8% | 36,2% |
| Regressão logística (histórico) | 0,743 | 0,100 | 43,0% | 34,4% |
| Regressão logística (histórico + carteira) | 0,750 | 0,112 | 43,6% | 36,7% |
| Gradient boosting (histórico) | 0,739 | 0,108 | 44,5% | 36,7% |
| **Gradient boosting (histórico + carteira, escolhido)** | **0,746** | **0,135** | **45,4%** | **39,3%** |

As variáveis de carteira melhoraram os dois modelos: na validação cruzada do treino, a precisão média subiu de 0,132 para 0,150 na regressão logística e de 0,153 para 0,177 no gradient boosting, que foi o escolhido. Os sinais mais fortes são o maior atraso nos 6 meses antes do corte e as parcelas vencidas e ainda em aberto no dia do corte.

**Sensibilidade:** com o critério de atraso acima de 30 dias no lugar de 15, o mesmo modelo alcança 55,9% dos casos no top 10% (AUC de 0,789). A conclusão não depende do limite escolhido.

**Cadastro:** renda, idade e emprego ficaram fora do modelo por serem posteriores ao corte e por não serem um critério justo de cobrança. Na validação cruzada, incluí-los subiria a AUC de 0,769 para 0,777 e os casos no top 10% de 46,6% para 47,0%. O custo da escolha é pequeno.

## Validação no tempo

Testar no ano seguinte mostrou o que uma validação comum (clientes sorteados do mesmo ano) não mostra:

| Carteira atual | Validação comum | Validação no tempo |
| --- | --- | --- |
| Casos de risco no top 10% | 46,9% | 45,4% |
| Valor em risco no top 10% da fila do modelo × valor | 58,9% | 54,7% |
| Ganho sobre a regra × valor, top 10% | 5,1 pontos | 0,1 ponto |
| Ganho sobre a regra × valor, top 5% | 8,2 pontos | 3,3 pontos |

- **Achar os clientes de risco se sustenta no tempo.** O ganho em valor encolhe, e o que resiste está no topo da fila.
- **Mais histórico não ajudou:** treinar com dois anos dá o mesmo resultado que treinar com um.
- **A carteira ficou estável, mas o risco caiu.** O índice de estabilidade (PSI) ficou abaixo de 0,06 em todas as variáveis e no score, enquanto a taxa de risco caiu de 4,6% para 2,5% e 1,7% entre os três cortes. O PSI não enxerga mudança no resultado.
- **As probabilidades sobem de nível no ano seguinte.** Calibradas no ano de treino, preveem 2,1% de risco médio para 1,7% reais (no decil de maior risco, 9,4% contra 7,6%). O valor esperado em risco total bateu com o real (745,5 contra 745,6 milhões) por compensação; no teste de um ano antes, ficou 40% acima.

Em produção, o modelo seria retreinado a cada ano, com a taxa de risco real monitorada junto com o PSI e o nível das probabilidades recalibrado quando ela mudar.

## Régua de cobrança

Primeiro, a comparação das filas, para separar o efeito de olhar o valor do efeito do modelo:

| Fila (% do valor em risco alcançado) | 5% da carteira | 10% | 30% |
| --- | --- | --- | --- |
| Só valor a receber | 25,5% | 41,1% | 72,1% |
| Regra × valor | 39,1% | 54,6% | 81,0% |
| Modelo, só probabilidade | 29,6% | 38,6% | 57,1% |
| **Modelo × valor (escolhida)** | **42,4%** | **54,7%** | **81,5%** |

Depois, a ação de cada cliente. Em vez de cortes fixos (contato para 10% da carteira, lembrete para os 20% seguintes), cada cliente recebe a ação de maior retorno líquido:

> retorno líquido = valor de cada real no prazo × efeito da ação × valor esperado em risco − custo da ação

| Premissa (cenário base) | Valor | Fonte |
| --- | --- | --- |
| Lembrete | R$ 0,42 por cliente no ano; 5% menos atrasos | Preço da Meta para mensagem de utilidade no WhatsApp; estudos de campo com lembretes de pagamento (Cadena e Schoar; Karlan, Morten e Zinman) |
| Contato | R$ 28,57 por cliente (2 ligações); 15% menos atrasos | Custo de uma posição de atendimento de cobrança (cerca de R$ 9.000 por mês) |
| Renegociação | R$ 42,86 por cliente e 10% de desconto; 30% menos atrasos | Mesma base; planos de pagamento para devedores em atraso (J-PAL) |
| Valor de cada real que deixa de atrasar | 10% | Parâmetro de negócio |

Os valores da base estão numa moeda não informada, então os custos são convertidos pela parcela média: a dos contratos ativos no corte equivale à de empréstimo pessoal no Brasil (R$ 419,41, Serasa Experian). Medido com o que de fato aconteceu, em milhões na moeda da base:

| Forma de cobrar | Contato e renegociação | Lembrete | Custo | Retorno líquido |
| --- | --- | --- | --- | --- |
| Lembrete para todos | 0% | 100% | 3,2 | 0,5 |
| Cortes fixos (referência) | 10% | 20% | 23,1 | -15,4 |
| Custo e retorno, regra × valor | 0,1% | 36,5% | 1,5 | 2,3 |
| **Custo e retorno, modelo × valor** | **0,2%** | **29,0%** | **1,4** | **2,6** |

| Ação (régua final) | Clientes | Taxa de atraso real | Valor em risco real coberto |
| --- | --- | --- | --- |
| Renegociação | 134 | 42,5% | 4,2% |
| Contato | 145 | 28,3% | 4,4% |
| Lembrete | 45.332 | 3,2% | 72,3% |
| Monitoramento | 110.722 | 1,0% | 19,2% |

Os efeitos das ações não puderam ser medidos nesta base, então a régua foi testada em três cenários e com cada premissa pela metade e em dobro. O contato pessoal nunca passa de 0,8% da carteira, e a régua por retorno fica acima dos cortes fixos em todos os cenários. O que mais muda o resultado é o valor de cada real no prazo e o efeito e o custo do lembrete, que decidem se ele vai para 12% ou para 50% da carteira.

## Plano do teste A/B

Os efeitos das ações são a parte mais frágil da régua, então o projeto termina com o plano do teste que os mediria na própria carteira ([`docs/teste_ab.md`](docs/teste_ab.md), números do notebook 05). A carteira atual faz o papel da próxima para estimar o tamanho de cada grupo.

| Teste | Grupos | Clientes | Menor efeito detectável | Premissa |
| --- | --- | --- | --- | --- |
| Lembrete | lembrete x nenhuma mensagem (controle de 20%) | 45.332 | 4,9% | 5% |
| Contato | contato x lembrete, entre quem está acima da metade do ponto de equilíbrio | 1.596 | 9,7% | 10,5% além do lembrete |
| Renegociação | renegociação x contato, entre os elegíveis | 465 | 17,4% | 17,6% além do contato |

- **A métrica de decisão é o % de parcelas pagas com atraso**, contínua. Pela taxa de atraso acima de 15 dias, o teste do lembrete pediria 185 mil clientes por grupo, 8 vezes o grupo de um ano. A taxa de atraso fica como confirmação: precisa andar na mesma direção.
- **O lembrete se paga com 1,8% de efeito.** As regras de decisão são definidas antes: se o intervalo de 95% ficar todo acima de 1,8%, mantém; todo abaixo, suspende; cruzando, soma um segundo ciclo. Em qualquer caso, o efeito medido substitui a premissa e a régua é recalculada.
- **O controle tem custo:** 333 mil em retorno esperado (20% do que o lembrete devolve no ano), o preço de saber se a ação que mais clientes recebe funciona.
- O plano também define o sorteio estratificado por risco, 12 meses de duração sem decisão no meio, os sinais que param o teste antes (bloqueios, reclamações) e os cuidados de conformidade (CDC e LGPD).

## Painel no Power BI

O painel tem cinco páginas, cada uma respondendo a uma pergunta, e lê três views do SQL Server (`sql/09_powerbi_views.sql`): uma linha por cliente, com score, ação e resultado real, uma linha por parcela, com o ano antes e o ano depois do corte, e os parâmetros da régua.

| Página | Pergunta |
| --- | --- |
| Visão executiva | Quanto do caixa previsto está em risco e quanto dele a cobrança alcança com a equipe que existe |
| Comportamento | O que o histórico de parcelas mostra antes do corte e como isso se liga ao atraso seguinte |
| Régua de cobrança | Qual ação cada cliente recebe, quanto do valor em risco ela cobre e o que muda se as premissas estiverem erradas |
| Modelo | Quantos atrasos a fila alcança, comparada à regra simples, e se as probabilidades estão calibradas |
| Ficha do cliente | O carnê de um cliente: o que o modelo viu antes do corte, o que aconteceu depois e por que ele recebeu aquela ação |

Três partes do painel são interativas e fazem conta, não só desenham:

- **Cofre com vazamento (Visão executiva):** escolhendo quanto da carteira a equipe consegue cobrar, do topo da fila para baixo, o painel mostra quanto do valor que ficou em risco ela alcança. Com 10% da carteira, 54,7%; com 30%, 81,5%, os mesmos números do notebook.
- **Régua como linha de metrô (Régua de cobrança):** cada estação é uma ação, com o círculo do tamanho do valor em risco que ela cobre, e clicar numa estação filtra a fila. Ao lado, um simulador recalcula a régua cliente a cliente no DAX quando o valor de cada real no prazo ou o efeito das ações mudam. Na premissa base, a régua do painel é idêntica à do notebook nos 156.333 clientes, e o painel mostra essa conferência.
- **Carnê vivo (Ficha do cliente):** os canhotos aparecem mês a mês, o carimbo da ação entra no fim e, embaixo, o retorno esperado de cada uma das quatro ações para aquele cliente explica a escolha.

![Visão executiva](powerbi/prints/01_visao_executiva.png)

![Régua de cobrança](powerbi/prints/03_regua_de_cobranca.png)

![Ficha do cliente](powerbi/prints/05_ficha_do_cliente.png)

As outras páginas estão em [`powerbi/prints/`](powerbi/prints/). O projeto do painel está em `powerbi/` no formato PBIP (modelo em TMDL e relatório em JSON), que guarda só a estrutura, sem os dados.

## Qualidade e testes

O `run_pipeline.py` para no primeiro problema, antes de qualquer resultado ser gravado com dados errados:

- **Checagens no SQL antes do modelo** (`sql/07_quality_checks.sql`): cada parcela da camada raw vira exatamente uma linha na staging, nenhuma parcela fica sem contrato, as três datas de corte existem, os alvos e percentuais estão nos intervalos certos, não há valores negativos e a `client_base` bate com o corte -365. Números conhecidos da base (parcelas sem pagamento, clientes sem valor previsto) aparecem como alerta a cada execução.
- **Testes automáticos** (`tests/`, 34 testes com pytest): preparação das variáveis, métricas de captura, curva de ganho, PSI, a regra de decisão da régua e o tamanho de amostra do teste A/B, com casos de borda (empates, valores vazios, cliente sem direito a renegociação).
- **Checagens das tabelas do Power BI** (`sql/08_output_checks.sql`): todo cliente tem score e ação, probabilidades e decis nos intervalos certos, valor esperado em risco igual a probabilidade × valor, fila sem posições repetidas, renegociação só para quem tem direito e as views do painel com um cliente por linha e cada parcela na coluna certa do carnê.

## Limitações

- **Todo cliente fez um novo pedido no dia 0.** Quem volta a pedir crédito tende a estar em dia, o que provavelmente reduz a taxa de atraso observada.
- **Cadastro posterior ao corte.** Por isso ele fica fora do modelo e aparece só na análise exploratória e no painel.
- **Calendário previsto aproximado.** O valor previsto no corte considera parcelas a cada 30 dias, pelas condições de cada contrato. Na conferência, o total previsto ficou 1,1% abaixo do cobrado de fato, e 80 clientes ficaram sem valor previsto.
- **Parcelas não pagas quase não aparecem na base** (1.152 parcelas, menos de 0,01% do total). Na prática, o alvo mede "pagou com mais de 15 dias de atraso", e não "parou de pagar".
- **Desempenho moderado** (AUC de 0,75), coerente com um modelo que só conhece o histórico de pagamento na própria empresa, sem dados de bureau de crédito.
- **Efeito das ações estimado por premissa.** A base não tem nenhum teste de cobrança; os efeitos vêm de estudos de outros países e passam por análise de sensibilidade. O teste que mediria esses efeitos está planejado em [`docs/teste_ab.md`](docs/teste_ab.md).

## Estrutura

```
sql/                  banco collections_risk, em três camadas (raw, staging, analytics), checagens de qualidade (07 e 08) e views do painel (09)
  exploration/        consultas que embasaram as regras, com os resultados comentados
src/
  db.py               conexão com o SQL Server, leitura e gravação de tabelas
  load_raw.py         carga dos CSVs na camada raw
  eda.py              funções da análise exploratória
  modeling.py         variáveis, modelos, datas de corte, métricas de captura e estabilidade (PSI)
  strategy.py         régua por custo e retorno: custos, efeitos e a ação de cada cliente
  experiment.py       tamanho de amostra e menor efeito detectável do teste A/B
tests/                testes automáticos das funções de src/ (pytest)
notebooks/
  01_exploracao       quem atrasa e o que o histórico diz sobre isso (carteira de treino)
  02_modelo           escolha no treino, teste no ano seguinte, calibração e scores da carteira atual
  03_validacao_no_tempo  o teste repetido em outro ano, validação comum x no tempo, estabilidade e calibração
  04_regua_de_cobranca  fila por valor esperado e ação de cada cliente por custo e retorno
  05_plano_teste_ab   tamanho, custo e efeito detectável dos testes que mediriam as premissas
powerbi/              projeto do painel em PBIP (modelo e relatório, sem dados) e prints das páginas
run_pipeline.py       executa o projeto inteiro em ordem: SQL, checagens, testes, notebooks e views do painel
docs/
  decisoes.md         decisões do projeto, com alternativas e motivos
  dicionario_de_dados.md  tabelas e colunas, da base original às tabelas do Power BI
  teste_ab.md         plano do teste A/B: desenho, métricas, tamanho, regras de decisão e cuidados
  resumo_executivo.md resultado em uma página, para gestão
README_en.md          este README em inglês
```

## Como reproduzir

**Pré-requisitos:** Windows com SQL Server (o projeto usou a edição Developer 2025) acessível em `localhost` pelo login do Windows, [ODBC Driver 18 for SQL Server](https://learn.microsoft.com/sql/connect/odbc/download-odbc-driver-for-sql-server) e conda.

1. Aceite as regras da competição [Home Credit Default Risk](https://www.kaggle.com/competitions/home-credit-default-risk) no Kaggle, baixe os dados e extraia os CSVs em `data/raw/`. As regras não permitem redistribuir os arquivos, por isso eles não estão no repositório.
2. Crie e ative o ambiente:
   ```bash
   conda env create -f environment.yml
   conda activate collections-risk
   ```
3. Rode o projeto inteiro com um comando: cria o banco, carrega os CSVs (cerca de 15 minutos), roda os scripts SQL de 03 a 06, que terminam com consultas de conferência impressas no terminal, as checagens de qualidade e os testes, executa os notebooks em ordem e cria as views do painel:
   ```bash
   python run_pipeline.py
   ```
   Depois da primeira carga, `python run_pipeline.py --skip-load` refaz só as transformações e os notebooks (cerca de 4 minutos).

4. Abra `powerbi/BI Priorização de Cobrança.pbip` no Power BI Desktop e clique em **Atualizar**. A conexão é com `localhost`, banco `collections_risk`, pelo login do Windows.

Para rodar etapa por etapa, os scripts SQL também podem ser executados no SSMS ou com `sqlcmd -S localhost -E -C -i <arquivo>`, a carga com `python src/load_raw.py`, os testes com `python -m pytest tests` e os notebooks no `jupyter lab`.

## Dados

Base pública [Home Credit Default Risk](https://www.kaggle.com/competitions/home-credit-default-risk), do Kaggle. São usadas 3 das 7 tabelas: o histórico de pagamento das parcelas, os contratos e o cadastro dos clientes.

## Licença

O código está sob a licença MIT ([`LICENSE`](LICENSE)). Os dados da Home Credit não fazem parte do repositório nem da licença: seguem as regras da competição no Kaggle.
