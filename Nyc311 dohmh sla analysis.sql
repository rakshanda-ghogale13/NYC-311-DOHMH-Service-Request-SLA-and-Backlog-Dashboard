-- =====================================================================================
-- NYC 311 SERVICE REQUESTS: SLA AND BACKLOG ANALYSIS (agency DOHMH, created 1 Jan - 30 Jun 2026)
-- =====================================================================================
-- Question: what share of Department of Health and Mental Hygiene (DOHMH) service requests meet
--           an SLA-style target, where does the backlog sit, and what drove the May-June drop?
--
-- Data:   NYC Open Data, "311 Service Requests from 2020 to Present" (dataset id erm2-nwe9),
--         filtered to agency = DOHMH, created 2026-01-01 to 2026-06-30. 40,876 requests.
--         Data as-of date = latest closed_date in the extract = 2026-10-14.
-- Tool:   MySQL 8.0.
--
-- DEFINITIONS (same as the Excel MIS pack and the Power BI dashboard)
--   Open            closed_date is blank (no closure recorded in the data).
--   turnaround_days closed_date minus created_date, in days. Stored with 4 decimals in MySQL.
--   completed days  turnaround_days rounded DOWN to whole days (turnaround_full_days).
--   SLA target      30 days by default; 60 days for Food Establishment, Smoking or Vaping,
--                   Mobile Food Vendor, Non-Residential Heat and Tattooing.
--                   ASSUMPTION: these are analyst-defined targets, NOT official NYC targets.
--                   (DOHMH requests have no usable due_date in the source data.)
--   Met / Breached  closed with completed days <= / > the SLA target.
--   % met (closed)  Met / closed requests.
--   % met (all)     Met / (closed + open requests that are already past their SLA target).
-- =====================================================================================
 
-- =====================================================================================
-- PART 1-4: SETUP, LOAD, CLEAN, SLA TARGETS
-- =====================================================================================
CREATE DATABASE IF NOT EXISTS nyc311;
USE nyc311;

-- Workbench blocks UPDATE statements that have no key column in the WHERE (Error 1175).
-- Our UPDATEs below are intentional, so switch that protection off for this session.
SET SQL_SAFE_UPDATES = 0;
-- ---------------------------------------------------------------------
-- 1. STAGING TABLE: everything as text, so the load cannot fail on types
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS stg_requests;
CREATE TABLE stg_requests (
    unique_key                     VARCHAR(20),
    created_date                   VARCHAR(40),
    closed_date                    VARCHAR(40),
    agency                         VARCHAR(20),
    agency_name                    VARCHAR(150),
    complaint_type                 VARCHAR(100),
    descriptor                     VARCHAR(150),
    location_type                  VARCHAR(100),
    incident_zip                   VARCHAR(20),
    borough                        VARCHAR(30),
    status                         VARCHAR(30),
    due_date                       VARCHAR(40),
    resolution_description         TEXT,
    resolution_action_updated_date VARCHAR(40),
    open_data_channel_type         VARCHAR(30),
    community_board                VARCHAR(60)
    );

-- CHECK 1 (expected: 40876 rows, 40876 distinct keys)
SELECT COUNT(*) AS rows_loaded, COUNT(DISTINCT unique_key) AS distinct_keys FROM stg_requests;
 
-- CHECK 2: raw date text before converting. Expected: like 2026-01-01T05:05:12.000
SELECT unique_key, created_date, closed_date FROM stg_requests LIMIT 5;

