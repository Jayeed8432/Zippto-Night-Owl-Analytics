# Zippto Night Owl: are late-night orders making or losing money?

Data analysis project for India AI Open, Round 2 (Data Analyst, Gen AI).

**Live dashboard:** https://zippto-night-owl-analytics-a4smdlrdnjhefscx3wpxys.streamlit.app/

## Main findings

Period: 28 September to 22 November 2026. Night means 00:00 to 04:00 IST.

- Contribution margin per delivered order: night −₹21.52, day ₹97.17.
- Night orders are 16.89% of delivered orders.
- All four cities lose money at night. Hyderabad is worst per order (−₹52.14).
- Free delivery raised delivered night orders per assigned user by 14.85%, but margin per user fell by ₹19.32.

## Where to look

| Path | Contents |
|---|---|
| `reports/Zippto_Night_Owl_Final_Report.pdf` | Full report with all 12 answers and queries |
| `reports/Zippto_Night_Owl_CFO_Memo.pdf` | One-page CFO memo |
| `reports/M1` to `M7` (`.md`) | Data quality, unit economics, questions, experiment, AI usage |
| `sql/` | DuckDB queries |
| `notebooks/01_data_exploration.ipynb` | Cleaning and analysis |
| `app.py` | Streamlit dashboard |
| `data/`, `dataset/raw/` | Cleaned and raw data |

## Run locally

```powershell
python -m venv .venv
.venv\Scripts\Activate.ps1
python -m pip install -r requirements.txt
streamlit run app.py
```