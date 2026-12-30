# Dicionário de dados

Tabelas e colunas usadas no projeto, com o nome original da base Home Credit e o nome adotado na camada tratada do SQL Server. Colunas que não aparecem aqui não são usadas.

## Convenções

- **Datas relativas:** a base não traz datas de calendário. Toda data é o número de dias em relação ao pedido atual do cliente. Valores negativos estão no passado (`-365` = um ano antes do pedido).
- **Dias de atraso:** `payment_day - due_day`. Positivo é atraso, zero é pagamento no vencimento, negativo é pagamento antecipado.
- **Valores monetários:** a base não informa a moeda. Os valores são tratados como unidades monetárias, sem conversão.
- **Nomes:** a camada bruta mantém os nomes originais. A camada tratada usa nomes em inglês, em minúsculas e com `_`.

## installments_payments (parcelas)

Histórico de pagamento das parcelas dos contratos. É a tabela central do projeto.

Na camada staging (`staging.installments`), as linhas são consolidadas em uma por parcela, com duas colunas a mais: `n_payments` (quantidade de pagamentos) e `n_versions` (quantidade de versões do calendário). A regra de consolidação está em `sql/04_staging_installments.sql`.

- **Uma linha:** um pagamento de uma parcela. Uma parcela paga em partes aparece em mais de uma linha.
- **Total:** 13.605.401 linhas.
- **Liga com:** `contracts` por `contract_id` e `clients` por `client_id`.

| Original | Nome no projeto | Descrição |
| --- | --- | --- |
| `SK_ID_PREV` | `contract_id` | Identificador do contrato |
| `SK_ID_CURR` | `client_id` | Identificador do cliente |
| `NUM_INSTALMENT_VERSION` | `calendar_version` | Versão do calendário de parcelas; muda quando algum parâmetro do calendário é alterado (0 indica cartão de crédito) |
| `NUM_INSTALMENT_NUMBER` | `installment_number` | Número da parcela |
| `DAYS_INSTALMENT` | `due_day` | Dia do vencimento (relativo) |
| `DAYS_ENTRY_PAYMENT` | `payment_day` | Dia em que o pagamento foi feito (relativo) |
| `AMT_INSTALMENT` | `amount_due` | Valor devido na parcela |
| `AMT_PAYMENT` | `amount_paid` | Valor efetivamente pago |

**Observação:** 2.905 linhas não têm data nem valor de pagamento. São parcelas registradas sem pagamento, tratadas na fase de SQL.

## previous_application (contratos)

Contratos do cliente na Home Credit.

- **Uma linha:** um contrato (ou pedido de contrato).
- **Total:** 1.670.214 linhas. Após o recorte do projeto (aprovados, sem crédito rotativo), ficam só os empréstimos em dinheiro e as compras parceladas aprovadas.
- **Liga com:** `installments` por `contract_id` e `clients` por `client_id`.

| Original | Nome no projeto | Descrição |
| --- | --- | --- |
| `SK_ID_PREV` | `contract_id` | Identificador do contrato |
| `SK_ID_CURR` | `client_id` | Identificador do cliente |
| `NAME_CONTRACT_TYPE` | `contract_type` | Tipo: empréstimo em dinheiro, compra parcelada ou crédito rotativo |
| `NAME_CONTRACT_STATUS` | (filtro) | Situação: aprovado, cancelado, recusado ou oferta não usada. Usada só no recorte; a camada staging guarda apenas os aprovados |
| `AMT_CREDIT` | `credit_amount` | Valor financiado |
| `AMT_ANNUITY` | `installment_amount` | Valor da parcela prevista no contrato |
| `AMT_DOWN_PAYMENT` | `down_payment` | Valor de entrada |
| `CNT_PAYMENT` | `term_installments` | Prazo em número de parcelas |
| `DAYS_DECISION` | `decision_day` | Dia da aprovação ou recusa (relativo) |
| `DAYS_FIRST_DUE` | `first_due_day` | Dia do primeiro vencimento (relativo) |
| `DAYS_LAST_DUE` | `last_due_day` | Dia do último vencimento (relativo) |

