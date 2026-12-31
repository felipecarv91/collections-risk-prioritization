# Registro de decisões

Decisões relevantes do projeto, com as alternativas consideradas e o motivo de cada escolha.

## 1. Base de dados: Home Credit Default Risk

**Alternativa considerada:** Default of Credit Card Clients (UCI).

**Motivo:** a Home Credit traz o histórico de pagamento por parcela (vencimento, data do pagamento, valor devido e valor pago) em tabelas relacionadas. A UCI é uma tabela única de cartão de crédito rotativo, com histórico mensal agregado, o que não permite analisar parcela por parcela.

## 2. Pergunta de negócio: caixa em risco e régua de cobrança

**Alternativa considerada:** modelo clássico de concessão de crédito, que só separa bons e maus pagadores.

**Motivo:** em crédito parcelado ao consumidor, o atraso afeta diretamente o fluxo de caixa, e a cobrança precisa preservar o relacionamento com o cliente. Por isso o projeto mede o valor esperado em risco e define a abordagem de cobrança de cada cliente.

## 3. Escopo: 3 das 7 tabelas

Uso de `installments_payments`, `previous_application` e `application_train`, além do dicionário de colunas. As demais tabelas aumentariam o tempo do projeto sem mudar a resposta à pergunta de negócio.

## 4. Banco de dados: SQL Server 2025 Developer

**Alternativas consideradas:** PostgreSQL, MySQL e DuckDB.

**Motivo:** integração nativa com o Power BI, presença frequente em vagas de BI no Brasil e capacidade para o volume do projeto (13,6 milhões de linhas na tabela de parcelas). A edição Developer é gratuita para desenvolvimento e estudo e tem todos os recursos. A edição Express foi descartada porque limita a memória usada pelo banco, o que deixaria lentas as consultas nesse volume.

## 5. Ambiente Python isolado

Ambiente conda próprio (`collections-risk`), com versões fixas em `environment.yml`, para que o projeto seja reproduzido exatamente como foi desenvolvido.

## 6. Convenção de idioma

Nomes de tabelas, colunas e variáveis em inglês. Comentários no código em português.

## 7. Recorte: contratos aprovados e parcelados

**Alternativa considerada:** usar todos os 1.670.214 contratos da tabela `previous_application`.

**Motivo:** só contratos aprovados geram parcelas e cobrança. Cancelados (316.319), recusados (290.678) e ofertas não usadas (26.436) nunca tiveram pagamento. O crédito rotativo (193.164 contratos) também fica de fora, porque funciona como cartão de crédito, sem parcela fixa nem vencimento definido, e distorceria a análise de atraso. Ficam os empréstimos em dinheiro (`Cash loans`) e as compras parceladas (`Consumer loans`).

## 8. Variáveis sensíveis fora da análise

Sexo (`CODE_GENDER`) e estado civil (`NAME_FAMILY_STATUS`) não entram no modelo nem na priorização. Além do risco de viés, não são critérios justos para definir como cobrar um cliente.

## 9. Alvo próprio, sem a coluna TARGET

A coluna `TARGET` de `application_train` é o alvo da competição do Kaggle, com uma definição de atraso que não é pública por completo. O projeto constrói o próprio alvo a partir da tabela de parcelas e de uma data de corte, para controlar exatamente o que está sendo previsto.

## 10. Carga da camada raw por Python

**Alternativa considerada:** `BULK INSERT`, executado pelo próprio SQL Server.

**Motivo:** o `BULK INSERT` lê o arquivo com a conta do serviço do SQL Server, que não tem acesso às pastas do usuário no Windows. Usá-lo exigiria alterar permissões de pasta em cada computador onde o projeto rodar. O script `src/load_raw.py` lê os CSVs em blocos com pandas e grava pelo `pyodbc`, funciona em qualquer máquina com o ambiente do projeto e confere ao final se o total de linhas no banco bate com o do arquivo. As tabelas continuam definidas em SQL (`sql/02_create_raw_tables.sql`).

## 11. Classificação da parcela pelo valor pago

