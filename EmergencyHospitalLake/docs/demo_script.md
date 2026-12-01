# 5–7 Minute Demonstration Script

**0:00–0:35 — Member A:** “Our project is Emergency & Hospital Resource Intelligence. It gives operational visibility into synthetic emergency arrivals, waiting intervals, departmental workload, and recorded bed capacity. It is descriptive reporting only; it does not make clinical decisions.”

**0:35–1:10 — Member B:** “The complete flow is shown here: deterministic CSVs enter MinIO as raw objects. We stream them with MinIO Client into PostgreSQL text staging. SQL validates and rejects bad rows, then rebuilds a small star schema. SQL and our Plotly browser dashboard both read warehouse data.”

**1:10–1:40 — Member A:** “These are our five privacy-safe source files. Patients have only a synthetic key and age band. We deliberately generated realistic quality errors such as duplicate IDs, malformed timestamps, unknown departments, and impossible bed counts so the pipeline has something meaningful to validate.”

**1:40–2:15 — Member B:** “Here is `docker compose ps`: MinIO and PostgreSQL are healthy. In the MinIO console, the `raw` bucket contains all source files. We use persistent volumes, so ordinary shutdown does not erase the lake or warehouse.”

**2:15–3:00 — Member B:** “This is the ingestion command pattern: `mc cat` streams a lake object into PostgreSQL `COPY FROM STDIN`. These staging counts match the source files. In transformation, raw text is trimmed/standardised and validation failures go into `etl_rejects`; we do not silently remove them.”

**3:00–3:40 — Member A:** “This rejection summary shows the intentional examples. An accepted emergency-visit fact always has one unique visit and valid triage record. Arrival-to-triage, triage-to-provider, and ED length of stay are stored separately. Bed facts are historical department snapshots.”

**3:40–4:20 — Member B:** “This SQL output shows the overview KPIs and waiting-time percentiles. For current beds we choose the latest snapshot for each department. We never add historical snapshot counts together. High acuity is explicitly configured as demo levels 1 and 2—not a universal medical standard.”

**4:20–5:35 — Member A:** “In our Plotly browser dashboard, the overview contains total visits, the two wait metrics, configured high-acuity percentage, current occupancy, and latest available beds. The charts show arrival peaks, waiting distributions, triage, workload heatmaps, bed trends, and the latest ETL reject summary. Users can filter by date and department. The KPI cards match the SQL views we just displayed.”

**5:35–6:15 — Both:** “We tested services, raw files, staging counts, duplicate/timestamp/reference/bed validation, warehouse loads, analytics, browser-dashboard response, reruns, and privacy. Member A owned data, dashboard, and documentation. Member B owned Docker, lake, database, and ETL. Both validated the end-to-end result.”
