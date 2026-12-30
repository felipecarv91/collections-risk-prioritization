-- Camada analytics: base por cliente para o modelo e para o painel.
-- Uma linha por cliente, com:
--   1. comportamento de pagamento até a data de corte (o que o modelo pode olhar);
--   2. situação da carteira no dia do corte, calculada pelas condições dos contratos;
--   3. dados cadastrais;
--   4. resultado no período de previsão (o que o modelo tenta prever).
--
-- A base é uma fotografia da carteira numa data de corte. O procedimento
-- analytics.build_client_snapshot recebe o corte como parâmetro e grava a fotografia
-- em analytics.client_snapshot. São três cortes, com um ano entre eles:
--   -1095 e -730: o passado, usado para validar o modelo fora do tempo (notebook 03);
--   -365: o corte do projeto, copiado para analytics.client_base (modelo, régua e painel).
--
-- Período de previsão: do corte até 350 dias depois (no corte -365, do dia -365 ao dia -15;
-- as parcelas dos últimos 15 dias ficam de fora: não houve tempo de observar atraso).
-- Cliente em risco: pelo menos uma parcela do período quitada com mais de 15 dias de atraso,
-- ou não paga. O período considera só contratos que já existiam no dia do corte.
-- Ver docs/decisoes.md, itens 12, 13, 15 e 23.

USE collections_risk;
GO

DROP TABLE IF EXISTS analytics.client_base;
DROP TABLE IF EXISTS analytics.client_snapshot;

-- Tipos declarados aqui, e não herdados da consulta, para as três fotografias ficarem iguais
CREATE TABLE analytics.client_snapshot (
    cutoff_day                    INT            NOT NULL,
    client_id                     INT            NOT NULL,
    -- Histórico até o corte
    hist_contracts                INT,
    hist_installments             INT,
    hist_amount_due               DECIMAL(18, 2),
    hist_pct_late                 DECIMAL(6, 4),
    hist_pct_late_15              DECIMAL(6, 4),
    hist_max_days_late            INT,
    hist_avg_days_late            DECIMAL(8, 2),
    hist_pct_split_payment        DECIMAL(6, 4),
    recent_installments           INT,
    recent_pct_late               DECIMAL(6, 4),
    recent_max_days_late          INT,
    open_overdue_installments     INT,
    open_overdue_amount           DECIMAL(18, 2),
    -- Carteira no dia do corte
    active_contracts_at_cutoff    INT,
    scheduled_amount_after_cutoff DECIMAL(18, 2),
    scheduled_window_amount       DECIMAL(18, 2),
    days_since_last_contract      INT,
    contracts_last_year           INT,
    -- Cadastro
    has_profile                   INT,
    income                        DECIMAL(18, 2),
    age_years                     INT,
    years_employed                DECIMAL(5, 1),
    no_current_job                INT,
    income_type                   VARCHAR(50),
    education_level               VARCHAR(50),
    region_rating                 INT,
    -- Período de previsão
    window_installments           INT,
    window_amount_due             DECIMAL(18, 2),
    target_late_15                INT,
    target_late_30                INT,
    CONSTRAINT pk_analytics_client_snapshot PRIMARY KEY (cutoff_day, client_id)
);
GO