**Regra:** quitada quando o valor pago é de pelo menos 99% do valor devido (tolerância de 1% para arredondamentos); quitada parcialmente quando fica abaixo disso; não paga quando não há nenhum pagamento; parcelas com valor devido zero ficam fora da análise. Pagamento acima do devido conta como quitada.

**Motivo:** 99,96% das parcelas foram pagas no valor exato (ver `sql/exploration/installment_amounts.sql`). Como a diferença de valor afeta pouquíssimas parcelas, uma regra simples é suficiente, e a tolerância evita marcar como devedor quem deixou de pagar centavos. O risco relevante desta carteira está no prazo de pagamento.

## 12. Definição de cliente em risco: atraso acima de 15 dias

**Regra:** um cliente é considerado em risco quando tem pelo menos uma parcela quitada com mais de 15 dias de atraso, ou não paga, no período observado.

**Alternativas consideradas:** mais de 5 dias e mais de 30 dias.

**Motivo:** no histórico completo, 27,7% dos clientes já tiveram atraso acima de 5 dias, 13,3% acima de 15 dias e 5,2% acima de 30 dias (ver `sql/exploration/installment_timing.sql`). Acima de 5 dias marcaria quase um terço da carteira e incluiria atrasos de atrito, como fim de semana e compensação bancária. Acima de 30 dias é o padrão de mercado para inadimplência de crédito, mas seria raro demais na janela de previsão para treinar o modelo. Quinze dias representa atraso que já compromete o caixa do mês, coerente com a pergunta de negócio. Para testar a robustez da escolha, o modelo também foi treinado com o limite de 30 dias (`notebooks/02_modelo.ipynb`, seção 7), e a comparação está no README.

## 13. Data de corte: 365 dias antes do pedido atual

**Regra:** o histórico usado pelo modelo é o de antes do dia -365. O período de previsão vai do dia -365 ao dia -15. Um cliente entra na análise quando tem parcelas nos dois períodos.

**Alternativa considerada:** corte em -180 (previsão de 6 meses).

**Motivo:** o corte em -365 preserva mais clientes (202.341 contra 175.841) e mais que o dobro de casos de risco (3.480 contra 1.558), o que dá mais exemplos para o modelo aprender. Esses números são da comparação feita antes da revisão do item 15, que depois tirou do período de previsão os contratos abertos após o corte; a comparação entre os dois cortes não foi refeita depois disso. Os números da base final estão no item 15. A taxa de risco na janela é de 1,7%: a base é desbalanceada, por isso o modelo será avaliado pela capacidade de ordenar os clientes de risco no topo da lista, e não pela acurácia.

**Censura:** parcelas que vencem nos últimos 15 dias antes do dia 0 ficam fora do período de previsão, porque não houve tempo de observar um atraso acima de 15 dias nelas.

**Cortes anteriores:** o mesmo desenho foi repetido nos cortes -730 e -1095, um e dois anos antes, para treinar e testar o modelo no tempo (item 23). O corte -365 continua sendo a carteira atual, usada no teste, na régua e no painel.

## 14. Base por cliente: clientes sem cadastro e momento do cadastro

**Clientes sem cadastro:** parte dos clientes com parcelas vem do arquivo de teste do Kaggle, que não foi carregado. Eles ficam na base (`has_profile = 0`), com o cadastro vazio, porque o comportamento de pagamento deles é completo e importa para a visão de caixa. Como tratá-los no modelo é decidido na fase de Python.

**Momento do cadastro:** os dados cadastrais (renda, idade, emprego) são do pedido atual, ou seja, posteriores à data de corte. É uma limitação da base, registrada no README. O comportamento de pagamento, principal fonte de informação do modelo, respeita a data de corte.

## 15. Revisão: período de previsão só com contratos existentes no dia do corte

**Problema encontrado na revisão do desenho:** a primeira versão da base por cliente incluía, no período de previsão, parcelas de contratos abertos depois da data de corte. O modelo seria cobrado por prever atrasos em contratos que ninguém conhecia no dia do corte, misturando duas perguntas ("quem da carteira atual vai atrasar" e "quem vai abrir um contrato novo e atrasar"), e o valor a receber incluiria dinheiro que a empresa não tinha como prever.

