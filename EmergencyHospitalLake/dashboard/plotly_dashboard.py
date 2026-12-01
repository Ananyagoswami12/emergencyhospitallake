"""Interactive Plotly/Dash dashboard for Emergency & Hospital Resource Intelligence.

Run from the project root with:
  .\scripts\run_plotly_dashboard.ps1 -Install -DbPort 55432
"""
from __future__ import annotations

import os
from pathlib import Path

import pandas as pd
import plotly.express as px
import plotly.graph_objects as go
import psycopg
from psycopg.rows import dict_row
from dash import Dash, Input, Output, callback, dash_table, dcc, html
from dotenv import load_dotenv

PROJECT_ROOT = Path(__file__).resolve().parents[1]
load_dotenv(PROJECT_ROOT / ".env")

DB_SETTINGS = {
    "host": os.getenv("DB_HOST", "localhost"),
    "port": int(os.getenv("DB_PORT", os.getenv("POSTGRES_HOST_PORT", "5432"))),
    "dbname": os.getenv("POSTGRES_DB", "dw"),
    "user": os.getenv("POSTGRES_USER", "dw"),
    "password": os.getenv("POSTGRES_PASSWORD", "dw"),
}
DASH_PORT = int(os.getenv("DASH_PORT", "8050"))
PLOT_TEMPLATE = "plotly_white"


def query_frame(sql: str, parameters: tuple | list = ()) -> pd.DataFrame:
    """Return a DataFrame from a parameterised PostgreSQL query."""
    with psycopg.connect(**DB_SETTINGS, row_factory=dict_row) as connection:
        rows = connection.execute(sql, parameters).fetchall()
    return pd.DataFrame(rows)


def metadata() -> tuple[str, str, list[dict[str, str]]]:
    """Fetch default filter bounds and department options once at application start."""
    dates = query_frame("SELECT min(arrival_date) AS min_date, max(arrival_date) AS max_date FROM vw_dashboard_ed_visits")
    departments = query_frame(
        "SELECT DISTINCT department_name FROM vw_dashboard_ed_visits ORDER BY department_name"
    )
    return (
        str(dates.loc[0, "min_date"]),
        str(dates.loc[0, "max_date"]),
        [{"label": item, "value": item} for item in departments["department_name"].tolist()],
    )


def filtered_visits(start_date: str, end_date: str, departments: list[str] | None) -> pd.DataFrame:
    clauses = ["arrival_date BETWEEN %s AND %s"]
    parameters: list[object] = [start_date, end_date]
    if departments:
        clauses.append("department_name = ANY(%s)")
        parameters.append(departments)
    return query_frame(
        "SELECT * FROM vw_dashboard_ed_visits WHERE " + " AND ".join(clauses),
        parameters,
    )


def filtered_beds(start_date: str, end_date: str, departments: list[str] | None) -> pd.DataFrame:
    clauses = ["snapshot_date BETWEEN %s AND %s"]
    parameters: list[object] = [start_date, end_date]
    if departments:
        clauses.append("department_name = ANY(%s)")
        parameters.append(departments)
    return query_frame(
        "SELECT * FROM vw_dashboard_bed_history WHERE " + " AND ".join(clauses),
        parameters,
    )


def latest_per_department(history: pd.DataFrame) -> pd.DataFrame:
    if history.empty:
        return history
    return (
        history.sort_values("snapshot_ts")
        .drop_duplicates(subset="department_id", keep="last")
        .sort_values("department_name")
    )


def empty_figure(message: str) -> go.Figure:
    figure = go.Figure()
    figure.add_annotation(text=message, showarrow=False, font={"size": 18, "color": "#475569"})
    figure.update_layout(template=PLOT_TEMPLATE, xaxis={"visible": False}, yaxis={"visible": False})
    return figure


def apply_layout(figure: go.Figure, title: str) -> go.Figure:
    figure.update_layout(
        template=PLOT_TEMPLATE,
        title={"text": title, "x": 0.03, "xanchor": "left"},
        margin={"l": 50, "r": 30, "t": 60, "b": 45},
        hovermode="x unified",
        font={"family": "Segoe UI, Arial, sans-serif"},
    )
    return figure


def card(label: str, value: str) -> html.Div:
    return html.Div(
        [html.Div(label, className="kpi-label"), html.Div(value, className="kpi-value")],
        className="kpi-card",
    )


MIN_DATE, MAX_DATE, DEPARTMENT_OPTIONS = metadata()
app = Dash(__name__, title="Emergency & Hospital Resource Intelligence")
server = app.server