**Observação:** `DAYS_LAST_DUE` também usa o código 365243 em parte dos contratos, no lugar de uma data real. O tratamento é o mesmo do tempo de emprego, na fase de SQL.

## application_train (clientes)

Dados cadastrais do cliente no momento do pedido atual.

- **Uma linha:** um cliente.
- **Total:** 307.511 linhas.
- **Liga com:** `installments` e `contracts` por `client_id`.

| Original | Nome no projeto | Descrição |
| --- | --- | --- |
| `SK_ID_CURR` | `client_id` | Identificador do cliente |
| `AMT_INCOME_TOTAL` | `income` | Renda declarada |
| `DAYS_BIRTH` | `age_years` | Idade em anos, calculada a partir do dia de nascimento relativo |
| `DAYS_EMPLOYED` | `years_employed` | Tempo no emprego atual, em anos. Vazio para quem não tem emprego atual |
| `DAYS_EMPLOYED` | `no_current_job` | 1 quando o cliente não tem emprego atual (código 365243), 0 nos demais casos |
| `NAME_INCOME_TYPE` | `income_type` | Tipo de renda (assalariado, aposentado, empresário etc.) |
| `NAME_EDUCATION_TYPE` | `education_level` | Escolaridade |
| `REGION_RATING_CLIENT` | `region_rating` | Nota da região onde o cliente mora (1, 2 ou 3) |

**Observação:** 55.374 clientes têm `DAYS_EMPLOYED` igual a 365243, valor que não representa uma data real (equivale a mais de mil anos no futuro). É um código para quem não tem emprego atual, tratado na fase de SQL.

**Fora do projeto:** sexo (`CODE_GENDER`) e estado civil (`NAME_FAMILY_STATUS`), por serem variáveis sensíveis, e `TARGET`, porque o projeto constrói o próprio alvo. Ver `docs/decisoes.md`.

## Camada analytics (usada pelo Power BI)

As tabelas do Power BI se ligam por `client_id`: `client_base`, `client_scores` e `collection_strategy` têm uma linha por cliente; a view `installment_status` tem uma linha por parcela. A tabela `client_snapshot` é usada pelos notebooks do modelo.

### analytics.client_snapshot

Criada em `sql/05_analytics_client_base.sql` pelo procedimento `analytics.build_client_snapshot`, que recebe a data de corte como parâmetro. Guarda a base por cliente em três datas de corte, com um ano entre elas (ver `docs/decisoes.md`, item 23):

| Corte | Período de previsão | Clientes | Uso |
| --- | --- | --- | --- |
| -1095 | -1095 a -745 | 72.142 | Repetição do teste um ano antes (notebook 03) |
| -730 | -730 a -380 | 110.668 | Treino do modelo e análise exploratória |
| -365 | -365 a -15 | 156.333 | Teste do modelo e carteira atual (copiada para `client_base`) |

Chave primária: (`cutoff_day`, `client_id`). As colunas são as mesmas de `client_base`, mais `cutoff_day` (a data de corte da linha). Em cada corte, o período de previsão vai do corte até 350 dias depois, e os 6 meses "recentes" são os 180 dias antes do corte.

### analytics.client_base

Criada em `sql/05_analytics_client_base.sql`, como cópia do corte -365 de `client_snapshot`: a carteira atual, usada no teste do modelo, na régua e no Power BI. Período de previsão do dia -365 ao dia -15 (ver `docs/decisoes.md`, itens 12, 13 e 15). Só entram clientes com parcelas antes do corte e no período de previsão: 156.333 clientes.

