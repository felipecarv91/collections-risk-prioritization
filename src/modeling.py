"""Preparação das variáveis e métricas do modelo de risco."""

import numpy as np
import pandas as pd
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.impute import SimpleImputer
from sklearn.linear_model import LogisticRegression
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler

from db import read_query

# Variáveis numéricas: comportamento de pagamento até o corte e cadastro
NUMERIC_FEATURES = [
    "hist_contracts",
    "hist_installments",
    "log_hist_amount_due",
    "hist_pct_late",
    "hist_pct_late_15",
    "hist_max_days_late",
    "hist_avg_days_late",
    "hist_pct_split_payment",
    "recent_installments",
    "recent_pct_late",
    "recent_max_days_late",
    # Carteira no dia do corte, calculada pelas condições dos contratos
    "open_overdue_installments",
    "log_open_overdue_amount",
    "active_contracts_at_cutoff",
    "log_scheduled_amount_after_cutoff",
    "days_since_last_contract",
    "contracts_last_year",
    # Cadastro
    "has_profile",
    "log_income",
    "age_years",
    "years_employed",
    "no_current_job",
    "region_rating",
]
CATEGORICAL_FEATURES = ["income_type", "education_level"]
FEATURES = NUMERIC_FEATURES + CATEGORICAL_FEATURES

# Dados cadastrais: são do pedido atual, posterior à data de corte.
# O modelo final usa só o comportamento de pagamento (ver docs/decisoes.md, item 19);
# o cadastro é usado apenas na comparação do notebook 02 e no painel.
PROFILE_NUMERIC = ["has_profile", "log_income", "age_years", "years_employed",
                   "no_current_job", "region_rating"]
BEHAVIOR_FEATURES = [c for c in NUMERIC_FEATURES if c not in PROFILE_NUMERIC]

# Variáveis de carteira no corte, testadas no notebook 02 contra o conjunto original
PORTFOLIO_FEATURES = ["open_overdue_installments", "log_open_overdue_amount", "active_contracts_at_cutoff",
                      "log_scheduled_amount_after_cutoff", "days_since_last_contract", "contracts_last_year"]
PAYMENT_HISTORY_FEATURES = [c for c in BEHAVIOR_FEATURES if c not in PORTFOLIO_FEATURES]

# Tipos de renda com poucos clientes viram "Other" (ver docs/decisoes.md, item 17)
RARE_INCOME_TYPES = ["Unemployed", "Maternity leave", "Student"]

# Datas de corte (ver docs/decisoes.md, item 23). O modelo é treinado com a carteira de um ano
# e avaliado na carteira do ano seguinte, como seria usado de verdade.
TRAIN_CUTOFF = -730     # treino: resultado conhecido até o dia -365
TEST_CUTOFF = -365      # teste e carteira atual: a mesma base de analytics.client_base
BACKTEST_CUTOFF = -1095  # um ano antes, para repetir o teste no notebook 03


def load_snapshot(cutoff: int) -> pd.DataFrame:
    """Lê a base por cliente de uma data de corte (analytics.client_snapshot)."""
    return read_query(f"SELECT * FROM analytics.client_snapshot WHERE cutoff_day = {int(cutoff)} ORDER BY client_id",
                      text_columns=CATEGORICAL_FEATURES)


def prepare_features(df: pd.DataFrame) -> pd.DataFrame:
    """Monta a tabela de variáveis do modelo a partir da base por cliente."""
    X = pd.DataFrame(index=df.index)
    for col in NUMERIC_FEATURES:
        if col in df.columns:
            X[col] = df[col]

    # Valores monetários têm cauda longa: o logaritmo aproxima clientes muito grandes dos demais
    X["log_hist_amount_due"] = np.log1p(df["hist_amount_due"])
    X["log_income"] = np.log1p(df["income"])
    X["log_open_overdue_amount"] = np.log1p(df["open_overdue_amount"])
    X["log_scheduled_amount_after_cutoff"] = np.log1p(df["scheduled_amount_after_cutoff"])

    # Dias desde o último contrato: limitado a 10 anos, porque valores maiores não diferenciam clientes
    X["days_since_last_contract"] = df["days_since_last_contract"].clip(upper=3650)

    # Atrasos extremos (parcelas em aberto há anos) são limitados a 365 dias
    for col in ["hist_max_days_late", "hist_avg_days_late", "recent_max_days_late"]:
        X[col] = df[col].clip(lower=-60, upper=365)

    # Categorias: clientes sem cadastro ganham uma categoria própria
    X["income_type"] = df["income_type"].replace({t: "Other" for t in RARE_INCOME_TYPES}).fillna("No profile")
    X["education_level"] = df["education_level"].fillna("No profile")

    return X[FEATURES]