app.layout = html.Div(
    className="app-shell",
    children=[
        html.Header(
            [
                html.H1("Emergency & Hospital Resource Intelligence"),
                html.P("Operational analytics from the validated PostgreSQL warehouse"),
            ],
            className="header",
        ),
        html.Div(
            "Synthetic data only. Metrics are descriptive operational indicators, not clinical decision support.",
            className="notice",
        ),
        html.Div(
            [
                html.Div(
                    [
                        html.Label("Arrival date range", className="filter-label"),
                        dcc.DatePickerRange(
                            id="date-range",
                            min_date_allowed=MIN_DATE,
                            max_date_allowed=MAX_DATE,
                            start_date=MIN_DATE,
                            end_date=MAX_DATE,
                            display_format="DD MMM YYYY",
                        ),
                    ]
                ),
                html.Div(
                    [
                        html.Label("Department", className="filter-label"),
                        dcc.Dropdown(
                            id="department-filter",
                            options=DEPARTMENT_OPTIONS,
                            multi=True,
                            placeholder="All departments",
                        ),
                    ]
                ),
                html.Button("Refresh data", id="refresh-button", n_clicks=0, className="refresh"),
            ],
            className="filters",
        ),
        html.Div(id="kpi-row", className="kpi-grid"),
        html.H2("Emergency activity and waiting intervals", className="section-title"),
        html.Div(
            [
                html.Div(dcc.Graph(id="daily-arrivals"), className="chart-panel"),
                html.Div(dcc.Graph(id="hourly-arrivals"), className="chart-panel"),
                html.Div(dcc.Graph(id="department-waits"), className="chart-panel"),
                html.Div(dcc.Graph(id="triage-distribution"), className="chart-panel"),
            ],
            className="chart-grid",
        ),
        html.H2("Capacity and department workload", className="section-title"),
        html.Div(
            [
                html.Div(dcc.Graph(id="department-workload"), className="chart-panel"),
                html.Div(dcc.Graph(id="bed-occupancy"), className="chart-panel"),
                html.Div(dcc.Graph(id="bed-trend"), className="chart-panel"),
            ],
            className="chart-grid",
        ),
        html.Section(
            [
                html.H2("Latest ETL data-quality summary"),
                dash_table.DataTable(
                    id="quality-table",
                    page_size=10,
                    style_table={"overflowX": "auto"},
                    style_cell={"fontFamily": "Segoe UI, Arial", "fontSize": 13, "padding": "8px", "whiteSpace": "normal", "height": "auto"},
                    style_header={"backgroundColor": "#102a43", "color": "white", "fontWeight": "bold"},
                ),
            ],
            className="quality-panel",
        ),
        html.Footer(
            "Definitions: high acuity is configured demo triage levels 1–2. Current beds use the latest snapshot per department in the selected date range.",
            className="footer",
        ),
    ],
)


