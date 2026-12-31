# Collections prioritization by late-payment risk

*[Versão em português](README.md) · [One-page executive summary (Portuguese)](docs/resumo_executivo.md)*

In a consumer installment-credit portfolio, how much of the expected cash flow is at risk, and who should the collections team reach first?

This project answers both questions with SQL Server, Python and Power BI, using the installment-level payment history of the public Home Credit dataset. The result is a collections strategy with four actions (renegotiation, personal contact, reminder and monitoring): each client gets the action with the highest return after paying for its cost, using probabilities from a model trained only on the previous year, and the strategy is evaluated against what actually happened to each client.

**Status:** analysis, model, strategy, tests, Power BI dashboard and A/B test plan completed.

> Documentation (decisions, data dictionary, A/B test plan) and notebooks are in Portuguese. This page summarizes the whole project in English.

## Key results

- **The problem:** out of 156,333 clients with 41.1 billion due in the year analyzed, 2,621 (1.68%) paid more than 15 days late. They account for 745.6 million, 1.8% of the amount due.
- **The model, tested on the year after training:** the 10% of clients with the highest risk hold 45.4% of the late-payment cases, against 39.8% for the best manual rule (ranking by recent delinquency). The same test, run one year earlier, gives 46.5% against 41.4%.
- **The collections queue:** ranking by expected value at risk (probability × amount due), contacting 10% of the portfolio reaches 54.7% of the money that actually ended up at risk. With 30% of the portfolio, it reaches 81.5%.
- **Where the gain comes from:** looking at the amount due is what matters most; the manual rule × amount would already reach 54.6% with 10% of the portfolio. The model adds value at the top of the queue (42.4% against 39.1% with 5% of the portfolio) and in clients: for the same amount, it reaches 37.7% of the clients who paid late, against 29.0%.
- **What a standard validation would hide:** splitting clients of the same year at random into training and test, the model would seem to gain 5 points of value at risk over the rule × amount. In the following year, that gain disappears. That is why the project tests the model over time.
- **Cost-and-return strategy:** personal contact for 10% of the portfolio would cost three times the late payments it prevents. Choosing each client's action by net return, personal effort goes to fewer than 300 clients, the automated reminder covers 29% of the portfolio and 72% of the value at risk, and the net return turns from negative to positive. With this strategy, the model yields 14% more than the manual rule.
- **How to measure the assumptions:** the action effects come from studies in other countries. Measuring the reminder's effect through the late-payment rate would require 185,000 clients per group; through the share of installments paid late, a 20% holdout of the reminder group is enough, and the contact test fits in 1,596 clients near the break-even point, with BRL 22.8 thousand in extra calls.

![Value at risk reached by each queue](docs/figures/04_fila_por_valor.png)

## How the problem was set up

The dataset has no calendar dates: everything is counted in days before a new credit application by the client (day 0). To simulate the real collections situation, the project "goes back in time" to a cutoff date and builds a snapshot of the portfolio on that day:

| Period | Days (current portfolio) | Purpose |
| --- | --- | --- |
| History | before -365 | What the model can see: how the client paid up to the cutoff |
| Forecast | from -365 to -15 | What the model tries to predict: whether the client will pay more than 15 days late |
| Out of scope | from -15 to 0 | Installments too recent to observe a 15-day delay |

The same snapshot is built one and two years earlier (cutoffs -730 and -1095) by a SQL Server stored procedure that takes the cutoff date as a parameter. The model is **trained on the -730 portfolio** and **tested on the -365 portfolio**, as it would be used in production: it learns from a year whose outcome is already known and is applied to the following year.

Safeguards so the model does not "see the future":

- training and test in different years: the training outcome is known by the test cutoff date;
- an installment due before the cutoff and paid after it counts, in the history, as open on the cutoff date;
- the forecast period only includes contracts that already existed at the cutoff, because the question is "who in the current portfolio will pay late";
- registration data (income, age, employment) come from the current application, after the cutoff, and are therefore left out of the model;
- each client's amount due is the one expected on the cutoff date, computed from the contract terms (first due date, term and installment amount), not what ended up being billed.

Each choice is recorded, with the alternatives considered, in [`docs/decisoes.md`](docs/decisoes.md).

## Model

A simple rule, a logistic regression and a gradient boosting model were compared, each model with two sets of behavioral features: payment history only, and history plus the portfolio on the cutoff date (overdue installments still open, active contracts, outstanding balance, time since the last contract). The data is imbalanced, so the evaluation looks at the top of the list, not at accuracy. The choice was made by cross-validation on the training portfolio; the test, on the following year's portfolio, only measures the result.