def capture_at_top(y, score, value, share: float) -> tuple[float, float]:
    """Quanto dos casos de risco (e do valor deles) está no topo da lista ordenada pelo score.

    Retorna (% dos clientes em risco capturados, % do valor dos clientes em risco capturado).
    """
    y = np.asarray(y)
    value = np.asarray(value)
    n_top = int(np.ceil(share * len(y)))
    top = np.argsort(-np.asarray(score), kind="stable")[:n_top]
    pct_cases = y[top].sum() / y.sum()
    pct_value = (value * y)[top].sum() / (value * y).sum()
    return pct_cases, pct_value


def gains_curve(y, score) -> tuple[np.ndarray, np.ndarray]:
    """Curva de ganho: % da base contatada (eixo x) e % dos casos de risco alcançados (eixo y)."""
    y = np.asarray(y)
    order = np.argsort(-np.asarray(score), kind="stable")
    cum_cases = np.cumsum(y[order]) / y.sum()
    pct_base = np.arange(1, len(y) + 1) / len(y)
    return np.r_[0, pct_base], np.r_[0, cum_cases]


def rule_score(X: pd.DataFrame) -> pd.Series:
    """Regra de referência: % de atraso recente; desempata pelo % de atraso no histórico."""
    return X["recent_pct_late"].fillna(0) + X["hist_pct_late"] / 1000


def make_preprocess(numeric, categorical=()) -> ColumnTransformer:
    """Preenche vazios com a mediana, padroniza números e transforma categorias em colunas 0/1."""
    steps = [("num", Pipeline([
        ("impute", SimpleImputer(strategy="median", add_indicator=True)),
        ("scale", StandardScaler()),
    ]), list(numeric))]
    if categorical:
        steps.append(("cat", OneHotEncoder(handle_unknown="ignore", sparse_output=False), list(categorical)))
    return ColumnTransformer(steps)


def make_estimators(seed: int) -> dict:
    """Os dois modelos comparados no projeto, com a mesma configuração nos notebooks 02 e 03."""
    return {
        "Regressão logística": LogisticRegression(class_weight="balanced", max_iter=2000),
        "Gradient boosting": HistGradientBoostingClassifier(
            class_weight="balanced", learning_rate=0.05, max_iter=300, random_state=seed),
    }


def psi(reference, current, bins: int = 10) -> float:
    """Índice de estabilidade da população (PSI): quanto a distribuição mudou entre duas bases.

    As faixas são os decis da base de referência, e os vazios formam uma faixa à parte.
    Leitura usual em crédito: abaixo de 0,10, estável; de 0,10 a 0,25, pede atenção;
    acima de 0,25, a população mudou o bastante para rever o modelo.
    """
    reference = pd.Series(reference, dtype=float).reset_index(drop=True)
    current = pd.Series(current, dtype=float).reset_index(drop=True)
    # Variáveis com muitos valores repetidos geram decis iguais: ficam só as faixas distintas
    inner = np.unique(np.nanquantile(reference, np.linspace(0, 1, bins + 1)[1:-1]))
    edges = np.r_[-np.inf, inner, np.inf]

    def shares(values: pd.Series) -> np.ndarray:
        counts = pd.cut(values, edges).value_counts(sort=False).to_numpy()
        counts = np.r_[counts, values.isna().sum()]
        return np.clip(counts / len(values), 1e-6, None)  # evita log de zero em faixa vazia

    ref, cur = shares(reference), shares(current)
    return float(np.sum((cur - ref) * np.log(cur / ref)))
