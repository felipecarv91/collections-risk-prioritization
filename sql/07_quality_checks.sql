-- Checagens de qualidade das camadas staging e analytics, antes dos notebooks.
--
-- Cada checagem conta as linhas que violam uma regra:
--   bloqueia: regra que precisa valer sempre. Se alguma contagem passar de zero, o script para com erro,
--             e o run_pipeline.py interrompe o projeto antes de treinar o modelo.
--   alerta:   número conhecido da base, acompanhado a cada execução (ver docs/decisoes.md, item 25).

USE collections_risk;
GO

SET NOCOUNT ON;

DECLARE @checks TABLE (tipo NVARCHAR(10), checagem NVARCHAR(200), falhas BIGINT);

-- 1. Camada raw para staging: cada parcela dos contratos do recorte vira exatamente uma linha
INSERT INTO @checks
SELECT N'bloqueia', N'parcelas da raw (contratos do recorte) sem linha na staging, ou sobrando',
       ABS(raw_count - stg_count)
FROM (
    SELECT
        (SELECT COUNT(*)
         FROM (SELECT DISTINCT p.SK_ID_PREV, p.NUM_INSTALMENT_NUMBER
               FROM raw.installments_payments AS p
               INNER JOIN staging.contracts AS c ON c.contract_id = p.SK_ID_PREV) AS d) AS raw_count,
        (SELECT COUNT(*) FROM staging.installments) AS stg_count
) AS t;

INSERT INTO @checks
SELECT N'bloqueia', N'parcelas da staging sem contrato do recorte', COUNT(*)
FROM staging.installments AS i
LEFT JOIN staging.contracts AS c ON c.contract_id = i.contract_id
WHERE c.contract_id IS NULL;

INSERT INTO @checks
SELECT N'bloqueia', N'contratos com código 365243 que sobrou nas datas', COUNT(*)
FROM staging.contracts
WHERE first_due_day = 365243 OR last_due_day = 365243;

INSERT INTO @checks
SELECT N'bloqueia', N'view installment_status diferente das parcelas com valor devido', ABS(v.n - s.n)
FROM (SELECT COUNT(*) AS n FROM analytics.installment_status) AS v
CROSS JOIN (SELECT COUNT(*) AS n FROM staging.installments WHERE amount_due > 0) AS s;

-- 2. Fotografias da carteira
INSERT INTO @checks
SELECT N'bloqueia', N'datas de corte faltando (esperadas: -1095, -730 e -365)',
       3 - COUNT(DISTINCT cutoff_day)
FROM analytics.client_snapshot
WHERE cutoff_day IN (-1095, -730, -365);

INSERT INTO @checks
SELECT N'bloqueia', N'clientes sem parcela no histórico ou no período de previsão', COUNT(*)
FROM analytics.client_snapshot
WHERE hist_installments < 1 OR window_installments < 1;

INSERT INTO @checks
SELECT N'bloqueia', N'alvo fora de 0 e 1, ou atraso de 30 dias sem o de 15', COUNT(*)
FROM analytics.client_snapshot
WHERE target_late_15 NOT IN (0, 1)
   OR target_late_30 NOT IN (0, 1)
   OR target_late_30 > target_late_15;

INSERT INTO @checks
SELECT N'bloqueia', N'percentuais fora do intervalo de 0 a 1', COUNT(*)
FROM analytics.client_snapshot
WHERE hist_pct_late NOT BETWEEN 0 AND 1
   OR hist_pct_late_15 NOT BETWEEN 0 AND 1
   OR hist_pct_split_payment NOT BETWEEN 0 AND 1
   OR recent_pct_late NOT BETWEEN 0 AND 1;  -- vazio não conta: NULL não entra no NOT BETWEEN

INSERT INTO @checks
SELECT N'bloqueia', N'valores negativos na carteira ou no período', COUNT(*)
FROM analytics.client_snapshot
WHERE hist_amount_due < 0
   OR open_overdue_amount < 0
   OR scheduled_amount_after_cutoff < 0
   OR scheduled_window_amount < 0
   OR window_amount_due < 0;

INSERT INTO @checks
SELECT N'bloqueia', N'parcelas em aberto no corte maiores que as parcelas do histórico', COUNT(*)
FROM analytics.client_snapshot
WHERE open_overdue_installments > hist_installments;

-- 3. A base do projeto é a fotografia do corte -365
INSERT INTO @checks
SELECT N'bloqueia', N'client_base diferente do corte -365 (clientes ou casos de risco)',
       ABS(b.clientes - s.clientes) + ABS(b.risco - s.risco)
FROM (SELECT COUNT(*) AS clientes, SUM(target_late_15) AS risco FROM analytics.client_base) AS b
CROSS JOIN (SELECT COUNT(*) AS clientes, SUM(target_late_15) AS risco
            FROM analytics.client_snapshot WHERE cutoff_day = -365) AS s;

-- 4. Números conhecidos da base, acompanhados a cada execução
INSERT INTO @checks
SELECT N'alerta', N'parcelas sem nenhum pagamento', COUNT(*)
FROM staging.installments
WHERE n_payments = 0;

INSERT INTO @checks
SELECT N'alerta', N'parcelas quitadas com menos de 99% do valor', COUNT(*)
FROM staging.installments
WHERE n_payments > 0 AND amount_due > 0 AND amount_paid < 0.99 * amount_due;

INSERT INTO @checks
SELECT N'alerta', N'clientes da carteira atual sem valor previsto no período', COUNT(*)
FROM analytics.client_base
WHERE scheduled_window_amount = 0;

SELECT tipo, checagem, falhas
FROM @checks
ORDER BY CASE tipo WHEN N'bloqueia' THEN 1 ELSE 2 END, checagem;

IF EXISTS (SELECT 1 FROM @checks WHERE tipo = N'bloqueia' AND falhas > 0)
    THROW 50002, N'Checagem de qualidade falhou: veja as linhas do tipo "bloqueia" com falhas acima de zero.', 1;
GO