**Correção:** o período de previsão considera só contratos com decisão anterior ao corte (`decision_day < -365`). A pergunta passa a ser exatamente a da cobrança: da carteira atual, quem vai atrasar.

**Resultado após a correção:** 156.333 clientes, 2.621 em risco pelo critério de 15 dias (1,68%) e 1.095 pelo de 30 dias; 134.105 com cadastro. A taxa de risco ficou praticamente igual à da primeira versão (1,72%), com menos clientes, porque saíram os que só tinham parcelas de contratos novos no período.

**Alternativa considerada:** prever parcela a parcela em vez de cliente a cliente. Daria mais casos de risco, mas tornaria o projeto mais complexo sem mudar a conclusão, e a ação de cobrança é feita por cliente.

## 16. Limitação: todo cliente fez um novo pedido no dia 0

Na base, as datas são relativas a um novo pedido de crédito feito por cada cliente. O período analisado é, portanto, o ano anterior a esse pedido, e quem pede crédito novamente tende a estar em dia. Isso provavelmente reduz a taxa de risco observada. Nenhuma escolha de data de corte elimina esse efeito nesta base; ele fica registrado como limitação no README.

## 17. Decisões da análise exploratória

A análise exploratória usa só a carteira de treino (corte -730; ver item 23), para que nenhuma decisão do modelo seja tomada olhando o período em que ele é testado.

**Clientes sem cadastro ficam no modelo.** A taxa de risco deles (1,9%) é um pouco menor que a dos clientes com cadastro (2,6%), e o comportamento de pagamento deles está completo. Como o modelo final usa só o comportamento (item 19), eles são tratados exatamente como os demais. O indicador `has_profile` e o tratamento dos campos vazios do cadastro ficam só na comparação com cadastro do notebook 02.

**Tipos de renda raros são agrupados.** Desempregado (8 clientes), licença-maternidade (2) e estudante (2) viram "outros": percentuais calculados sobre tão poucos clientes não são confiáveis. O agrupamento vale para a comparação com cadastro e para o painel.

**Prioridade para o comportamento de pagamento.** O histórico e, principalmente, o atraso recente separam o risco muito melhor que o cadastro (ver `notebooks/01_exploracao.ipynb`). O cadastro também é posterior à data de corte, o que reforça usá-lo como informação complementar.

## 18. Desenho do modelo

**Avaliação:** a base é desbalanceada (1,7% em risco), então a métrica principal é a qualidade do topo da lista: precisão média (AP) e o percentual dos casos de risco e do valor em risco capturados nos 10% e 20% de maior score. A AUC é reportada como apoio. A acurácia não é usada.

**Comparação:** uma regra simples (ordenar pelo % de atraso recente) serve de referência; regressão logística e gradient boosting só se justificam se a superarem. O modelo é escolhido por validação cruzada em 5 partes dentro do treino (carteira do corte -730); o teste é a carteira do ano seguinte (corte -365) e é usado só para medir o modelo já escolhido (item 23). Nenhuma escolha do projeto é feita olhando o teste.

**Desbalanceamento:** peso de classe (`class_weight="balanced"`) no treino, seguido de calibração isotônica, porque o peso de classe infla as probabilidades e o valor esperado em risco depende de probabilidades realistas.

**Variáveis fora do modelo:** o valor a receber no período (`scheduled_window_amount`, previsto no corte; ver item 22) é usado só para medir o valor em risco, não como variável.

**Scores finais:** as probabilidades calibradas do teste, dadas pelo modelo treinado no corte -730, gravadas em `analytics.client_scores` com o valor esperado em risco e o decil de risco. São as que a empresa teria no dia -365.

## 19. Modelo final só com o comportamento de pagamento

**Regra:** o modelo final usa só as 17 variáveis de comportamento até a data de corte: 11 de histórico de pagamento e 6 de carteira no corte (item 22). Renda, idade, emprego, tipo de renda, escolaridade e região ficam de fora.

**Alternativa considerada:** usar também o cadastro.