@callback(
    Output("kpi-row", "children"),
    Output("daily-arrivals", "figure"),
    Output("hourly-arrivals", "figure"),
    Output("department-waits", "figure"),
    Output("triage-distribution", "figure"),
    Output("department-workload", "figure"),
    Output("bed-occupancy", "figure"),
    Output("bed-trend", "figure"),
    Output("quality-table", "data"),
    Output("quality-table", "columns"),
    Input("date-range", "start_date"),
    Input("date-range", "end_date"),
    Input("department-filter", "value"),
    Input("refresh-button", "n_clicks"),
)
def render_dashboard(start_date: str, end_date: str, departments: list[str] | None, _: int):
    visits = filtered_visits(start_date, end_date, departments)
    beds = filtered_beds(start_date, end_date, departments)
    latest_beds = latest_per_department(beds)
    quality = query_frame(
        """
        SELECT source_dataset, rejection_reason, count(*) AS rejected_rows
        FROM etl_rejects
        WHERE run_id = (
            SELECT run_id FROM etl_runs WHERE status = 'SUCCESS' ORDER BY completed_at DESC LIMIT 1
        )
        GROUP BY source_dataset, rejection_reason
        ORDER BY source_dataset, rejection_reason
        """
    )

    if visits.empty:
        blank = empty_figure("No accepted visits match the selected filters.")
        quality_data = quality.to_dict("records")
        columns = [{"name": name.replace("_", " ").title(), "id": name} for name in quality.columns]
        return [card("Total emergency visits", "0")], blank, blank, blank, blank, blank, blank, blank, quality_data, columns

    total_visits = len(visits)
    avg_arrival_to_triage = visits["arrival_to_triage_minutes"].mean()
    avg_triage_to_provider = visits["triage_to_provider_minutes"].mean()
    high_acuity_pct = 100 * visits["is_high_acuity"].astype(bool).mean()
    latest_available = int(latest_beds["available_beds"].sum()) if not latest_beds.empty else 0
    latest_occupancy = (
        100 * latest_beds["occupied_beds"].sum() / latest_beds["staffed_beds"].sum()
        if not latest_beds.empty and latest_beds["staffed_beds"].sum() else 0
    )
    cards = [
        card("Total emergency visits", f"{total_visits:,}"),
        card("Average arrival-to-triage", f"{avg_arrival_to_triage:.1f} min"),
        card("Average triage-to-provider", f"{avg_triage_to_provider:.1f} min"),
        card("Configured high-acuity visits", f"{high_acuity_pct:.1f}%"),
        card("Latest bed occupancy", f"{latest_occupancy:.1f}%"),
        card("Latest available beds", f"{latest_available:,}"),
    ]

    daily = visits.groupby("arrival_date", as_index=False).size().rename(columns={"size": "visits"})
    daily_figure = apply_layout(px.line(daily, x="arrival_date", y="visits", markers=True, color_discrete_sequence=["#1f6feb"]), "Daily emergency arrivals")
    daily_figure.update_xaxes(title=None)
    daily_figure.update_yaxes(title="Visits", rangemode="tozero")

    hourly = visits.groupby("arrival_hour", as_index=False).size().rename(columns={"size": "visits"})
    hourly = hourly.set_index("arrival_hour").reindex(range(24), fill_value=0).rename_axis("arrival_hour").reset_index()
    hourly_figure = apply_layout(px.bar(hourly, x="arrival_hour", y="visits", color_discrete_sequence=["#0f766e"]), "Arrivals by hour")
    hourly_figure.update_xaxes(title="Arrival hour", dtick=1)
    hourly_figure.update_yaxes(title="Visits", rangemode="tozero")

    waits = visits.groupby("department_name", as_index=False).agg(
        arrival_to_triage_minutes=("arrival_to_triage_minutes", "mean"),
        triage_to_provider_minutes=("triage_to_provider_minutes", "mean"),
    ).sort_values("arrival_to_triage_minutes", ascending=True)
    waits_figure = apply_layout(
        px.bar(
            waits,
            x=["arrival_to_triage_minutes", "triage_to_provider_minutes"],
            y="department_name",
            orientation="h",
            barmode="group",
            labels={"value": "Average minutes", "variable": "Interval", "department_name": "Department"},
            color_discrete_sequence=["#1f6feb", "#b45309"],
        ),
        "Average waiting intervals by department",
    )
    waits_figure.for_each_trace(lambda trace: trace.update(name=trace.name.replace("_", " ").replace("minutes", "").title()))

    triage = visits.groupby("triage_level", as_index=False).size().rename(columns={"size": "visits"})
    triage_figure = apply_layout(px.pie(triage, names="triage_level", values="visits", hole=0.5, color_discrete_sequence=px.colors.sequential.Blues_r), "Triage distribution")
    triage_figure.update_traces(textinfo="label+percent")

    workload = visits.groupby(["department_name", "arrival_hour"], as_index=False).size().rename(columns={"size": "visits"})
    workload_figure = apply_layout(px.density_heatmap(workload, x="arrival_hour", y="department_name", z="visits", histfunc="sum", color_continuous_scale="Blues"), "Department workload heatmap")
    workload_figure.update_xaxes(title="Arrival hour", dtick=1)
    workload_figure.update_yaxes(title="Department")

    if latest_beds.empty:
        occupancy_figure = empty_figure("No bed snapshots match the selected filters.")
    else:
        occupancy_figure = apply_layout(
            px.bar(latest_beds, x="department_name", y="occupancy_pct", color="occupancy_pct", color_continuous_scale="YlOrRd", range_y=[0, 100]),
            "Latest bed occupancy by department",
        )
        occupancy_figure.update_xaxes(title="Department")
        occupancy_figure.update_yaxes(title="Occupancy %")
        occupancy_figure.add_hline(y=85, line_dash="dash", line_color="#b45309", annotation_text="85% reporting threshold")

    if beds.empty:
        trend_figure = empty_figure("No bed snapshots match the selected filters.")
    else:
        trend_figure = apply_layout(px.line(beds, x="snapshot_ts", y="occupancy_pct", color="department_name", markers=True), "Bed occupancy trend")
        trend_figure.update_xaxes(title=None)
        trend_figure.update_yaxes(title="Occupancy %", range=[0, 100])

    quality_data = quality.to_dict("records")
    quality_columns = [{"name": name.replace("_", " ").title(), "id": name} for name in quality.columns]
    return cards, daily_figure, hourly_figure, waits_figure, triage_figure, workload_figure, occupancy_figure, trend_figure, quality_data, quality_columns


if __name__ == "__main__":
    print(f"Dashboard ready: http://127.0.0.1:{DASH_PORT}")
    print(f"PostgreSQL source: {DB_SETTINGS['host']}:{DB_SETTINGS['port']}/{DB_SETTINGS['dbname']}")
    app.run(host="127.0.0.1", port=DASH_PORT, debug=False)
