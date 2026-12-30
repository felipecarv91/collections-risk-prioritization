"""Testes das funções de preparação, métricas e estabilidade (src/modeling.py)."""

import numpy as np
import pandas as pd
import pytest

from modeling import (BEHAVIOR_FEATURES, FEATURES, capture_at_top, gains_curve, make_preprocess, prepare_features,
                      psi, rule_score)


def client_rows(n=4):
    """Base mínima com as colunas que prepare_features usa."""
    return pd.DataFrame({
        "hist_contracts": [1, 2, 3, 4][:n],
        "hist_installments": [5, 10, 20, 40][:n],
        "hist_amount_due": [0.0, 1000.0, 50000.0, 2e6][:n],
        "hist_pct_late": [0.0, 0.1, 0.5, 1.0][:n],
        "hist_pct_late_15": [0.0, 0.0, 0.2, 0.9][:n],
        "hist_max_days_late": [-100, 5, 400, 2000][:n],
        "hist_avg_days_late": [-80, -2, 30, 900][:n],
        "hist_pct_split_payment": [0.0, 0.0, 0.1, 0.3][:n],
        "recent_installments": [0, 3, 6, 6][:n],
        "recent_pct_late": [np.nan, 0.0, 0.5, 1.0][:n],
        "recent_max_days_late": [np.nan, -3, 45, 500][:n],
        "open_overdue_installments": [0, 0, 1, 3][:n],
        "open_overdue_amount": [0.0, 0.0, 500.0, 9000.0][:n],
        "active_contracts_at_cutoff": [0, 1, 1, 2][:n],
        "scheduled_amount_after_cutoff": [0.0, 1000.0, 20000.0, 1e6][:n],
        "days_since_last_contract": [10, 400, 2000, 9000][:n],
        "contracts_last_year": [0, 1, 0, 2][:n],
        "has_profile": [1, 1, 0, 1][:n],
        "income": [1000.0, 2000.0, np.nan, 50000.0][:n],
        "age_years": [25, 40, np.nan, 60][:n],
        "years_employed": [1.0, np.nan, np.nan, 20.0][:n],
        "no_current_job": [0, 1, np.nan, 0][:n],
        "region_rating": [1, 2, np.nan, 3][:n],
        "income_type": ["Working", "Unemployed", None, "Student"][:n],
        "education_level": ["Higher education", "Secondary / secondary special", None, "Higher education"][:n],
    })


class TestPrepareFeatures:
    def test_columns_in_model_order(self):
        assert list(prepare_features(client_rows()).columns) == FEATURES

    def test_money_in_log(self):
        X = prepare_features(client_rows())
        assert X["log_hist_amount_due"].iloc[0] == 0.0
        assert X["log_hist_amount_due"].iloc[3] == pytest.approx(np.log1p(2e6))

    def test_delays_are_clipped(self):
        X = prepare_features(client_rows())
        assert X["hist_max_days_late"].min() == -60
        assert X["hist_max_days_late"].max() == 365
        assert X["recent_max_days_late"].max() == 365

    def test_days_since_last_contract_capped_at_ten_years(self):
        assert prepare_features(client_rows())["days_since_last_contract"].max() == 3650

    def test_rare_income_types_and_missing_profile(self):
        X = prepare_features(client_rows())
        assert X["income_type"].tolist() == ["Working", "Other", "No profile", "Other"]
        assert X["education_level"].iloc[2] == "No profile"

    def test_does_not_change_the_input(self):
        df = client_rows()
        before = df.copy()
        prepare_features(df)
        pd.testing.assert_frame_equal(df, before)


class TestRuleScore:
    def test_orders_by_recent_delay_and_treats_missing_as_zero(self):
        X = prepare_features(client_rows())
        score = rule_score(X)
        assert score.iloc[3] > score.iloc[2] > score.iloc[1]
        assert score.iloc[0] == pytest.approx(0.0)


class TestPreprocess:
    def test_fills_missing_values(self):
        X = prepare_features(client_rows())[BEHAVIOR_FEATURES]
        out = make_preprocess(BEHAVIOR_FEATURES).fit_transform(X)
        assert not np.isnan(out).any()
        # uma coluna por variável, mais os indicadores de "estava vazio" das que tinham vazios
        assert out.shape[1] == len(BEHAVIOR_FEATURES) + 2


class TestCaptureAtTop:
    y = np.array([1, 1, 0, 0, 0, 0, 0, 0, 0, 0])
    value = np.array([100, 300, 1, 1, 1, 1, 1, 1, 1, 1])

    def test_perfect_score_captures_everything(self):
        score = np.array([10, 9, 1, 1, 1, 1, 1, 1, 1, 1])
        assert capture_at_top(self.y, score, self.value, 0.20) == (1.0, 1.0)

    def test_value_weights_the_cases(self):
        # o top 10% (1 cliente) pega o segundo caso, que tem 300 dos 400 de valor em risco
        score = np.array([5, 9, 1, 1, 1, 1, 1, 1, 1, 1])
        cases, value = capture_at_top(self.y, score, self.value, 0.10)
        assert cases == 0.5
        assert value == pytest.approx(0.75)

    def test_ties_keep_the_original_order(self):
        score = np.zeros(10)
        assert capture_at_top(self.y, score, self.value, 0.10)[0] == 0.5


class TestGainsCurve:
    def test_starts_at_zero_ends_at_one_and_never_goes_down(self):
        rng = np.random.default_rng(0)
        y = rng.integers(0, 2, 200)
        x, gain = gains_curve(y, rng.random(200))
        assert (x[0], gain[0]) == (0, 0)
        assert x[-1] == pytest.approx(1.0) and gain[-1] == pytest.approx(1.0)
        assert np.all(np.diff(gain) >= 0)


class TestPsi:
    rng = np.random.default_rng(42)

    def test_same_distribution_is_stable(self):
        assert psi(self.rng.normal(size=20_000), self.rng.normal(size=20_000)) < 0.01

    def test_shifted_distribution_is_flagged(self):
        assert psi(self.rng.normal(size=20_000), self.rng.normal(0.8, 1, size=20_000)) > 0.25

    def test_discrete_values(self):
        values = self.rng.integers(0, 3, 5000)
        assert psi(values, values) == pytest.approx(0.0, abs=1e-9)

    def test_missing_values_count_as_a_group(self):
        reference = np.r_[self.rng.normal(size=900), [np.nan] * 100]
        assert psi(reference, self.rng.normal(size=1000)) > 0.25
