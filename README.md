# NYC 311 DOHMH: Service Request SLA and Backlog Dashboard

A Power BI dashboard that tracks how well NYC 311 service requests handled by the Department of Health and Mental Hygiene (DOHMH) meet their response targets, what drives the misses, and how old the open backlog is.

**Tools:** Excel Power Query, SQL, Power BI (DAX)
**Data:** 40,876 service requests created 1 Jan to 30 Jun 2026, measured as of 14 Oct 2026

![Overview]("C:\Users\RAKSHANDA\OneDrive\Desktop\3rd project\Overview.png")

---

## Business questions

1. Are requests being closed within their SLA target, and is that changing month by month?
2. Which complaint types and boroughs cause most of the breaches?
3. How large and how old is the open backlog?

## Headline results

| Metric | Value |
|---|---|
| Total requests | 40,876 |
| Closed requests | 39,076 |
| Closed within SLA (Met) | 37,125 |
| Closed after SLA (Breached) | 1,951 |
| Open requests | 1,800 |
| SLA compliance (Met / Closed) | 95.0% |
| Median resolution time | 10.02 days |
| 90th percentile resolution time | 60.04 days |

## Key findings

- **SLA compliance fell in recent months.** It was 98.3% in February and 90.7% in June. April to June each month were below 97%.
- **Two complaint types cause most breaches.** Rodent (775) and Standing Water (429) account for 61.7% of all 1,951 breaches. The top 5 types account for 90.8%.
- **The Standing Water breaches come from one event.** All 429 breached Standing Water requests were closed on a single day, 28 Sep 2026, which points to a bulk closure and not steady work.
- **Staten Island has the highest breach rate.** 12.6% of its closed requests breached, against 5.0% overall. Queens follows at 8.7%. Queens has the most breaches by count (685).
- **Every open request is over 90 days old.** 1,027 are 91-180 days old and 773 are 181+ days old.
- **The backlog is concentrated.** The top 5 complaint types hold 1,483 of the 1,800 open requests (82.4%). Construction Lead Dust alone has 692.
- **Resolution times have a long tail.** The 90th percentile (60.04 days) is about 6 times the median (10.02 days): most requests close quickly, but a small group takes much longer.

## Suggested actions

These follow from the findings above. They are suggestions for review, not results.

1. Review the Rodent and Standing Water process first, since they drive 61.7% of breaches.
2. Investigate why all breached Standing Water requests were closed on 28 Sep 2026.
3. Work through the 773 requests older than 180 days, and look at the Construction Lead Dust backlog (692 open).
4. Track monthly SLA compliance after the May-June fall, and check workload in Staten Island.

## Dashboard pages

| Page | What it shows |
|---|---|
| Overview | Volume, closed and open counts, median resolution time, monthly requests with SLA compliance, open backlog by age, key insights |
| Drivers | Top 10 complaint types by breaches, breach % by borough, breached vs met for the top 5 types, median vs P90 resolution time |
| Definitions | Every metric explained in plain English, plus notes and limitations |

![Drivers]("C:\Users\RAKSHANDA\OneDrive\Desktop\3rd project\Overview.png")
![Definitions]("C:\Users\RAKSHANDA\OneDrive\Desktop\3rd project\Overview.png")

## Approach

1. **Prepare the data** with Excel Power Query (cleaning, dates, complaint types).
2. **Define SLA targets** in a lookup table of 37 complaint types: 30 days by default and 60 days for five types.
3. **Analyse in SQL**: SLA status counts, monthly trends, breach drivers, resolution percentiles and the backlog split.
4. **Build the report in Power BI** with DAX measures (SLA Met, Breached, Breach %, Open Requests, Median and P90 resolution days, top-driver shares, age bands).
5. **Validate** each Power BI measure against the SQL and Excel results before using it on a page.

## Assumptions and limitations

- **SLA targets are analyst-defined**, not official NYC targets (30 days by default, 60 days for five complaint types).
- The extract covers requests created 1 Jan to 30 Jun 2026, so it is not a full-year view.
- "Open" means no closed date as of 14 Oct 2026, and ages are measured to that date.
- SLA compliance uses closed requests only, so recent months may look different as open requests are closed.
- 82 closed requests have no borough and are shown as "Unspecified".

## Author

Rakshanda Ghogale, aspiring Data Analyst, Mumbai, India