-- ---------------------------------------------------------------------
-- 2. CLEAN TABLE: real data types, trimmed text, blank closed_date = NULL
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS requests;
CREATE TABLE requests AS
SELECT
    CAST(unique_key AS UNSIGNED)                                           AS unique_key,
    STR_TO_DATE(LEFT(created_date, 19), '%Y-%m-%dT%H:%i:%s')               AS created_date,
    CASE WHEN closed_date IS NULL OR TRIM(closed_date) = '' THEN NULL
         ELSE STR_TO_DATE(LEFT(closed_date, 19), '%Y-%m-%dT%H:%i:%s') END  AS closed_date,
    TRIM(agency)                 AS agency,
    TRIM(complaint_type)         AS complaint_type,
    TRIM(descriptor)             AS descriptor,
    TRIM(location_type)          AS location_type,
    TRIM(borough)                AS borough,
    TRIM(status)                 AS status,
    TRIM(open_data_channel_type) AS channel,
    TRIM(community_board)        AS community_board
FROM stg_requests;

ALTER TABLE requests ADD PRIMARY KEY (unique_key);
CREATE INDEX idx_requests_type    ON requests(complaint_type);
CREATE INDEX idx_requests_created ON requests(created_date);

-- Derived columns
ALTER TABLE requests
    ADD COLUMN created_month        DATE,
    ADD COLUMN turnaround_days      DECIMAL(12,6),
    ADD COLUMN turnaround_full_days INT;
    
UPDATE requests SET created_month = DATE_FORMAT(created_date, '%Y-%m-01');
UPDATE requests
SET turnaround_days      = TIMESTAMPDIFF(SECOND, created_date, closed_date) / 86400,
    turnaround_full_days = FLOOR(TIMESTAMPDIFF(SECOND, created_date, closed_date) / 86400)
WHERE closed_date IS NOT NULL;

-- CHECK 3: clean table counts
--   expected: total 40876 | with_closed 39076 | open 1800 | bad_created_dates 0
--             | closed_before_created 0
SELECT
    COUNT(*)                                                   AS total,
    SUM(closed_date IS NOT NULL)                               AS with_closed,
    SUM(closed_date IS NULL)                                   AS open_requests,
    SUM(created_date IS NULL)                                  AS bad_created_dates,
    SUM(closed_date IS NOT NULL AND closed_date < created_date) AS closed_before_created
FROM requests;

-- CHECK 4: the ~60-day cluster
--   expected: 10344
SELECT COUNT(*) AS near_60_days
FROM requests
WHERE turnaround_days BETWEEN 59.9 AND 60.1;

-- ---------------------------------------------------------------------
-- 3. SLA TARGETS (same rule as Excel: default 30 days, 60 days for five types)
--    These targets are an analyst assumption, not official NYC targets.
-- ---------------------------------------------------------------------
DROP TABLE IF EXISTS sla_target;
CREATE TABLE sla_target AS
SELECT DISTINCT complaint_type, 30 AS sla_days
FROM requests;

UPDATE sla_target
SET sla_days = 60
WHERE complaint_type IN ('Food Establishment', 'Smoking or Vaping', 'Mobile Food Vendor',
                         'Non-Residential Heat', 'Tattooing');
                         
-- CHECK 5: expected 37 complaint types, 5 of them with 60 days
SELECT COUNT(*) AS complaint_types, SUM(sla_days = 60) AS with_60_day_target FROM sla_target;

DROP VIEW IF EXISTS v_requests;
CREATE VIEW v_requests AS
SELECT r.*,
       s.sla_days,
       CASE WHEN r.closed_date IS NULL                  THEN 'Open'
            WHEN r.turnaround_full_days <= s.sla_days   THEN 'Met'
            ELSE 'Breached' END                         AS sla_status
FROM requests r
JOIN sla_target s ON s.complaint_type = r.complaint_type;

-- CHECK 6 (THE BIG ONE)
--   expected: Breached 1951 | Met 37125 | Open 1800 | total 40876
SELECT sla_status, COUNT(*) AS requests
FROM v_requests
GROUP BY sla_status WITH ROLLUP;

-- =====================================================================================
-- PART 5: ANALYSIS QUERIES
-- =====================================================================================
USE nyc311;