**Motivo:** o cadastro é do pedido atual, posterior à data de corte (item 14), e não é um critério justo para decidir como cobrar alguém: dois clientes com o mesmo histórico de pagamento devem receber a mesma abordagem. O notebook 02 (seção 8) mede o custo dessa escolha por validação cruzada dentro do treino. Com o cadastro, a AUC subiria de 0,769 para 0,777, a precisão média de 0,177 para 0,179, os casos no top 10% de 46,6% para 47,0% e o valor em risco capturado no top 10% de 41,5% para 41,8%. O ganho é pequeno diante dos dois motivos acima.

## 20. Régua de cobrança

**Fila ordenada pelo valor esperado em risco** (probabilidade × valor a receber), e não só pela probabilidade, porque a pergunta do projeto é sobre caixa. O notebook 04 compara as duas filas.

**Quatro ações:** renegociação (10% do topo da fila com atraso acima de 30 dias nos 6 meses antes do corte), contato (restante dos 10% do topo), lembrete (os 20% seguintes) e monitoramento (os 70% restantes). Os cortes de 10% e 30% representam a capacidade de uma equipe que atende pessoalmente 1 em cada 10 clientes e envia mensagens automáticas para mais 2 em cada 10; na prática, seriam ajustados à capacidade real.

**Substituído no item 24:** os cortes fixos deram lugar à escolha da ação de cada cliente por custo e retorno. A régua de cortes fixos continua no notebook 04 como referência.

## 21. Limitação: valor a receber medido pelo que foi cobrado de fato

**O que acontece:** o valor a receber no período (`window_amount_due`) soma as parcelas que de fato apareceram na base entre os dias -365 e -15, e não o calendário de parcelas que a empresa conhecia no dia do corte. Quando um cliente quita um contrato antes do prazo, as parcelas seguintes deixam de existir, e o valor a receber dele fica menor do que o previsto no corte.

**Tamanho:** uma estimativa feita no banco, com meses de 30 dias, indica cerca de 53,9 mil contratos (49,3 mil clientes) existentes no corte e quitados mais de 2 meses antes do previsto dentro do período. Juntos, eles deixaram de faturar algo em torno de 7,4 bilhões, perto de 15% a mais sobre os 41,6 bilhões a receber. O número é aproximado e serve só para dar a ordem de grandeza.

**Efeito:** quem quita antes do prazo costuma ser bom pagador. Com o valor a receber menor, esse cliente desce na fila por valor esperado em risco, o que deixa a régua um pouco melhor na avaliação do que seria na prática. O modelo não é afetado, porque o valor a receber não é variável dele (item 18), e as probabilidades continuam as mesmas.

**Resolvida no item 22:** a fila e a medição do valor em risco passaram a usar o valor previsto no corte pelas condições dos contratos. Na conta direta do item 22, o total previsto ficou 1,1% abaixo do cobrado de fato; a estimativa acima, feita antes, é mantida só como registro.

## 22. Valor a receber previsto no dia do corte e variáveis de carteira

**Valor a receber:** a fila de cobrança e a medição do valor em risco passaram a usar o valor previsto para vencer no período, calculado pelas condições de cada contrato existente no corte (primeiro vencimento, prazo e valor da parcela; a parcela k vence 30 × (k − 1) dias depois da primeira). É o valor que a empresa conheceria no dia do corte. Na conferência, o valor previsto (41,12 bilhões) ficou 1,1% abaixo do cobrado de fato (41,58 bilhões), e só 80 clientes ficaram sem valor previsto. Isso resolve a limitação do item 21: quem quitou antes do prazo não desce mais na fila por um valor que só se conheceria depois.

**Variáveis de carteira no corte:** parcelas vencidas e ainda em aberto no dia do corte (quantidade e valor), contratos ativos, saldo a vencer, dias desde o último contrato e contratos feitos no último ano. Todas usam só informação disponível no corte. O notebook 02 compara, por validação cruzada no treino, o modelo com e sem essas variáveis, e fica com o conjunto de maior precisão média.

**Quanto do ganho é do modelo:** o notebook 04 compara quatro filas (só valor, regra × valor, modelo só probabilidade e modelo × valor). A diferença entre "regra × valor" e "modelo × valor" mostra o ganho que vem do modelo, separado do ganho que vem de olhar o valor.

