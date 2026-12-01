# Suggested Presentation Outline

1. **Title and team (20 sec):** Emergency & Hospital Resource Intelligence; identify the two members and their workstreams.
2. **Problem and scope (35 sec):** operational visibility for arrivals, waits, workload, and beds; synthetic data only; no treatment decisions.
3. **Architecture (45 sec):** show raw CSV → MinIO → staging → SQL ETL/rejects → star schema → Plotly browser dashboard.
4. **Data contract and quality (45 sec):** show five files, privacy-safe fields, and intentional defects/reject audit.
5. **Infrastructure demo (45 sec):** Docker health and MinIO `raw` bucket.
6. **ETL and warehouse (60 sec):** show `COPY` counts, one rejection example, table grains, and a fact sample.
7. **Analytics (55 sec):** run/view one inflow, waiting-time, workload, and latest-bed query; distinguish the three time measures.
8. **Dashboard (75 sec):** browser overview, arrivals, wait/triage, workload, bed trends, filters, and reject table. Reconcile a KPI card to SQL.
9. **Testing, limitations, next steps (30 sec):** test checklist, no causal/clinical claims, extensions.
10. **Close (15 sec):** each member states their contribution and answers questions.