-- ---------------------------------------------------------------------
-- Q0. MySQL version. Window functions (used from Q4 onwards) need 8.0 or higher.
-- ---------------------------------------------------------------------
SELECT VERSION() AS mysql_version;

-- ---------------------------------------------------------------------
-- Q1. Data as-of date (latest closure in the extract). Expected: 2026-10-14
-- ---------------------------------------------------------------------
SET @asof = (SELECT DATE(MAX(closed_date)) FROM requests);
SELECT @asof AS data_as_of;

-- ---------------------------------------------------------------------
-- Q2. Headline KPIs (the as-of date is calculated inside the query)
-- Expected: requests 40876 | closed 39076 | open 1800 | open_past_sla 1800
--           met 37125 | breached 1951 | pct_met_closed 95.01 | pct_met_all 90.82
-- ---------------------------------------------------------------------
SELECT
    COUNT(*)                                              AS requests,
    SUM(v.sla_status <> 'Open')                           AS closed,
    SUM(v.sla_status = 'Open')                            AS open_requests,
    SUM(v.sla_status = 'Open'
        AND FLOOR(TIMESTAMPDIFF(SECOND, v.created_date, a.asof) / 86400)
            > v.sla_days)                                     AS open_past_sla,
    SUM(v.sla_status = 'Met')                             AS met,
    SUM(v.sla_status = 'Breached')                        AS breached,
    ROUND(100 * SUM(v.sla_status = 'Met') / SUM(v.sla_status <> 'Open'), 2) AS pct_met_closed,
    ROUND(100 * SUM(v.sla_status = 'Met')
          / (SUM(v.sla_status <> 'Open')
             + SUM(v.sla_status = 'Open'
                   AND FLOOR(TIMESTAMPDIFF(SECOND, v.created_date, a.asof) / 86400)
                       > v.sla_days)), 2) AS pct_met_all
FROM v_requests v
CROSS JOIN (SELECT DATE(MAX(closed_date)) AS asof FROM requests) a;

-- ---------------------------------------------------------------------
-- Q3. Monthly KPI report (matches the Monthly_KPI sheet in the Excel pack)
-- Expected (month: requests / closed / met / breached / open / pct_met_closed)
--   Jan 5665/5462/5303/159/203/97.09   Feb 5392/5220/5132/88/172/98.31
--   Mar 6824/6558/6432/126/266/98.08   Apr 6922/6640/6388/252/282/96.20
--   May 8142/7766/7130/636/376/91.81   Jun 7931/7430/6740/690/501/90.71
-- ---------------------------------------------------------------------
SELECT
    created_month,
    COUNT(*)                                   AS requests,
    SUM(sla_status <> 'Open')                  AS closed,
    SUM(sla_status = 'Met')                    AS met,
    SUM(sla_status = 'Breached')               AS breached,
    SUM(sla_status = 'Open')                   AS open_requests,
    ROUND(100 * SUM(sla_status = 'Met') / SUM(sla_status <> 'Open'), 2) AS pct_met_closed
FROM v_requests
GROUP BY created_month
ORDER BY created_month;

-- ---------------------------------------------------------------------
-- Q4. MEDIAN turnaround days (MySQL has no MEDIAN function)
-- Expected: about 10.0229 (Excel: 10.02295139)
-- Idea: number the closed requests from fastest to slowest, then take the middle one
--       (or the average of the two middle ones when the count is even).
-- ---------------------------------------------------------------------
WITH ranked AS (
    SELECT turnaround_days,
           ROW_NUMBER() OVER (ORDER BY turnaround_days) AS rn,
           COUNT(*)     OVER ()                         AS n
    FROM requests
    WHERE turnaround_days IS NOT NULL
)
SELECT ROUND(AVG(turnaround_days), 4) AS median_days
FROM ranked
WHERE rn IN (FLOOR((n + 1) / 2), CEIL((n + 1) / 2));

