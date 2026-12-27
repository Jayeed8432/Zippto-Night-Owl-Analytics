# Zippto Night Owl - M5 Interactive Dashboard

This Streamlit dashboard presents the validated Zippto Night Owl M1-M4 business analysis using the cleaned orders, experiment assignments, stores, rider costs, and cost sheet.

## Features

- KPI overview: delivered orders, GMV, AOV and contribution margin per delivered order
- Night versus day orders, AOV, on-time percentage and contribution margin
- City revenue and contribution margin comparison
- Customer repeat rate and order frequency
- Free-delivery versus control experiment outcomes
- City, week, hour-band and experiment-group filters

## Validated scope

- Analysis period: 28 September 2026 to 22 November 2026
- Night: 00:00:00 through 03:59:59 IST
- Store-night scope: 16 night-enabled stores for 56 validated nights
- Full store-night cost: INR 2,060,800
- Test orders are excluded
- Negative refund rows are not counted as new orders

## Project structure

```text
Zippto-Night-Owl/
├── app.py
├── requirements.txt
├── README.md
├── .gitignore
├── data/
│   └── cleaned_orders.csv
├── dataset/
│   └── raw/
└── notebooks/
    └── 01_data_exploration.ipynb
```

## Local setup

Create and activate a Python virtual environment, then install dependencies:

```powershell
python -m venv .venv
.venv\Scripts\Activate.ps1
python -m pip install -r requirements.txt
```

Run the dashboard:

```powershell
streamlit run app.py
```

Open the local URL shown by Streamlit, typically `http://localhost:8501`.

## Public deployment

Deploy this repository to Streamlit Community Cloud:

1. Push the project to GitHub.
2. Sign in to Streamlit Community Cloud.
3. Create a new app from the repository.
4. Set the main file path to `app.py`.
5. Use Python 3.11 or newer.
6. Deploy and share the public app URL.

The app reads files relative to `app.py`, so no absolute local paths are required.