**Resultado:** as variáveis de carteira elevaram a precisão média na validação cruzada do treino de 0,132 para 0,150 (regressão logística) e de 0,153 para 0,177 (gradient boosting), que é o modelo escolhido. A parcela vencida e ainda em aberto no corte é a segunda variável mais importante. Na régua, com 10% da carteira, só valor alcança 41,1% do valor em risco, regra × valor 54,6% e modelo × valor 54,7%. O ganho do modelo em valor aparece no topo da fila (42,4% contra 39,1% com 5% da carteira) e em clientes: com 10% da carteira, a fila do modelo alcança 37,7% dos clientes que atrasaram, contra 29,0% da regra × valor. Os números da primeira versão deste item, medidos com a validação comum, mostravam um ganho maior em valor que não se sustenta no ano seguinte (item 23).

## 23. Modelo treinado num ano e testado no seguinte

**Problema encontrado na revisão:** a primeira versão testava o modelo sorteando 30% dos clientes da mesma carteira (corte -365). Em operação, isso não existe: no dia do corte, ninguém sabe ainda quem vai atrasar naquele ano. O modelo precisa ser treinado com uma carteira passada, cujo resultado já é conhecido, e aplicado na atual.

**Desenho:** a base por cliente passou a ser montada em três datas de corte, com um ano entre elas (`analytics.client_snapshot`, procedimento `analytics.build_client_snapshot` no script SQL 05). O resultado de cada corte é conhecido até o corte seguinte: o período de previsão do corte -730 termina no dia -380, e uma parcela ainda sem pagamento no dia -365 já passou de 15 dias de atraso.
- **Treino:** carteira do corte -730 (110.668 clientes, 2,5% em risco). A análise exploratória e a escolha do modelo usam só esta carteira.
- **Teste:** carteira do corte -365 (156.333 clientes, 1,7% em risco), a carteira atual. As probabilidades do teste são as de produção e vão para a régua e o painel.
- **Repetição:** carteira do corte -1095, para repetir o teste um ano antes (notebook 03).

Parte dos clientes aparece em mais de uma carteira, em momentos diferentes (43% dos clientes do teste estavam no treino). É o que acontece em operação, e o modelo não vê o resultado do teste em nenhum momento.

**Alternativa considerada:** manter a validação comum e só citar o teste no tempo como ressalva. Descartada porque a validação comum superestima o resultado que importa para o negócio.

**O que o teste no tempo mostrou (notebooks 02 e 03):**
- **Achar os clientes de risco se sustenta:** 45,4% dos casos no top 10% no ano seguinte, contra 46,9% na validação comum, e 5,6 pontos acima da regra simples. O teste repetido um ano antes dá o mesmo resultado (46,5%, 5,1 pontos acima da regra).
- **O ganho em valor encolhe:** na fila por valor esperado, a validação comum mostrava o modelo 5,1 pontos acima da regra × valor com 10% da carteira; no ano seguinte, a diferença é de 0,1 ponto. O ganho que resiste está no topo da fila (3,3 pontos com 5% da carteira) e em clientes (item 22).
- **Mais histórico não ajuda:** treinar com dois anos (-1095 e -730) dá o mesmo resultado que treinar com um.
- **A carteira ficou estável, mas a taxa de risco caiu:** todos os PSI das variáveis e do score ficaram abaixo de 0,06, enquanto a taxa de risco caiu de 4,6% para 2,5% e 1,7%. O PSI não enxerga mudança no resultado.
- **As probabilidades sobem de nível no ano seguinte:** a calibração aprende a taxa do ano de treino. No teste, o modelo prevê 2,1% de risco médio para 1,7% reais. O valor esperado em risco total bateu com o real por compensação; no teste de um ano antes, ficou 40% acima.

**Consequência para a operação:** retreinar o modelo a cada ano com a carteira mais recente, monitorar a taxa de risco real junto com o PSI, recalibrar o nível das probabilidades quando a taxa mudar e tratar o valor esperado em risco como ordem de grandeza para o caixa.