CREATE OR ALTER PROCEDURE analytics.build_client_snapshot
    @cutoff_day INT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @window_end   INT = @cutoff_day + 350;  -- fim do período de previsão
    DECLARE @recent_start INT = @cutoff_day - 180;  -- início dos 6 meses anteriores ao corte
    DECLARE @late_limit   INT = 15;                 -- dias de atraso que definem o risco

    -- Os dados terminam no dia 0. O período de previsão precisa acabar até o dia -15,
    -- para que toda parcela do período tenha tido 15 dias para ser paga.
    IF @window_end > -15
        THROW 50001, N'Corte recente demais: o período de previsão passaria do dia -15.', 1;

    -- Rodar o mesmo corte duas vezes substitui a fotografia anterior, sem duplicar
    DELETE FROM analytics.client_snapshot WHERE cutoff_day = @cutoff_day;

    WITH installments AS (
        SELECT
            contract_id,
            client_id,
            due_day,
            payment_day,
            amount_due,
            n_payments,
            -- Atraso como era visto no dia do corte. Parcela vencida antes do corte e paga depois
            -- dele estava em aberto no corte: o atraso conta só até o corte, para não usar o futuro.
            CASE
                WHEN n_payments = 0 OR payment_day >= @cutoff_day THEN @cutoff_day - due_day
                ELSE payment_day - due_day
            END AS days_late_at_cutoff,
            -- Atraso final, usado só no período de previsão. Parcela não paga conta como o pior caso.
            CASE
                WHEN n_payments = 0 THEN 9999
                ELSE payment_day - due_day
            END AS days_late_final
        FROM staging.installments
        WHERE amount_due > 0
    ),
    history AS (
        -- Comportamento até o corte
        SELECT
            client_id,
            COUNT(DISTINCT contract_id)                                            AS hist_contracts,
            COUNT(*)                                                               AS hist_installments,
            SUM(amount_due)                                                        AS hist_amount_due,
            AVG(CASE WHEN days_late_at_cutoff > 0 THEN 1.0 ELSE 0 END)             AS hist_pct_late,
            AVG(CASE WHEN days_late_at_cutoff > @late_limit THEN 1.0 ELSE 0 END)   AS hist_pct_late_15,
            MAX(days_late_at_cutoff)                                               AS hist_max_days_late,
            AVG(CAST(days_late_at_cutoff AS FLOAT))                                AS hist_avg_days_late,
            AVG(CASE WHEN n_payments > 1 AND payment_day < @cutoff_day THEN 1.0 ELSE 0 END) AS hist_pct_split_payment,
            -- Últimos 6 meses antes do corte: o atraso recente costuma dizer mais que o antigo
            SUM(CASE WHEN due_day >= @recent_start THEN 1 ELSE 0 END)              AS recent_installments,
            AVG(CASE WHEN due_day >= @recent_start
                     THEN CASE WHEN days_late_at_cutoff > 0 THEN 1.0 ELSE 0 END END) AS recent_pct_late,
            MAX(CASE WHEN due_day >= @recent_start THEN days_late_at_cutoff END)   AS recent_max_days_late,
            -- Parcelas vencidas e ainda sem pagamento no dia do corte
            SUM(CASE WHEN n_payments = 0 OR payment_day >= @cutoff_day THEN 1 ELSE 0 END) AS open_overdue_installments,
            SUM(CASE WHEN n_payments = 0 OR payment_day >= @cutoff_day THEN amount_due ELSE 0 END) AS open_overdue_amount
        FROM installments
        WHERE due_day < @cutoff_day
        GROUP BY client_id
    ),
    contract_schedule AS (
        -- Calendário de cada contrato como era conhecido no dia do corte, pelas condições do contrato:
        -- a parcela k vence em first_due_day + 30 * (k - 1), para k de 1 até o prazo.
        -- due_before_x = quantas parcelas vencem antes do dia x (limitado entre 0 e o prazo).
        SELECT
            client_id,
            decision_day,
            installment_amount,
            term_installments,
            CASE
                WHEN first_due_day IS NULL OR term_installments IS NULL OR term_installments <= 0 THEN NULL
                ELSE term_installments - due.due_before_cutoff
            END AS remaining_after_cutoff,
            CASE
                WHEN first_due_day IS NULL OR term_installments IS NULL OR term_installments <= 0 THEN NULL
                ELSE due.due_before_window_end - due.due_before_cutoff
            END AS installments_in_window
        FROM staging.contracts
        CROSS APPLY (
            SELECT
                CASE
                    WHEN first_due_day >= @cutoff_day THEN 0
                    WHEN CEILING((@cutoff_day - first_due_day) / 30.0) > term_installments THEN term_installments
                    ELSE CAST(CEILING((@cutoff_day - first_due_day) / 30.0) AS INT)
                END AS due_before_cutoff,
                CASE
                    WHEN first_due_day >= @window_end THEN 0
                    WHEN CEILING((@window_end - first_due_day) / 30.0) > term_installments THEN term_installments
                    ELSE CAST(CEILING((@window_end - first_due_day) / 30.0) AS INT)
                END AS due_before_window_end
        ) AS due
        WHERE decision_day < @cutoff_day
    ),
    portfolio AS (
        -- Situação da carteira do cliente no dia do corte
        SELECT
            client_id,
            SUM(CASE WHEN remaining_after_cutoff > 0 THEN 1 ELSE 0 END)                 AS active_contracts_at_cutoff,
            SUM(CASE WHEN remaining_after_cutoff > 0
                     THEN remaining_after_cutoff * installment_amount ELSE 0 END)         AS scheduled_amount_after_cutoff,
            SUM(CASE WHEN installments_in_window > 0
                     THEN installments_in_window * installment_amount ELSE 0 END)         AS scheduled_window_amount,
            MIN(@cutoff_day - decision_day)                                                   AS days_since_last_contract,
            SUM(CASE WHEN decision_day >= @cutoff_day - 365 THEN 1 ELSE 0 END)                AS contracts_last_year
        FROM contract_schedule
        GROUP BY client_id
    ),
    prediction_window AS (
        -- Resultado no período de previsão.
        -- Só entram contratos que já existiam no dia do corte: a pergunta é
        -- "da carteira atual, quem vai atrasar?". Contratos abertos depois do corte
        -- não eram conhecidos e não podem ser cobrados do modelo (ver docs/decisoes.md, item 15).
        SELECT
            i.client_id,
            COUNT(*)               AS window_installments,
            SUM(i.amount_due)      AS window_amount_due,
            MAX(i.days_late_final) AS window_max_days_late
        FROM installments AS i
        INNER JOIN staging.contracts AS c
            ON c.contract_id = i.contract_id
        WHERE i.due_day >= @cutoff_day
          AND i.due_day < @window_end
          AND c.decision_day < @cutoff_day
        GROUP BY i.client_id
    )
    INSERT INTO analytics.client_snapshot (
            cutoff_day, client_id, hist_contracts, hist_installments, hist_amount_due, hist_pct_late,
            hist_pct_late_15, hist_max_days_late, hist_avg_days_late, hist_pct_split_payment,
            recent_installments, recent_pct_late, recent_max_days_late, open_overdue_installments,
            open_overdue_amount, active_contracts_at_cutoff, scheduled_amount_after_cutoff,
            scheduled_window_amount, days_since_last_contract, contracts_last_year, has_profile,
            income, age_years, years_employed, no_current_job, income_type, education_level,
            region_rating, window_installments, window_amount_due, target_late_15, target_late_30
    )
    SELECT
        @cutoff_day AS cutoff_day,
        h.client_id,
        -- Histórico
        h.hist_contracts,
        h.hist_installments,
        CAST(h.hist_amount_due AS DECIMAL(18, 2))          AS hist_amount_due,
        CAST(h.hist_pct_late AS DECIMAL(6, 4))             AS hist_pct_late,
        CAST(h.hist_pct_late_15 AS DECIMAL(6, 4))          AS hist_pct_late_15,
        h.hist_max_days_late,
        CAST(h.hist_avg_days_late AS DECIMAL(8, 2))        AS hist_avg_days_late,
        CAST(h.hist_pct_split_payment AS DECIMAL(6, 4))    AS hist_pct_split_payment,
        h.recent_installments,
        CAST(h.recent_pct_late AS DECIMAL(6, 4))           AS recent_pct_late,
        h.recent_max_days_late,
        h.open_overdue_installments,
        CAST(h.open_overdue_amount AS DECIMAL(18, 2))      AS open_overdue_amount,
        -- Carteira no dia do corte (pelas condições dos contratos)
        ISNULL(p.active_contracts_at_cutoff, 0)            AS active_contracts_at_cutoff,
        CAST(ISNULL(p.scheduled_amount_after_cutoff, 0) AS DECIMAL(18, 2)) AS scheduled_amount_after_cutoff,
        CAST(ISNULL(p.scheduled_window_amount, 0) AS DECIMAL(18, 2))       AS scheduled_window_amount,
        p.days_since_last_contract,
        ISNULL(p.contracts_last_year, 0)                   AS contracts_last_year,
        -- Cadastro (vazio para clientes do arquivo de teste do Kaggle, que não tem cadastro carregado)
        CASE WHEN c.client_id IS NULL THEN 0 ELSE 1 END    AS has_profile,
        c.income,
        c.age_years,
        c.years_employed,
        c.no_current_job,
        c.income_type,
        c.education_level,
        c.region_rating,
        -- Período de previsão (o modelo não vê estas colunas)
        w.window_installments,
        CAST(w.window_amount_due AS DECIMAL(18, 2))        AS window_amount_due,
        CASE WHEN w.window_max_days_late > @late_limit THEN 1 ELSE 0 END AS target_late_15,
        CASE WHEN w.window_max_days_late > 30 THEN 1 ELSE 0 END          AS target_late_30
    FROM history AS h
    INNER JOIN prediction_window AS w
        ON w.client_id = h.client_id
    LEFT JOIN portfolio AS p
        ON p.client_id = h.client_id
    LEFT JOIN staging.clients AS c
        ON c.client_id = h.client_id;