-- ---------------------------------------------------------------------
-- Q5. 90th PERCENTILE turnaround days (same method as Excel PERCENTILE.INC)
-- Expected: about 60.0440 (Excel: 60.04402199)
-- ---------------------------------------------------------------------
WITH ranked AS (
    SELECT turnaround_days,
           ROW_NUMBER() OVER (ORDER BY turnaround_days) AS rn,
           COUNT(*)     OVER ()                         AS n
    FROM requests
    WHERE turnaround_days IS NOT NULL
),
pos AS (
    SELECT 1 + 0.9 * (MAX(n) - 1) AS p FROM ranked
)
SELECT ROUND(lo.turnaround_days
             + (pos.p - FLOOR(pos.p)) * (hi.turnaround_days - lo.turnaround_days), 4) AS p90_days
FROM pos
JOIN ranked lo ON lo.rn = FLOOR(pos.p)
JOIN ranked hi ON hi.rn = FLOOR(pos.p) + 1;

-- ---------------------------------------------------------------------
-- Q6. Median days by complaint type (PARTITION BY = one median per type)
-- Expected for the top 5 (closed / median):
--   Rodent 11871 / 3.52          Food Establishment 6907 / 60.01
--   Indoor Air Quality 5430 / 1.13   Smoking or Vaping 4560 / 58.92
--   Unsanitary Animal Pvt Property 1669 / 2.01
-- ---------------------------------------------------------------------
WITH ranked AS (
    SELECT complaint_type, turnaround_days,
           ROW_NUMBER() OVER (PARTITION BY complaint_type ORDER BY turnaround_days) AS rn,
           COUNT(*)     OVER (PARTITION BY complaint_type)                          AS n
    FROM requests
    WHERE turnaround_days IS NOT NULL
)
SELECT complaint_type,
       MAX(n)                           AS closed_requests,
       ROUND(AVG(turnaround_days), 2)   AS median_days
FROM ranked
WHERE rn IN (FLOOR((n + 1) / 2), CEIL((n + 1) / 2))
GROUP BY complaint_type
ORDER BY closed_requests DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- Q7. Month-over-month change in volume (LAG looks at the previous row)
-- Expected pct_change: Jan NULL | Feb -4.8 | Mar 26.6 | Apr 1.4 | May 17.6 | Jun -2.6
-- ---------------------------------------------------------------------
SELECT
    created_month,
    COUNT(*)                                             AS requests,
    LAG(COUNT(*)) OVER (ORDER BY created_month)          AS previous_month,
    ROUND(100 * (COUNT(*) / LAG(COUNT(*)) OVER (ORDER BY created_month) - 1), 1) AS pct_change
FROM requests
GROUP BY created_month
ORDER BY created_month;

-- ---------------------------------------------------------------------
-- Q8. Open backlog by age band (works on its own: as-of date calculated inside)
-- Expected: 91-180 days = 1027 | 181+ days = 773 | total 1800
-- ---------------------------------------------------------------------
SELECT
    CASE WHEN age <= 30  THEN '0-30 days'
         WHEN age <= 90  THEN '31-90 days'
         WHEN age <= 180 THEN '91-180 days'
         ELSE '181+ days' END   AS age_band,
    COUNT(*)                    AS open_requests
FROM (
    SELECT FLOOR(TIMESTAMPDIFF(SECOND, r.created_date, a.asof) / 86400) AS age
    FROM requests r
    CROSS JOIN (SELECT DATE(MAX(closed_date)) AS asof FROM requests) a
    WHERE r.closed_date IS NULL
) t
GROUP BY age_band
ORDER BY MIN(age);

-- ---------------------------------------------------------------------
-- Q9. Top 5 complaint types by open requests
-- Expected: Construction Lead Dust 692 | Rodent 289 | Unleashed Dog 289 |
--           Illegal Animal Kept as Pet 108 | Harboring Bees/Wasps 105   (total 1483 = 82% of 1800)
-- ---------------------------------------------------------------------
SELECT complaint_type, COUNT(*) AS open_requests
FROM v_requests
WHERE sla_status = 'Open'
GROUP BY complaint_type
ORDER BY open_requests DESC, complaint_type
LIMIT 5;