## 24. Régua por custo e retorno

**Problema:** os cortes fixos da régua (contato para 10% da carteira, lembrete para os 20% seguintes) representavam uma equipe hipotética e não consideravam quanto cada ação custa nem quanto ela devolve.

**Regra:** cada cliente recebe a ação de maior retorno líquido esperado, ou nenhuma, se nenhuma se paga:

retorno líquido = valor de cada real no prazo × efeito da ação × valor esperado em risco do cliente − custo da ação

Renegociação continua só para quem teve atraso acima de 30 dias nos 6 meses antes do corte, e o desconto concedido sai do retorno dela. A posição na fila continua pelo valor esperado em risco.

**Premissas do cenário base:**
- **Lembrete:** 12 mensagens de utilidade no WhatsApp no ano, a R$ 0,035 cada (tabela da Meta para o Brasil, out/2026); 5% menos atrasos entre os clientes que atrasariam. Estudos de campo com lembretes de pagamento vão de nenhum efeito médio (Karlan, Morten e Zinman, Filipinas) a 7% a 9% mais pagamentos em dia (Cadena e Schoar, Uganda).
- **Contato:** 2 ligações efetivas, cada uma a R$ 14,29 (posição de atendimento de cobrança a cerca de R$ 9.000 por mês, segundo relatório da Belvo, e 630 contatos efetivos por mês); 15% menos atrasos. Nos estudos, o lembrete só funcionou quando era pessoal, com o nome do atendente.
- **Renegociação:** 3 contatos e 10% de desconto sobre o valor renegociado; 30% menos atrasos. Planos de pagamento aumentaram o pagamento de devedores em atraso num estudo da J-PAL.
- **Valor de cada real que deixa de atrasar:** 10%. Representa o custo de carregar o atraso, de cobrar depois e de perder parte do valor. É um parâmetro de negócio, definido pela empresa.

**Moeda:** os valores da base estão numa moeda não informada. Os custos em reais são convertidos pela parcela média: a parcela média dos contratos ativos no corte (20.684 na moeda da base) equivale à parcela média de empréstimo pessoal no Brasil (R$ 419,41, Serasa Experian, maio de 2024).

**Alternativa considerada:** manter os cortes fixos e só citar os custos. Descartada porque, com os custos de referência, o contato para 10% da carteira custa três vezes o que evita de atraso.

**Resultado, medido com o que de fato aconteceu (notebook 04):**
- **Cortes fixos:** retorno líquido de -15,4 milhões no cenário base (custo de 23,1 milhões para evitar atrasos que valem 7,6 milhões).
- **Custo e retorno com o modelo:** 2,6 milhões. Renegociação para 134 clientes (42,5% de atraso real), contato para 145 (28,3%), lembrete para 45.332 (29% da carteira e 72,3% do valor em risco) e monitoramento para o restante.
- **Custo e retorno com a regra simples × valor:** 2,3 milhões. O modelo rende 14% mais, e fica à frente nos três cenários.
- **Lembrete para todos:** 0,5 milhão.

**Sensibilidade:** três cenários (conservador, base e otimista) e cada premissa pela metade e em dobro. O contato pessoal nunca passa de 0,8% da carteira, e a régua por retorno supera os cortes fixos em todos os cenários. O que mais pesa é o valor de cada real no prazo e o efeito e o custo do lembrete.

**Limitação:** os efeitos são premissas de estudos de outros países, não medidas nesta carteira. A forma correta de medi-los é um teste A/B da régua, planejado para a etapa final do projeto.

## 25. Checagens de qualidade e testes automáticos no pipeline

**Problema:** as conferências do SQL só imprimiam números, e uma mudança num script podia quebrar uma regra sem ninguém perceber até o resultado final. A lógica da régua ficava dentro do notebook, sem teste.

