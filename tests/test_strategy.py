"""Testes da régua por custo e retorno (src/strategy.py)."""

import numpy as np
import pandas as pd
import pytest

from strategy import BASE_ASSUMPTIONS, action_terms, break_even_ev, plan_actions, realized

UNITS = 1.0  # testes em reais: 1 real = 1 unidade da base


def plan(ev, eligible=False):
    """Plano para clientes com probabilidade 1, para que o valor esperado em risco seja o próprio valor."""
    ev = np.atleast_1d(ev).astype(float)
    elig = np.full(len(ev), eligible)
    return plan_actions(np.ones(len(ev)), ev, elig, BASE_ASSUMPTIONS, UNITS)


class TestBreakEven:
    def test_formula(self):
        p = BASE_ASSUMPTIONS
        expected = p["custo_contato_brl"] / (p["valor_por_real_no_prazo"] * p["efeito_contato"])
        assert break_even_ev(p, UNITS)["Contato"] == pytest.approx(expected)

    def test_reminder_pays_off_before_personal_contact(self):
        b = break_even_ev(BASE_ASSUMPTIONS, UNITS)
        assert b["Lembrete"] < b["Contato"]


class TestPlanActions:
    def test_tiny_value_gets_no_action(self):
        action, net = plan(1.0)
        assert action.iloc[0] == "Monitoramento" and net.iloc[0] == 0

    def test_just_above_reminder_break_even(self):
        threshold = break_even_ev(BASE_ASSUMPTIONS, UNITS)["Lembrete"]
        action, net = plan(threshold * 1.01)
        assert action.iloc[0] == "Lembrete" and net.iloc[0] > 0

    def test_large_value_gets_personal_contact(self):
        action, _ = plan(1e6)
        assert action.iloc[0] == "Contato"

    def test_renegotiation_only_for_eligible_clients(self):
        assert plan(1e6, eligible=True)[0].iloc[0] == "Renegociação"
        assert plan(1e6, eligible=False)[0].iloc[0] != "Renegociação"

    def test_returns_the_best_net_return(self):
        ev = 1e5
        action, net = plan(ev)
        effect, cost = action_terms(BASE_ASSUMPTIONS, UNITS)
        g = BASE_ASSUMPTIONS["valor_por_real_no_prazo"]
        best = max(g * effect[a] * ev - cost[a] for a in ["Contato", "Lembrete"])
        assert net.iloc[0] == pytest.approx(best)

    def test_keeps_the_index(self):
        prob = pd.Series([0.5, 0.5], index=[10, 20])
        action, net = plan_actions(prob, [1.0, 1e6], [False, False], BASE_ASSUMPTIONS, UNITS)
        assert list(action.index) == [10, 20] and list(net.index) == [10, 20]


class TestRealized:
    def test_no_late_clients_means_only_cost(self):
        action = pd.Series(["Lembrete", "Contato", "Monitoramento"])
        result = realized(action, [0.0, 0.0, 0.0], BASE_ASSUMPTIONS, UNITS)
        expected_cost = BASE_ASSUMPTIONS["custo_lembrete_brl"] + BASE_ASSUMPTIONS["custo_contato_brl"]
        assert result["retorno"] == 0
        assert result["custo"] == pytest.approx(expected_cost)
        assert result["retorno líquido"] == pytest.approx(-expected_cost)

    def test_return_comes_from_late_clients(self):
        action = pd.Series(["Contato"])
        result = realized(action, [1000.0], BASE_ASSUMPTIONS, UNITS)
        p = BASE_ASSUMPTIONS
        assert result["valor que deixa de atrasar"] == pytest.approx(p["efeito_contato"] * 1000)
        assert result["retorno"] == pytest.approx(p["valor_por_real_no_prazo"] * p["efeito_contato"] * 1000)

    def test_monitoring_costs_nothing(self):
        result = realized(pd.Series(["Monitoramento"] * 3), [10.0, 0.0, 5.0], BASE_ASSUMPTIONS, UNITS)
        assert result["custo"] == 0 and result["retorno"] == 0
