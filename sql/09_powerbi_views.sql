-- Camada analytics: views que alimentam o Power BI.
-- Rodam depois dos notebooks, porque juntam a base por cliente com os scores (notebook 02)
-- e a régua (notebook 04). Ver docs/dicionario_de_dados.md.

USE collections_risk;
GO

-- Um cliente por linha: a carteira atual (corte -365), com score, ação da régua e resultado real
CREATE OR ALTER VIEW analytics.pbi_cliente AS
SELECT
    b.client_id,
    -- Régua
    r.priority_rank,
    r.collection_action,
    r.action_order,
    CAST(r.expected_net_return AS FLOAT)                          AS expected_net_return,
    CASE WHEN b.recent_max_days_late > 30 THEN 1 ELSE 0 END       AS eligible_renegotiation,
    -- Modelo
    s.risk_probability,
    s.risk_decile,
    CAST(s.expected_value_at_risk AS FLOAT)                       AS expected_value_at_risk,
    -- Regra simples (% de atraso recente, desempate pelo histórico), em decis, para comparar com o modelo
    NTILE(10) OVER (ORDER BY ISNULL(b.recent_pct_late, 0) + b.hist_pct_late / 1000 DESC, b.client_id) AS rule_decile,
    -- Valores do período de previsão
    CAST(b.scheduled_window_amount AS FLOAT)                      AS scheduled_window_amount,
    b.target_late_15,
    CAST(b.scheduled_window_amount * b.target_late_15 AS FLOAT)  AS actual_value_at_risk,
    -- Comportamento até o corte
    b.hist_contracts,
    b.hist_installments,
    CAST(b.hist_pct_late AS FLOAT)                                AS hist_pct_late,
    b.hist_max_days_late,
    CAST(b.recent_pct_late AS FLOAT)                              AS recent_pct_late,
    b.recent_max_days_late,
    b.open_overdue_installments,
    CAST(b.open_overdue_amount AS FLOAT)                          AS open_overdue_amount,
    b.active_contracts_at_cutoff,
    b.days_since_last_contract,
    CASE
        WHEN b.recent_pct_late IS NULL THEN N'Sem parcelas recentes'
        WHEN b.recent_pct_late = 0     THEN N'Nenhuma atrasada'
        WHEN b.recent_pct_late <= 0.10 THEN N'Até 10%'
        WHEN b.recent_pct_late <= 0.30 THEN N'De 10% a 30%'
        ELSE N'Mais de 30%'
    END AS recent_late_band,
    CASE
        WHEN b.recent_pct_late IS NULL THEN 5
        WHEN b.recent_pct_late = 0     THEN 1
        WHEN b.recent_pct_late <= 0.10 THEN 2
        WHEN b.recent_pct_late <= 0.30 THEN 3
        ELSE 4
    END AS recent_late_band_order,
    -- Cadastro (só para descrever a carteira; o modelo não usa)
    b.has_profile,
    b.age_years,
    b.income_type
FROM analytics.client_base AS b
INNER JOIN analytics.client_scores AS s
    ON s.client_id = b.client_id
INNER JOIN analytics.collection_strategy AS r
    ON r.client_id = b.client_id;
GO