-- ---------------------------------------------------------------------
-- Q10. Top 3 complaint types by breaches inside each borough (RANK ... PARTITION BY borough).
--      No Excel result to compare with, so check the sanity total below: 1951.
-- ---------------------------------------------------------------------
WITH b AS (
    SELECT borough, complaint_type, COUNT(*) AS breaches
    FROM v_requests
    WHERE sla_status = 'Breached'
    GROUP BY borough, complaint_type
),
r AS (
    SELECT b.*, RANK() OVER (PARTITION BY borough ORDER BY breaches DESC) AS rnk
    FROM b
)
SELECT borough, rnk, complaint_type, breaches
FROM r
WHERE rnk <= 3
ORDER BY borough, rnk, complaint_type;

-- Sanity total for Q10 (expected 1951)
SELECT COUNT(*) AS breached_total FROM v_requests WHERE sla_status = 'Breached';

-- ---------------------------------------------------------------------
-- Q11. Test the May-June finding: how much of the May-June breaches come from
--      Rodent and Standing Water?  Expected: about 73% (about 968 of 1326)
-- ---------------------------------------------------------------------
SELECT
    COUNT(*)                                                         AS breaches_may_jun,
    SUM(complaint_type IN ('Rodent', 'Standing Water'))              AS rodent_and_standing_water,
    ROUND(100 * SUM(complaint_type IN ('Rodent', 'Standing Water')) / COUNT(*), 1) AS pct_share
FROM v_requests
WHERE sla_status = 'Breached'
  AND created_month IN ('2026-05-01', '2026-06-01');
  
-- ---------------------------------------------------------------------
-- Q12. Busiest closure days (was a batch closing effect present?)
-- Expected top 5: 2026-06-23 506 | 2026-09-28 430 | 2026-06-02 416 | 2026-06-15 415
--                  | 2026-04-27 382
-- ---------------------------------------------------------------------
SELECT DATE(closed_date) AS closed_day, COUNT(*) AS closures
FROM requests
WHERE closed_date IS NOT NULL
GROUP BY DATE(closed_date)
ORDER BY closures DESC
LIMIT 5;

-- ---------------------------------------------------------------------
-- Q13. What was closed on 28 Sep 2026? Total must equal the 430 from Q12.
--      Result: 429 are Standing Water requests created Apr (29), May (180) and Jun (220).
-- ---------------------------------------------------------------------
SELECT created_month, complaint_type, COUNT(*) AS closures
FROM requests
WHERE DATE(closed_date) = '2026-09-28'
GROUP BY created_month, complaint_type
ORDER BY closures DESC
LIMIT 10;
 
-- ---------------------------------------------------------------------
-- Q14. Confirm: are ALL Standing Water breaches closed on 28 Sep 2026?
-- Expected: 429 (Standing Water has 429 breaches in total)
-- ---------------------------------------------------------------------
SELECT COUNT(*) AS standing_water_breaches_closed_28_sep
FROM v_requests
WHERE complaint_type = 'Standing Water'
  AND sla_status = 'Breached'
  AND DATE(closed_date) = '2026-09-28';
  
-- ---------------------------------------------------------------------
-- Q15. Breaches by closure day and complaint type (does clustering also happen for Rodent?)
-- Expected top rows: 2026-09-28 Standing Water 429, then Rodent days of 41, 41, 38, 35, 34, 30
--   and Food Poisoning days of 37 and 26. Rodent breaches are spread over many dates.
-- ---------------------------------------------------------------------
SELECT DATE(closed_date) AS closed_day, complaint_type, COUNT(*) AS breaches
FROM v_requests
WHERE sla_status = 'Breached'
GROUP BY DATE(closed_date), complaint_type
ORDER BY breaches DESC
LIMIT 10;
 