END;
GO

-- Um ano entre os cortes: o resultado de um corte é conhecido até o corte seguinte.
-- Exemplo: o período do corte -730 termina no dia -380, e uma parcela ainda sem pagamento
-- no dia -365 já passou de 15 dias de atraso. Por isso dá para treinar no corte -730
-- e aplicar o modelo no corte -365 sem usar nada que só se saberia depois.
EXEC analytics.build_client_snapshot @cutoff_day = -1095;
EXEC analytics.build_client_snapshot @cutoff_day = -730;
EXEC analytics.build_client_snapshot @cutoff_day = -365;
GO

-- Base do projeto: a fotografia do corte -365, com as mesmas colunas de antes
SELECT
    client_id,
    hist_contracts,
    hist_installments,
    hist_amount_due,
    hist_pct_late,
    hist_pct_late_15,
    hist_max_days_late,
    hist_avg_days_late,
    hist_pct_split_payment,
    recent_installments,
    recent_pct_late,
    recent_max_days_late,
    open_overdue_installments,
    open_overdue_amount,
    active_contracts_at_cutoff,
    scheduled_amount_after_cutoff,
    scheduled_window_amount,
    days_since_last_contract,
    contracts_last_year,
    has_profile,
    income,
    age_years,
    years_employed,
    no_current_job,
    income_type,
    education_level,
    region_rating,
    window_installments,
    window_amount_due,
    target_late_15,
    target_late_30