-- Uma parcela por linha: as parcelas dos contratos existentes no corte, com vencimento no ano antes
-- e no ano depois do corte (dias -730 a -15). Alimenta a página de comportamento e o carnê da Ficha.
CREATE OR ALTER VIEW analytics.pbi_parcela AS
WITH all_installments AS (
    SELECT
        i.client_id,
        i.contract_id,
        i.installment_number,
        -- Ordem da parcela no contrato pela data de vencimento. A numeração da base tem saltos
        -- (parcelas 101, 104... no meio da sequência), então o carnê mostra esta ordem.
        ROW_NUMBER() OVER (PARTITION BY i.contract_id ORDER BY i.due_day, i.installment_number) AS installment_seq,
        i.contract_type,
        i.due_day,
        i.payment_day,
        CAST(i.amount_due AS FLOAT)  AS amount_due,
        CAST(i.amount_paid AS FLOAT) AS amount_paid,
        i.days_late,
        i.aging_bucket,
        i.aging_order
    FROM analytics.installment_status AS i
    INNER JOIN analytics.client_base AS b
        ON b.client_id = i.client_id
    INNER JOIN staging.contracts AS c
        ON c.contract_id = i.contract_id
    WHERE c.decision_day < -365
),
installments AS (
    SELECT *
    FROM all_installments
    WHERE due_day >= -730
      AND due_day < -15
),
contract_order AS (
    -- Linha do contrato no carnê: o contrato com o primeiro vencimento mais antigo fica em cima
    SELECT
        client_id,
        contract_id,
        DENSE_RANK() OVER (PARTITION BY client_id ORDER BY MIN(due_day), contract_id) AS carne_row
    FROM installments
    GROUP BY client_id, contract_id
)
SELECT
    i.client_id,
    i.contract_id,
    i.installment_number,
    i.installment_seq,
    i.contract_type,
    i.due_day,
    i.payment_day,
    i.amount_due,
    i.amount_paid,
    i.days_late,
    i.aging_bucket,
    i.aging_order,
    CASE WHEN i.due_day < -365 THEN N'Antes do corte' ELSE N'Depois do corte' END AS period,
    -- Coluna do canhoto no carnê: 12 colunas para o ano antes do corte (dias -730 a -366)
    -- e 12 para o ano depois (dias -365 a -16), para o corte cair exatamente entre a 11 e a 12
    CASE WHEN i.due_day < -365 THEN (i.due_day + 730) * 12 / 365
         ELSE 12 + (i.due_day + 365) * 12 / 350 END AS carne_col,
    CASE WHEN i.due_day < -365 THEN (i.due_day + 730) * 12 / 365 - 12
         ELSE (i.due_day + 365) * 12 / 350 END      AS relative_month,   -- -12 a -1 antes do corte, 0 a 11 depois
    o.carne_row,
    CASE
        WHEN i.days_late IS NULL THEN N'Não paga'
        WHEN i.days_late <= 0    THEN N'Em dia'
        WHEN i.days_late <= 15   THEN N'Até 15 dias'
        ELSE N'Mais de 15 dias'
    END AS payment_status,
    CASE
        WHEN i.days_late IS NULL THEN 4
        WHEN i.days_late <= 0    THEN 1
        WHEN i.days_late <= 15   THEN 2
        ELSE 3
    END AS payment_status_order
FROM installments AS i
INNER JOIN contract_order AS o
    ON o.client_id = i.client_id
   AND o.contract_id = i.contract_id;
GO

-- Uma linha com os parâmetros da régua que o painel usa para recalcular as ações nos simuladores.
-- A parcela média é a mesma do notebook 04: contratos ativos no corte -365, com parcela a vencer depois dele.
CREATE OR ALTER VIEW analytics.pbi_parametros AS
SELECT
    AVG(CAST(installment_amount AS FLOAT))          AS parcela_media,
    AVG(CAST(installment_amount AS FLOAT)) / 419.41 AS unidades_por_real   -- parcela média de R$ 419,41 (Serasa, mai/2024)
FROM staging.contracts
WHERE decision_day < -365
  AND installment_amount > 0
  AND term_installments > 0
  AND first_due_day IS NOT NULL
  AND first_due_day + 30 * (term_installments - 1) >= -365;
GO

-- Conferência: tamanho das views
SELECT N'pbi_cliente' AS view_name, COUNT(*) AS linhas FROM analytics.pbi_cliente
UNION ALL
SELECT N'pbi_parcela', COUNT(*) FROM analytics.pbi_parcela
UNION ALL
SELECT N'pbi_parametros', COUNT(*) FROM analytics.pbi_parametros;
GO