-- ---------------------------------------------------------------------
-- Q16. Sensitivity: % met (closed) without the Standing Water bulk closure
-- Expected: 96.06  (headline figure with it: 95.01)
-- ---------------------------------------------------------------------
SELECT ROUND(100 * SUM(sla_status = 'Met') / SUM(sla_status <> 'Open'), 2) AS pct_met_excl_sw_bulk
FROM v_requests
WHERE NOT (complaint_type = 'Standing Water' AND DATE(closed_date) = '2026-09-28');

-- ---------------------------------------------------------------------
-- EXTRA CHECKS
-- ---------------------------------------------------------------------
-- Q17. Status vs closed date (data quality).
-- Expected: Closed 39063 / 39063 | In Progress 1811 / 13 | Unspecified 2 / 0
SELECT status, COUNT(*) AS requests, SUM(closed_date IS NOT NULL) AS with_closed_date
FROM requests
GROUP BY status
ORDER BY requests DESC;

-- Q18. The ~60-day closure cluster by complaint type.
-- Expected: Food Establishment 5911 | Smoking or Vaping 2199 | Mobile Food Vendor 1236 |
--           Non-Residential Heat 840 | Tattooing 101   (total of the five: 10287 of 10344)
SELECT complaint_type, COUNT(*) AS closed_near_60_days
FROM requests
WHERE turnaround_days BETWEEN 59.9 AND 60.1
GROUP BY complaint_type
ORDER BY closed_near_60_days DESC
LIMIT 5;

-- =====================================================================================
-- PART 6: FINDINGS (every number below comes from the queries above)
-- =====================================================================================
-- 1. 95.01% of the 39,076 closed requests met their SLA target (Q2). Counting the 1,800 open
--    requests as missed (all are past their target), the figure is 90.82%.
-- 2. Monthly volume rose from 5,665 requests (Jan) to 8,142 (May) and 7,931 (Jun) (Q3, Q7),
--    while % met (closed) fell from 98.31% (Feb) and 98.08% (Mar) to 91.81% (May) and 90.71% (Jun).
-- 3. Rodent and Standing Water account for 968 of the 1,326 May-June breaches, 73.0% (Q11).
-- 4. All 429 Standing Water breaches (requests created Apr-Jun) were closed on one day,
--    28 Sep 2026 (Q13, Q14), which looks like a bulk closure. Excluding it, % met (closed) would
--    be 96.06% instead of 95.01% (Q16). Rodent breaches are spread across many closure dates,
--    with at most 41 on a single day (Q15). The reason for the bulk closure is not in the data.
-- 5. The open backlog is 1,800 requests (4.4%): 1,027 are 91-180 days old and 773 are 181+ days
--    old (Q8). Five complaint types hold 1,483 of them (82%) (Q9). All 692 Construction Lead Dust
--    requests are open: no closure is recorded in the data.
-- 6. 10,344 closed requests (26.5% of closed) took 59.9-60.1 days, almost all in five complaint
--    types (Q18). Median turnaround is about 10.02 days and the 90th percentile about 60.04 days
--    (Q4, Q5), so a single average would mislead. The cause of the 60-day pattern is not in
--    the data.
-- 7. Data quality: 40,876 unique request keys, no duplicates, no request closed before it was
--    created (CHECK 1, CHECK 3). 13 requests have status In Progress although they have a closed
--    date (Q17). The due_date column is empty for every DOHMH request.
--
-- LIMITATIONS
--   * SLA targets are analyst-defined. The 60-day targets were set from the observed closing
--     pattern, so compliance for those five types is close to 100% by construction.
--   * Open means "no closure recorded in the extract"; it does not prove the work is unresolved.
--   * The as-of date is taken from the latest closure, not from the date the data was downloaded.
--   * The extract covers requests created Jan-Jun 2026 only, for one agency.
 