| Coluna | Descrição |
| --- | --- |
| `client_id` | Identificador do cliente (chave primária) |
| `hist_contracts` | Contratos com parcelas vencidas antes do corte |
| `hist_installments` | Parcelas vencidas antes do corte |
| `hist_amount_due` | Valor devido somado dessas parcelas |
| `hist_pct_late` | % das parcelas com algum atraso, como era visto no dia do corte |
| `hist_pct_late_15` | % das parcelas com mais de 15 dias de atraso no corte |
| `hist_max_days_late` | Maior atraso no corte, em dias (parcela em aberto conta até o dia do corte) |
| `hist_avg_days_late` | Atraso médio no corte, em dias (negativo é pagamento antecipado) |
| `hist_pct_split_payment` | % das parcelas pagas em mais de um pagamento antes do corte |
| `recent_installments` | Parcelas vencidas nos 6 meses antes do corte (dias -545 a -366) |
| `recent_pct_late` | % dessas parcelas com algum atraso. Vazio para quem não teve parcelas recentes |
| `recent_max_days_late` | Maior atraso nessas parcelas. Vazio para quem não teve parcelas recentes |
| `open_overdue_installments` | Parcelas vencidas antes do corte e ainda sem pagamento no dia do corte |
| `open_overdue_amount` | Valor dessas parcelas em aberto |
| `active_contracts_at_cutoff` | Contratos com parcelas a vencer depois do corte, pelas condições do contrato |
| `scheduled_amount_after_cutoff` | Saldo a vencer depois do corte (parcelas restantes × valor da parcela) |
| `scheduled_window_amount` | Valor previsto para vencer no período de previsão, pelas condições dos contratos existentes no corte. É o valor a receber usado na fila de cobrança (item 22 de `docs/decisoes.md`) |
| `days_since_last_contract` | Dias entre a decisão do contrato mais recente e o corte |
| `contracts_last_year` | Contratos com decisão no ano anterior ao corte |
| `has_profile` | 1 quando o cliente tem cadastro em `application_train`, 0 quando não tem |
| `income`, `age_years`, `years_employed`, `no_current_job`, `income_type`, `education_level`, `region_rating` | Cadastro, como em `staging.clients`. Vazio quando `has_profile = 0` |
| `window_installments` | Parcelas no período de previsão, só de contratos existentes no corte |
| `window_amount_due` | Valor cobrado de fato no período. Usado só como conferência do valor previsto (item 22 de `docs/decisoes.md`) |
| `target_late_15` | 1 quando alguma parcela do período foi paga com mais de 15 dias de atraso ou não foi paga |
| `target_late_30` | O mesmo, com o limite de 30 dias (análise de sensibilidade) |

### analytics.client_scores

Gravada pelo notebook 02. Os scores são da carteira atual (corte -365), dados por um modelo treinado só com a carteira do ano anterior (corte -730).

| Coluna | Descrição |
| --- | --- |
| `client_id` | Identificador do cliente (chave primária) |
| `risk_probability` | Probabilidade calibrada de atraso acima de 15 dias no período de previsão. Calibrada no ano de treino, quando a taxa de risco era maior; por isso fica acima da taxa real (ver `docs/decisoes.md`, item 23) |
| `expected_value_at_risk` | `risk_probability × scheduled_window_amount` (valor previsto no corte) |
| `risk_decile` | Decil de risco pela probabilidade: 1 são os 10% de maior risco |

### analytics.collection_strategy

Gravada pelo notebook 04.

| Coluna | Descrição |
| --- | --- |
| `client_id` | Identificador do cliente (chave primária) |
| `priority_rank` | Posição na fila de cobrança, ordenada pelo valor esperado em risco (1 = primeiro) |
| `collection_action` | Renegociação, Contato, Lembrete ou Monitoramento: a ação de maior retorno líquido esperado para o cliente (ver `docs/decisoes.md`, item 24) |
| `expected_net_return` | Retorno líquido esperado da ação, na moeda da base: valor de cada real no prazo × efeito da ação × valor esperado em risco − custo da ação. Zero no monitoramento |
| `action_order` | Ordem da ação, de 1 (Renegociação) a 4 (Monitoramento), para o Power BI ordenar |

### analytics.installment_status (view)

Criada em `sql/06_analytics_installment_status.sql`. Uma linha por parcela com valor devido maior que zero, no histórico completo (sem data de corte).

