"""Régua de cobrança por custo e retorno: custos, efeitos e a ação de cada cliente (ver docs/decisoes.md, item 24)."""

import numpy as np
import pandas as pd

ACTIONS = ["Renegociação", "Contato", "Lembrete", "Monitoramento"]

# Parcela média de empréstimo pessoal no Brasil (Serasa Experian, maio/2024). Serve de ponte entre os custos
# em reais e a moeda não informada da base: a parcela média da carteira equivale a este valor.
REFERENCE_INSTALLMENT_BRL = 419.41

# Uma ligação efetiva: posição de atendimento de cobrança (cerca de R$ 9.000 por mês) dividida por 630 contatos
# efetivos por mês (30 por dia, 21 dias)
CALL_COST_BRL = 9000 / 630

# Cenário base. Efeitos são a redução relativa da chance de atraso entre os clientes que atrasariam.
BASE_ASSUMPTIONS = {
    "custo_lembrete_brl": 12 * 0.035,       # 12 mensagens de utilidade no WhatsApp no ano (Meta, out/2026)
    "custo_contato_brl": 2 * CALL_COST_BRL,  # 2 ligações efetivas
    "custo_renegociacao_brl": 3 * CALL_COST_BRL,  # 3 contatos para negociar o acordo
    "desconto_renegociacao": 0.10,          # desconto concedido sobre o valor renegociado
    "efeito_lembrete": 0.05,
    "efeito_contato": 0.15,
    "efeito_renegociacao": 0.30,
    "valor_por_real_no_prazo": 0.10,        # quanto vale para a empresa cada real que deixa de atrasar
}


def action_terms(p: dict, units_per_brl: float) -> tuple[dict, dict]:
    """Efeito líquido (já com o desconto da renegociação) e custo por cliente na moeda da base, por ação."""
    effect = {
        "Renegociação": p["efeito_renegociacao"] * (1 - p["desconto_renegociacao"]),
        "Contato": p["efeito_contato"],
        "Lembrete": p["efeito_lembrete"],
        "Monitoramento": 0.0,
    }
    cost = {
        "Renegociação": p["custo_renegociacao_brl"] * units_per_brl,
        "Contato": p["custo_contato_brl"] * units_per_brl,
        "Lembrete": p["custo_lembrete_brl"] * units_per_brl,
        "Monitoramento": 0.0,
    }
    return effect, cost


def break_even_ev(p: dict, units_per_brl: float) -> dict:
    """Valor esperado em risco mínimo para cada ação se pagar: custo ÷ (efeito × valor de cada real no prazo)."""
    effect, cost = action_terms(p, units_per_brl)
    return {a: cost[a] / (p["valor_por_real_no_prazo"] * effect[a]) for a in ACTIONS[:3]}


def plan_actions(prob, value, eligible, p: dict, units_per_brl: float) -> tuple[pd.Series, pd.Series]:
    """Ação de maior retorno líquido esperado para cada cliente, e esse retorno (zero no monitoramento).

    prob: probabilidade de atraso; value: valor previsto no período; eligible: True para quem pode receber
    renegociação (atraso acima de 30 dias nos 6 meses antes do corte).
    """
    prob = pd.Series(prob)
    index = prob.index
    ev = prob.to_numpy(dtype=float) * np.asarray(value, dtype=float)
    effect, cost = action_terms(p, units_per_brl)
    net = pd.DataFrame({a: p["valor_por_real_no_prazo"] * effect[a] * ev - cost[a] for a in ACTIONS[:3]}, index=index)
    net.loc[~np.asarray(eligible, dtype=bool), "Renegociação"] = -np.inf
    best_net = net.max(axis=1)
    action = net.idxmax(axis=1).where(best_net > 0, "Monitoramento")
    return action, best_net.clip(lower=0)


def realized(action, actual_value_at_risk, p: dict, units_per_brl: float) -> dict:
    """Resultado de uma régua medido com o que aconteceu.

    O retorno vem só dos clientes que de fato atrasaram (actual_value_at_risk é o valor previsto deles, e zero
    para quem pagou em dia); o custo é pago por todos que recebem uma ação.
    """
    action = pd.Series(action)
    effect, cost = action_terms(p, units_per_brl)
    kept_on_time = action.map(effect).to_numpy() * np.asarray(actual_value_at_risk, dtype=float)
    spent = action.map(cost).to_numpy().sum()
    gain = p["valor_por_real_no_prazo"] * kept_on_time.sum()
    return {"custo": spent, "valor que deixa de atrasar": kept_on_time.sum(),
            "retorno": gain, "retorno líquido": gain - spent}
