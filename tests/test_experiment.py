import math

import pytest

from experiment import mde_mean, mde_proportion, sample_size_proportion


def test_sample_size_matches_textbook_case():
    # 50% contra 40% (queda relativa de 20%), metade e metade: cerca de 385 por grupo
    n_c, n_t = sample_size_proportion(0.5, 0.2)
    assert 380 <= n_c <= 390
    assert n_t == n_c


def test_sample_size_grows_for_rare_outcomes():
    common, _ = sample_size_proportion(0.20, 0.10)
    rare, _ = sample_size_proportion(0.02, 0.10)
    assert rare > 5 * common


def test_unbalanced_groups_need_more_in_total():
    n_c, n_t = sample_size_proportion(0.05, 0.15)
    m_c, m_t = sample_size_proportion(0.05, 0.15, ratio=9)
    assert m_t == pytest.approx(9 * m_c, abs=1)
    assert m_c + m_t > n_c + n_t


def test_mde_and_sample_size_agree():
    p, effect = 0.03, 0.15
    n_c, n_t = sample_size_proportion(p, effect)
    # com a amostra calculada para 15%, o menor efeito detectável fica perto de 15%
    assert mde_proportion(p, n_c, n_t) == pytest.approx(effect, rel=0.1)


def test_mde_shrinks_with_more_clients():
    assert mde_proportion(0.03, 40_000, 40_000) < mde_proportion(0.03, 4_000, 4_000)


def test_mde_without_clients_is_nan():
    assert math.isnan(mde_proportion(0.03, 0, 100))
    assert math.isnan(mde_mean(0.1, 0.2, 100, 0))


def test_mde_mean_scales_with_sd():
    assert mde_mean(0.10, 0.30, 1000, 1000) == pytest.approx(3 * mde_mean(0.10, 0.10, 1000, 1000))
