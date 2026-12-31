"""Tamanho de amostra e menor efeito detectável para o teste A/B da régua (ver docs/teste_ab.md)."""

import numpy as np
from scipy.stats import norm

ALPHA = 0.05  # erro tipo I, bilateral
POWER = 0.80  # chance de detectar o efeito quando ele existe


def _z(alpha: float, power: float) -> float:
    return norm.ppf(1 - alpha / 2) + norm.ppf(power)


def sample_size_proportion(p_control: float, relative_effect: float, ratio: float = 1.0,
                           alpha: float = ALPHA, power: float = POWER) -> tuple[int, int]:
    """Clientes no controle e no tratamento para detectar uma queda relativa na taxa de atraso.

    ratio: clientes no tratamento para cada cliente no controle (1 = metade e metade).
    """
    p_treat = p_control * (1 - relative_effect)
    diff = p_control - p_treat
    if diff <= 0:
        raise ValueError("o efeito precisa reduzir a taxa")
    n_control = _z(alpha, power) ** 2 * (p_control * (1 - p_control) + p_treat * (1 - p_treat) / ratio) / diff ** 2
    n_control = int(np.ceil(n_control))
    return n_control, int(np.ceil(n_control * ratio))


def mde_proportion(p_control: float, n_control: int, n_treat: int,
                   alpha: float = ALPHA, power: float = POWER) -> float:
    """Menor queda relativa na taxa de atraso que o teste detecta com esses tamanhos de grupo.

    Aproximação usual: a variância dos dois grupos é calculada com a taxa do controle.
    """
    if n_control <= 0 or n_treat <= 0:
        return float("nan")
    se = np.sqrt(p_control * (1 - p_control) * (1 / n_control + 1 / n_treat))
    return float(_z(alpha, power) * se / p_control)


def mde_mean(mean_control: float, sd: float, n_control: int, n_treat: int,
             alpha: float = ALPHA, power: float = POWER) -> float:
    """Menor queda relativa numa média por cliente (por exemplo, % de parcelas pagas com atraso)."""
    if n_control <= 0 or n_treat <= 0 or mean_control <= 0:
        return float("nan")
    se = sd * np.sqrt(1 / n_control + 1 / n_treat)
    return float(_z(alpha, power) * se / mean_control)