| Coluna | Descrição |
| --- | --- |
| `contract_id`, `client_id`, `installment_number` | Identificação da parcela |
| `contract_type` | Empréstimo em dinheiro ou compra parcelada |
| `due_day`, `payment_day` | Vencimento e último pagamento, em dias relativos |
| `amount_due`, `amount_paid` | Valor devido e valor pago |
| `n_payments`, `paid_in_parts` | Quantidade de pagamentos e indicador de pagamento em partes |
| `days_late` | Dias de atraso. Vazio para parcela não paga |
| `amount_status` | Quitada, Quitada parcialmente ou Não paga (ver `docs/decisoes.md`, item 11) |
| `timing_status` | Antecipada, No dia, Atrasada ou Não paga |
| `aging_bucket`, `aging_order` | Faixa de atraso e a ordem dela, para o Power BI ordenar as faixas |

### analytics.pbi_cliente (view)

Criada em `sql/09_powerbi_views.sql`, depois dos notebooks. Uma linha por cliente da carteira atual (corte -365); é a tabela Clientes do painel.

| Coluna | Descrição |
| --- | --- |
| `client_id` | Identificador do cliente |
| `priority_rank`, `collection_action`, `action_order`, `expected_net_return` | Posição na fila, ação da régua, ordem da ação e retorno líquido esperado (de `collection_strategy`) |
| `eligible_renegotiation` | 1 se o cliente teve atraso acima de 30 dias nos 6 meses antes do corte |
| `risk_probability`, `risk_decile`, `expected_value_at_risk` | Probabilidade, decil e valor esperado em risco (de `client_scores`) |
| `rule_decile` | Decil da regra simples: % de parcelas atrasadas nos 6 meses antes do corte, com desempate pelo histórico (1 = maior atraso) |
| `scheduled_window_amount`, `target_late_15`, `actual_value_at_risk` | Valor previsto, se atrasou mais de 15 dias no ano seguinte e o valor previsto de quem atrasou |
| `hist_*`, `recent_*`, `open_overdue_*`, `active_contracts_at_cutoff`, `days_since_last_contract` | Comportamento até o corte (ver `client_base`) |
| `recent_late_band`, `recent_late_band_order` | Faixa do % de atraso recente (Nenhuma atrasada, Até 10%, De 10% a 30%, Mais de 30%, Sem parcelas recentes) e a ordem dela |
| `has_profile`, `age_years`, `income_type` | Cadastro, só para descrever a carteira |

### analytics.pbi_parcela (view)

Criada em `sql/09_powerbi_views.sql`. Uma linha por parcela dos contratos que já existiam no corte (pedido antes do dia -365), com vencimento entre os dias -730 e -15; é a tabela Parcelas do painel.

| Coluna | Descrição |
| --- | --- |
| `client_id`, `contract_id`, `installment_number` | Identificação da parcela, com a numeração original da base |
| `installment_seq` | Ordem da parcela no contrato pela data de vencimento, mostrada no carnê (ver `docs/decisoes.md`, item 26) |
| `contract_type`, `due_day`, `payment_day`, `amount_due`, `amount_paid`, `days_late`, `aging_bucket`, `aging_order` | Como em `installment_status` |
| `period` | Antes do corte ou Depois do corte |
| `carne_col` | Coluna do canhoto no carnê: 0 a 11 no ano antes do corte, 12 a 23 no ano depois |
| `relative_month` | Mês em relação ao corte: -12 a -1 antes, 0 a 11 depois |
| `carne_row` | Linha do contrato no carnê do cliente: o contrato com o primeiro vencimento mais antigo fica em cima |
| `payment_status`, `payment_status_order` | Em dia, Até 15 dias, Mais de 15 dias ou Não paga, e a ordem |

### analytics.pbi_parametros (view)

Criada em `sql/09_powerbi_views.sql`. Uma linha com os parâmetros que o painel usa para recalcular a régua nos simuladores.

| Coluna | Descrição |
| --- | --- |
| `parcela_media` | Parcela média dos contratos ativos no corte -365, na moeda da base (mesma conta do notebook 04) |
| `unidades_por_real` | Parcela média ÷ R$ 419,41: quantas unidades da base equivalem a 1 real, para converter os custos das ações |
