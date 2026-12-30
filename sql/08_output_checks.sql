-- Checagens das tabelas gravadas pelos notebooks e das views do Power BI (script 09).
-- Rodam no fim do run_pipeline.py: se alguma regra "bloqueia" falhar, o script para com erro
-- (ver docs/decisoes.md, item 25).

USE collections_risk;
GO

SET NOCOUNT ON;

DECLARE @checks TABLE (tipo NVARCHAR(10), checagem NVARCHAR(200), falhas BIGINT);
DECLARE @clientes BIGINT = (SELECT COUNT(*) FROM analytics.client_base);

-- 1. Scores (notebook 02)
INSERT INTO @checks
SELECT N'bloqueia', N'client_scores com número de clientes diferente da carteira',
       ABS(@clientes - (SELECT COUNT(*) FROM analytics.client_scores));

INSERT INTO @checks
SELECT N'bloqueia', N'clientes da carteira sem score', COUNT(*)
FROM analytics.client_base AS b
LEFT JOIN analytics.client_scores AS s ON s.client_id = b.client_id
WHERE s.client_id IS NULL;

INSERT INTO @checks
SELECT N'bloqueia', N'probabilidade fora de 0 a 1 ou decil fora de 1 a 10', COUNT(*)
FROM analytics.client_scores
WHERE risk_probability NOT BETWEEN 0 AND 1
   OR risk_probability IS NULL
   OR risk_decile NOT BETWEEN 1 AND 10;

INSERT INTO @checks
SELECT N'bloqueia', N'valor esperado em risco diferente de probabilidade × valor previsto', COUNT(*)
FROM analytics.client_scores AS s
INNER JOIN analytics.client_base AS b ON b.client_id = s.client_id
-- tolerância para os arredondamentos (probabilidade com 6 casas, valor com 2)
WHERE ABS(s.expected_value_at_risk - s.risk_probability * b.scheduled_window_amount)
      > 0.01 + 0.000001 * b.scheduled_window_amount;

-- 2. Régua (notebook 04)
INSERT INTO @checks
SELECT N'bloqueia', N'collection_strategy com número de clientes diferente da carteira',
       ABS(@clientes - (SELECT COUNT(*) FROM analytics.collection_strategy));

INSERT INTO @checks
SELECT N'bloqueia', N'ação fora das quatro previstas ou ordem trocada', COUNT(*)
FROM analytics.collection_strategy
WHERE NOT (   (collection_action = N'Renegociação' AND action_order = 1)
           OR (collection_action = N'Contato' AND action_order = 2)
           OR (collection_action = N'Lembrete' AND action_order = 3)
           OR (collection_action = N'Monitoramento' AND action_order = 4));

INSERT INTO @checks
SELECT N'bloqueia', N'posições repetidas ou fora da fila', COUNT(*) - COUNT(DISTINCT priority_rank)
       + SUM(CASE WHEN priority_rank NOT BETWEEN 1 AND @clientes THEN 1 ELSE 0 END)
FROM analytics.collection_strategy;

INSERT INTO @checks
SELECT N'bloqueia', N'renegociação para quem não teve atraso acima de 30 dias recente', COUNT(*)
FROM analytics.collection_strategy AS r
INNER JOIN analytics.client_base AS b ON b.client_id = r.client_id
WHERE r.collection_action = N'Renegociação'
  AND (b.recent_max_days_late IS NULL OR b.recent_max_days_late <= 30);

INSERT INTO @checks
SELECT N'bloqueia', N'retorno esperado negativo, ou monitoramento com retorno', COUNT(*)
FROM analytics.collection_strategy
WHERE expected_net_return < 0
   OR (collection_action = N'Monitoramento' AND expected_net_return <> 0);

-- 3. Views do Power BI (script 09)
INSERT INTO @checks
SELECT N'bloqueia', N'pbi_cliente com número de clientes diferente da carteira',
       ABS(@clientes - (SELECT COUNT(*) FROM analytics.pbi_cliente));

INSERT INTO @checks
SELECT N'bloqueia', N'parcela do carnê fora das 24 colunas ou sem linha de contrato', COUNT(*)
FROM analytics.pbi_parcela
WHERE carne_col NOT BETWEEN 0 AND 23
   OR carne_row IS NULL
   OR (period = N'Antes do corte' AND carne_col > 11)
   OR (period = N'Depois do corte' AND carne_col < 12);

INSERT INTO @checks
SELECT N'alerta', N'parcelas que dividem a coluna do carnê com outra do mesmo contrato',
       COUNT(*) - COUNT(DISTINCT CONCAT(contract_id, N'-', carne_col))
FROM analytics.pbi_parcela;

-- 4. Resumo da régua, acompanhado a cada execução
INSERT INTO @checks
SELECT N'alerta', N'clientes em ' + collection_action, COUNT(*)
FROM analytics.collection_strategy
GROUP BY collection_action;

SELECT tipo, checagem, falhas
FROM @checks
ORDER BY CASE tipo WHEN N'bloqueia' THEN 1 ELSE 2 END, checagem;

IF EXISTS (SELECT 1 FROM @checks WHERE tipo = N'bloqueia' AND falhas > 0)
    THROW 50003, N'Checagem das tabelas do Power BI falhou: veja as linhas do tipo "bloqueia" com falhas acima de zero.', 1;
GO