**Regra:** o `run_pipeline.py` passou a parar no primeiro problema, em três pontos:
- **Antes do modelo**, `sql/07_quality_checks.sql` confere regras que precisam valer sempre (tipo "bloqueia"): cada parcela da raw vira exatamente uma linha na staging, nenhuma parcela sem contrato, nenhum código 365243 sobrando, as três datas de corte presentes, alvos em 0 e 1 (e o de 30 dias nunca sem o de 15), percentuais entre 0 e 1, nenhum valor negativo e a `client_base` igual ao corte -365. Números conhecidos da base, como as 1.152 parcelas sem pagamento e os 80 clientes sem valor previsto, aparecem como "alerta", sem parar o projeto.
- **Antes dos notebooks**, os testes automáticos de `tests/` (pytest) conferem as funções de `src/`: preparação das variáveis, métricas de captura, curva de ganho, PSI e a regra de decisão da régua.
- **No fim**, `sql/08_output_checks.sql` confere as tabelas do Power BI: um score e uma ação para cada cliente, probabilidades e decis nos intervalos certos, valor esperado em risco igual a probabilidade × valor previsto, posições da fila sem repetição, renegociação só para quem tem direito e monitoramento sem retorno esperado. Depois do painel, passou a conferir também as views do script 09 (ver item 26).

**Lógica da régua fora do notebook:** custos, efeitos, ponto de equilíbrio e a escolha da ação de cada cliente foram para `src/strategy.py`, onde são testados. O notebook 04 só chama as funções.

**Alternativa considerada:** uma ferramenta própria de qualidade de dados (como Great Expectations ou dbt tests). Descartada por acrescentar uma dependência e uma camada de configuração que o tamanho do projeto não justifica; as regras ficam em SQL, no mesmo banco, e são lidas por qualquer pessoa.

**Resultado:** na execução com os dados reais, as 11 regras do script 07, as 9 do script 08 e os 27 testes passaram, e os números do projeto ficaram iguais aos da execução anterior.

## 26. Painel no Power BI

**Problema:** o painel precisava contar a mesma história dos notebooks para quem não vai abrir código: quanto está em risco, para onde vai cada cliente, por que o modelo merece confiança e como é um cliente de perto.

**Regra:** cinco páginas, cada uma com uma pergunta no título.
- **Fonte:** duas views em `sql/09_powerbi_views.sql`, criadas depois dos notebooks. `analytics.pbi_cliente` junta, numa linha por cliente, a carteira do corte -365, o score, a ação da régua e o resultado real. `analytics.pbi_parcela` traz as parcelas dos contratos que já existiam no corte, com vencimento no ano antes e no ano depois. O Power BI só lê; nenhuma regra de negócio é recalculada no DAX.
- **Regra simples em decis:** a view calcula o decil da regra manual (% de atraso recente) para a página do modelo comparar as duas filas lado a lado, do mesmo jeito que no notebook.
- **Régua como trilho:** as quatro ações aparecem como estações, da mais leve à mais intensa, com o círculo proporcional ao valor que ficou em risco. A fila completa vem logo abaixo, filtrável por ação.
- **Ficha como carnê:** cada parcela é um canhoto colorido pela forma de pagamento (em dia, até 15 dias, mais de 15 dias, não paga), com 12 colunas antes e 12 depois do corte. As colunas foram desenhadas para o corte cair exatamente entre elas. A ação recomendada aparece como um carimbo, com a chance de atraso.
- **Ordem da parcela:** a numeração da base tem saltos (parcelas 101, 104 no meio de uma sequência de 1 a 20), então o carnê mostra a ordem da parcela no contrato pela data de vencimento.
- **Formato:** o projeto fica no repositório em PBIP, que guarda o modelo (TMDL) e o relatório (JSON) como texto, sem os dados. O arquivo .pbix, que carrega os dados, não vai para o GitHub, pelas regras da base.