INTO analytics.client_base
FROM analytics.client_snapshot
WHERE cutoff_day = -365;

ALTER TABLE analytics.client_base ADD CONSTRAINT pk_analytics_client_base PRIMARY KEY (client_id);
GO

-- Conferência por corte: tamanho da carteira, taxa de risco e valor previsto
SELECT
    cutoff_day                                                     AS corte,
    COUNT(*)                                                       AS clientes,
    SUM(target_late_15)                                            AS em_risco_15,
    CAST(100.0 * SUM(target_late_15) / COUNT(*) AS DECIMAL(5, 2))  AS pct_risco_15,
    CAST(SUM(scheduled_window_amount) AS DECIMAL(18, 0))           AS valor_previsto_no_corte,
    CAST(SUM(scheduled_window_amount) / NULLIF(SUM(window_amount_due), 0) AS DECIMAL(6, 3)) AS razao_previsto_cobrado
FROM analytics.client_snapshot
GROUP BY cutoff_day
ORDER BY cutoff_day;

-- Quantos clientes do corte -365 já estavam na carteira um ano antes (corte -730)
SELECT
    COUNT(*)                                                 AS clientes_corte_365,
    SUM(CASE WHEN p.client_id IS NOT NULL THEN 1 ELSE 0 END) AS tambem_no_corte_730
FROM analytics.client_snapshot AS s
LEFT JOIN analytics.client_snapshot AS p
    ON p.client_id = s.client_id
   AND p.cutoff_day = -730
WHERE s.cutoff_day = -365;

-- Conferência da base do projeto (corte -365)
SELECT
    COUNT(*)                                                    AS clientes,
    SUM(target_late_15)                                         AS em_risco_15,
    CAST(100.0 * SUM(target_late_15) / COUNT(*) AS DECIMAL(5, 2)) AS pct_risco_15,
    SUM(target_late_30)                                         AS em_risco_30,
    SUM(has_profile)                                            AS com_cadastro
FROM analytics.client_base;

-- Conferência do calendário previsto: o valor previsto no corte deve ficar próximo do cobrado de fato
SELECT
    SUM(CASE WHEN scheduled_window_amount = 0 THEN 1 ELSE 0 END)           AS clientes_sem_valor_previsto,
    CAST(SUM(scheduled_window_amount) AS DECIMAL(18, 0))                   AS valor_previsto_no_corte,
    CAST(SUM(window_amount_due) AS DECIMAL(18, 0))                         AS valor_cobrado_de_fato,
    CAST(SUM(scheduled_window_amount) / SUM(window_amount_due) AS DECIMAL(6, 3)) AS razao_previsto_cobrado,
    CAST(SUM(CASE WHEN target_late_15 = 1 THEN scheduled_window_amount END)
         / NULLIF(SUM(CASE WHEN target_late_15 = 1 THEN window_amount_due END), 0) AS DECIMAL(6, 3)) AS razao_clientes_em_risco,
    SUM(CASE WHEN open_overdue_installments > 0 THEN 1 ELSE 0 END)         AS clientes_com_parcela_em_aberto_no_corte,
    AVG(CAST(active_contracts_at_cutoff AS FLOAT))                         AS media_contratos_ativos
FROM analytics.client_base;
GO