| Approach (test: following year's portfolio) | AUC | Average precision | Cases in top 10% | Value in top 10% |
| --- | --- | --- | --- | --- |
| Simple rule (% of recent late payments) | 0.721 | 0.065 | 39.8% | 36.2% |
| Logistic regression (history) | 0.743 | 0.100 | 43.0% | 34.4% |
| Logistic regression (history + portfolio) | 0.750 | 0.112 | 43.6% | 36.7% |
| Gradient boosting (history) | 0.739 | 0.108 | 44.5% | 36.7% |
| **Gradient boosting (history + portfolio, chosen)** | **0.746** | **0.135** | **45.4%** | **39.3%** |

The portfolio features improved both models: in training cross-validation, average precision rose from 0.132 to 0.150 for the logistic regression and from 0.153 to 0.177 for the gradient boosting, which was chosen. The strongest signals are the longest delay in the 6 months before the cutoff and the overdue installments still open on the cutoff date.

**Sensitivity:** using a delay of more than 30 days instead of 15, the same model reaches 55.9% of the cases in the top 10% (AUC of 0.789). The conclusion does not depend on the chosen threshold.

**Registration data:** income, age and employment were left out because they come after the cutoff and are not a fair collections criterion. In cross-validation, including them would raise the AUC from 0.769 to 0.777 and the cases in the top 10% from 46.6% to 47.0%. The cost of this choice is small.

## Validation over time

Testing on the following year showed what a standard validation (clients drawn at random from the same year) does not:

| Current portfolio | Standard validation | Validation over time |
| --- | --- | --- |
| Risk cases in the top 10% | 46.9% | 45.4% |
| Value at risk in the top 10% of the model × amount queue | 58.9% | 54.7% |
| Gain over the rule × amount, top 10% | 5.1 points | 0.1 point |
| Gain over the rule × amount, top 5% | 8.2 points | 3.3 points |

- **Finding the risky clients holds up over time.** The gain in value shrinks, and what remains is at the top of the queue.
- **More history did not help:** training on two years gives the same result as training on one.
- **The portfolio stayed stable, but the risk fell.** The population stability index (PSI) stayed below 0.06 for every feature and for the score, while the risk rate fell from 4.6% to 2.5% and 1.7% across the three cutoffs. The PSI does not see changes in the outcome.
- **Probabilities shift in level in the following year.** Calibrated on the training year, they predict an average risk of 2.1% against an actual 1.7% (in the highest-risk decile, 9.4% against 7.6%). The total expected value at risk matched the actual one (745.5 against 745.6 million) by offsetting errors; in the test one year earlier, it was 40% too high.

In production, the model would be retrained every year, with the actual risk rate monitored alongside the PSI and the probability level recalibrated when it changes.

## Collections strategy

First, the queue comparison, to separate the effect of looking at the amount from the effect of the model:

| Queue (% of value at risk reached) | 5% of portfolio | 10% | 30% |
| --- | --- | --- | --- |
| Amount due only | 25.5% | 41.1% | 72.1% |
| Rule × amount | 39.1% | 54.6% | 81.0% |
| Model, probability only | 29.6% | 38.6% | 57.1% |
| **Model × amount (chosen)** | **42.4%** | **54.7%** | **81.5%** |

Then, each client's action. Instead of fixed cutoffs (contact for 10% of the portfolio, reminder for the next 20%), each client gets the action with the highest net return:

> net return = value of each unit paid on time × action effect × expected value at risk − action cost

| Assumption (base scenario) | Value | Source |
| --- | --- | --- |
| Reminder | BRL 0.42 per client per year; 5% fewer late payments | Meta's price for WhatsApp utility messages; field studies on payment reminders (Cadena and Schoar; Karlan, Morten and Zinman) |
| Contact | BRL 28.57 per client (2 calls); 15% fewer late payments | Cost of a collections call-center seat (about BRL 9,000 per month) |
| Renegotiation | BRL 42.86 per client and a 10% discount; 30% fewer late payments | Same base; payment plans for delinquent borrowers (J-PAL) |
| Value of each unit that stops being late | 10% | Business parameter |

Amounts in the dataset are in an unspecified currency, so costs are converted using the average installment: the one of contracts active at the cutoff matches the average personal-loan installment in Brazil (BRL 419.41, Serasa Experian). Measured against what actually happened, in millions in the dataset's currency:

| Strategy | Contact and renegotiation | Reminder | Cost | Net return |
| --- | --- | --- | --- | --- |
| Reminder for everyone | 0% | 100% | 3.2 | 0.5 |
| Fixed cutoffs (reference) | 10% | 20% | 23.1 | -15.4 |
| Cost and return, rule × amount | 0.1% | 36.5% | 1.5 | 2.3 |
| **Cost and return, model × amount** | **0.2%** | **29.0%** | **1.4** | **2.6** |

| Action (final strategy) | Clients | Actual late rate | Actual value at risk covered |
| --- | --- | --- | --- |
| Renegotiation | 134 | 42.5% | 4.2% |
| Contact | 145 | 28.3% | 4.4% |
| Reminder | 45,332 | 3.2% | 72.3% |
| Monitoring | 110,722 | 1.0% | 19.2% |

The action effects could not be measured in this dataset, so the strategy was tested in three scenarios and with each assumption halved and doubled. Personal contact never exceeds 0.8% of the portfolio, and the return-based strategy beats the fixed cutoffs in every scenario. What changes the result the most is the value of each unit paid on time and the reminder's effect and cost, which decide whether it reaches 12% or 50% of the portfolio.

## A/B test plan

The action effects are the weakest part of the strategy, so the project ends with the plan for the test that would measure them in the portfolio itself ([`docs/teste_ab.md`](docs/teste_ab.md), numbers from notebook 05). The current portfolio stands in for the next one to estimate the size of each group.

| Test | Groups | Clients | Minimum detectable effect | Assumption |
| --- | --- | --- | --- | --- |
| Reminder | reminder vs no message (20% holdout) | 45,332 | 4.9% | 5% |
| Contact | contact vs reminder, among clients above half of the break-even point | 1,596 | 9.7% | 10.5% beyond the reminder |
| Renegotiation | renegotiation vs contact, among eligible clients | 465 | 17.4% | 17.6% beyond contact |

- **The decision metric is the share of installments paid late**, a continuous measure. Using the rate of delays over 15 days, the reminder test would need 185,000 clients per group, 8 times one year's group. The late rate is kept as confirmation: it must move in the same direction.
- **The reminder pays for itself with a 1.8% effect.** Decision rules are set in advance: if the 95% interval is entirely above 1.8%, keep it; entirely below, suspend it; if it crosses, add a second cycle. In every case, the measured effect replaces the assumption and the strategy is recomputed.
- **The holdout has a cost:** 333 thousand in expected return (20% of what the reminder returns in a year), the price of knowing whether the action most clients receive actually works.
- The plan also defines risk-stratified randomization, a 12-month duration with no mid-test decisions, the signals that stop the test early (opt-outs, complaints) and the compliance safeguards (Brazilian consumer protection code and data protection law, LGPD).

## Power BI dashboard

The dashboard has five pages, each answering one question, and reads three SQL Server views (`sql/09_powerbi_views.sql`): one row per client, with score, action and actual outcome, one row per installment, with the year before and the year after the cutoff, and the strategy parameters.

| Page | Question |
| --- | --- |
| Executive view | How much of the expected cash flow is at risk and how much of it collections reaches with the existing team |
| Behavior | What the installment history shows before the cutoff and how it relates to the following delay |
| Collections strategy | Which action each client gets, how much value at risk it covers and what changes if the assumptions are wrong |
| Model | How many late payments the queue reaches compared with the simple rule, and whether the probabilities are calibrated |
| Client card | One client's payment booklet: what the model saw before the cutoff, what happened after and why the client got that action |

Three parts of the dashboard are interactive and compute, not just draw:

- **Leaking vault (Executive view):** choosing how much of the portfolio the team can handle, from the top of the queue down, the dashboard shows how much of the value at risk it reaches. With 10% of the portfolio, 54.7%; with 30%, 81.5%, the same numbers as the notebook.
- **Strategy as a subway line (Collections strategy):** each station is an action, with a circle sized by the value at risk it covers, and clicking a station filters the queue. Next to it, a simulator recomputes the strategy client by client in DAX when the value of each unit paid on time or the action effects change. In the base scenario, the dashboard's strategy is identical to the notebook's for all 156,333 clients, and the dashboard shows this check.
- **Living payment booklet (Client card):** the stubs appear month by month, the action stamp comes in at the end and, below, the expected return of each of the four actions for that client explains the choice.

![Executive view](powerbi/prints/01_visao_executiva.png)

![Collections strategy](powerbi/prints/03_regua_de_cobranca.png)

![Client card](powerbi/prints/05_ficha_do_cliente.png)

The other pages are in [`powerbi/prints/`](powerbi/prints/). The dashboard project is in `powerbi/` in PBIP format (model in TMDL and report in JSON), which stores only the structure, without the data.

## Quality and tests

`run_pipeline.py` stops at the first problem, before any result is written with wrong data:

- **SQL checks before the model** (`sql/07_quality_checks.sql`): each raw installment becomes exactly one staging row, no installment is left without a contract, the three cutoff dates exist, targets and percentages are within the right ranges, there are no negative values and `client_base` matches the -365 cutoff. Known facts about the data (installments without payment, clients without an expected amount) appear as warnings on every run.
- **Automated tests** (`tests/`, 34 tests with pytest): feature preparation, capture metrics, gain curve, PSI, the strategy's decision rule and the A/B test sample size, with edge cases (ties, missing values, clients not eligible for renegotiation).
- **Checks on the Power BI tables** (`sql/08_output_checks.sql`): every client has a score and an action, probabilities and deciles within the right ranges, expected value at risk equal to probability × amount, no repeated queue positions, renegotiation only for eligible clients and the dashboard views with one client per row and each installment in the right column of the booklet.

## Limitations

- **Every client made a new application on day 0.** Clients who apply again tend to be up to date, which probably lowers the observed late rate.
- **Registration data come after the cutoff.** That is why they are left out of the model and only appear in the exploratory analysis and in the dashboard.
- **Approximate expected schedule.** The amount expected at the cutoff assumes installments every 30 days, based on each contract's terms. In the reconciliation, the expected total was 1.1% below what was actually billed, and 80 clients had no expected amount.
- **Unpaid installments barely appear in the data** (1,152 installments, under 0.01% of the total). In practice, the target measures "paid more than 15 days late", not "stopped paying".
- **Moderate performance** (AUC of 0.75), consistent with a model that only knows the payment history with the lender itself, without credit bureau data.
- **Action effects estimated by assumption.** The dataset has no collections experiment; the effects come from studies in other countries and go through sensitivity analysis. The test that would measure them is planned in [`docs/teste_ab.md`](docs/teste_ab.md).

## Structure

```
sql/                  collections_risk database in three layers (raw, staging, analytics), quality checks (07 and 08) and dashboard views (09)
  exploration/        queries behind the rules, with commented results
src/
  db.py               SQL Server connection, table reads and writes
  load_raw.py         loads the CSVs into the raw layer
  eda.py              exploratory analysis functions
  modeling.py         features, models, cutoff dates, capture metrics and stability (PSI)
  strategy.py         cost-and-return strategy: costs, effects and each client's action
  experiment.py       sample size and minimum detectable effect for the A/B test
tests/                automated tests for src/ functions (pytest)
notebooks/
  01_exploracao       who pays late and what their history says about it (training portfolio)
  02_modelo           model choice on training data, test on the following year, calibration and current portfolio scores
  03_validacao_no_tempo  the test repeated in another year, standard vs over-time validation, stability and calibration
  04_regua_de_cobranca  expected-value queue and each client's action by cost and return
  05_plano_teste_ab   size, cost and detectable effect of the tests that would measure the assumptions
powerbi/              dashboard project in PBIP (model and report, no data) and page screenshots
run_pipeline.py       runs the whole project in order: SQL, checks, tests, notebooks and dashboard views
docs/
  decisoes.md         project decisions, with alternatives and reasons
  dicionario_de_dados.md  tables and columns, from the original data to the Power BI tables
  teste_ab.md         A/B test plan: design, metrics, size, decision rules and safeguards
  resumo_executivo.md one-page summary for management
README_en.md          this page
```

## How to reproduce

**Requirements:** Windows with SQL Server (the project used Developer edition 2025) reachable on `localhost` with Windows authentication, [ODBC Driver 18 for SQL Server](https://learn.microsoft.com/sql/connect/odbc/download-odbc-driver-for-sql-server) and conda.

1. Accept the rules of the [Home Credit Default Risk](https://www.kaggle.com/competitions/home-credit-default-risk) competition on Kaggle, download the data and extract the CSVs into `data/raw/`. The rules do not allow redistributing the files, so they are not in the repository.
2. Create and activate the environment:
   ```bash
   conda env create -f environment.yml
   conda activate collections-risk
   ```
3. Run the whole project with one command: it creates the database, loads the CSVs (about 15 minutes), runs the SQL scripts 03 to 06, which end with reconciliation queries printed to the terminal, the quality checks and the tests, executes the notebooks in order and creates the dashboard views:
   ```bash
   python run_pipeline.py
   ```
   After the first load, `python run_pipeline.py --skip-load` reruns only the transformations and notebooks (about 4 minutes).

4. Open `powerbi/BI Priorização de Cobrança.pbip` in Power BI Desktop and click **Refresh**. The connection is to `localhost`, database `collections_risk`, with Windows authentication.

To run step by step, the SQL scripts can also be executed in SSMS or with `sqlcmd -S localhost -E -C -i <file>`, the load with `python src/load_raw.py`, the tests with `python -m pytest tests` and the notebooks in `jupyter lab`.

## Data

Public [Home Credit Default Risk](https://www.kaggle.com/competitions/home-credit-default-risk) dataset from Kaggle. Three of its seven tables are used: installment payment history, contracts and client applications.

## License

The code is released under the MIT license ([`LICENSE`](LICENSE)). The Home Credit data is not part of the repository or the license: it follows the competition rules on Kaggle.