**Partes interativas, com função:** cada animação responde a uma pergunta de gestão, em vez de só enfeitar.
- **Cofre com vazamento:** quanto do valor em risco a cobrança alcança conforme a capacidade da equipe (5% a 50% da carteira, do topo da fila). Usa a mesma fila do notebook e chega aos mesmos números (54,7% com 10%, 81,5% com 30%).
- **Simulador de premissas:** a régua é recalculada cliente a cliente no DAX, com os custos e efeitos de `src/strategy.py` e a parcela média da view `analytics.pbi_parametros`, para três valores de cada real no prazo e três níveis de efeito. É a forma de mostrar, dentro do painel, a sensibilidade que o notebook 04 mede. Uma medida confere que, na premissa base, a ação recalculada é igual à gravada pelo notebook para todos os clientes; o resultado aparece no próprio painel.
- **Estações clicáveis:** a régua é um segmentador com o desenho de cada estação, então clicar numa ação filtra a fila.
- **Carnê vivo e o porquê:** os canhotos aparecem na ordem do tempo e o carimbo entra no fim; embaixo, o retorno esperado das quatro ações para o cliente mostra por que a régua escolheu aquela.
- As animações são SVG gerados por medidas DAX. No PDF e nos prints aparecem paradas.

**Alternativa considerada:** importar as tabelas do banco e montar as junções no Power BI. Descartada para manter uma só fonte das regras: se a régua muda, a view muda junto e o painel acompanha sem retrabalho.

**Checagens:** o script 08 passou a conferir que a view de clientes tem exatamente a carteira e que nenhuma parcela cai fora das 24 colunas do carnê ou do lado errado do corte. Parcelas do mesmo contrato que dividem uma coluna (24.812, 0,9% do total, quando dois vencimentos caem no mesmo mês) aparecem como alerta.

## 27. Plano do teste A/B

**Problema:** a régua depende de três efeitos que vêm de estudos de outros países, e a sensibilidade do item 24 mostrou que eles mudam o resultado. Antes de virar regra, a régua precisa de um teste que os meça na própria carteira, e o teste precisa caber nela.

**Regra:** três testes, cada um onde a régua decide (plano completo em `docs/teste_ab.md`, números do notebook 05).
- **Lembrete contra nenhuma mensagem,** com controle de 20% dos clientes do lembrete. É a ação que mais clientes recebe e a que mais muda a régua com a premissa.
- **Contato contra lembrete,** entre os clientes com valor esperado em risco acima da metade do ponto de equilíbrio do contato (1.596). Mede o efeito além do lembrete exatamente onde a régua escolhe entre os dois.
- **Renegociação contra contato,** entre os elegíveis acima de um quarto do ponto de equilíbrio (465).
- **Métrica de decisão:** % de parcelas pagas com atraso por cliente no ano. **Métrica de confirmação:** taxa de atraso acima de 15 dias, o alvo.
- **Decisão definida antes:** o efeito medido substitui a premissa e a régua é recalculada; para o lembrete, o intervalo de 95% comparado ao ponto de equilíbrio (1,8%) decide entre manter, suspender ou somar outro ciclo.

**Por que a métrica contínua:** o alvo é raro no grupo do lembrete (3,2%). Para enxergar o efeito de 5% por ele, seriam 185 mil clientes por grupo, 8 vezes o grupo de um ano. O % de parcelas atrasadas varia por cliente em vez de ser sim ou não, e enxerga 4,9% com um controle de 9.066 clientes.

**Por que 20% de controle:** 50% enxergaria 3,9%, mas deixaria o dobro e meio de clientes sem uma ação que, pela premissa, se paga (832 mil contra 333 mil em retorno esperado). Com 10%, o menor efeito detectável sobe para 6,5%, acima da premissa.

**Alternativas consideradas:**
- **Testar o contato só entre os 145 clientes que já o recebem:** com metade para cada lado, só um efeito de 74% ou mais apareceria pela taxa de atraso. Além disso, responderia a uma pergunta menos útil do que "a partir de que valor vale ligar".
- **Decidir pela taxa de atraso acima de 15 dias:** exigiria anos de teste. Fica como confirmação, e com dois ciclos somados passa a ser medida diretamente.
- **Teste sequencial, com leituras mensais:** permitiria parar antes, mas o alvo só se completa no fim do período de previsão. Ficou a leitura única em 12 meses, com acompanhamento mensal só dos sinais de alerta.

**Limitação:** o plano supõe que a queda relativa nas duas métricas é parecida. A métrica de confirmação confere a direção; a equivalência só é medida com mais de um ciclo.
