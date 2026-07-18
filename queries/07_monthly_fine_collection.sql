-- 07_monthly_fine_collection.sql
-- Q: How much fine revenue was collected each month, and what is the running
--    cumulative total?
--
-- Demonstrates : DATE_FORMAT grouping, conditional aggregation,
--                SUM() OVER (ORDER BY ...) running total
-- Expected     : ~16 rows (one per month with fine activity)
--
-- HOW THE RUNNING TOTAL WORKS:
--   SUM(x) OVER (ORDER BY month) has an implicit frame:
--       RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
--   -- every row from the start of the window up to this one. Adding ORDER BY
--   to a window aggregate is what turns it from a total into a running total.
--   Without ORDER BY, SUM() OVER () returns the SAME grand total on every row.
--   That one clause is the entire difference.
--
-- WHY DECIMAL, NOT FLOAT:
--   These are money columns. FLOAT is binary floating point and cannot represent
--   0.10 exactly, so 120 fines summed would drift and never reconcile against
--   the cash drawer. DECIMAL(8,2) is exact base-10.
--
-- WHY THE CASE INSIDE SUM:
--   Assessed and collected are different questions. A WHERE status='PAID' would
--   hide months where fines were raised but nothing was paid. Conditional
--   aggregation keeps every month visible and reports both figures side by side.

WITH monthly AS (
    SELECT
        DATE_FORMAT(assessed_date, '%Y-%m')                         AS fine_month,
        COUNT(*)                                                    AS fines_raised,
        SUM(amount)                                                 AS amount_assessed,
        SUM(CASE WHEN status = 'PAID'   THEN amount ELSE 0 END)     AS amount_collected,
        SUM(CASE WHEN status = 'UNPAID' THEN amount ELSE 0 END)     AS amount_outstanding,
        SUM(CASE WHEN status = 'WAIVED' THEN amount ELSE 0 END)     AS amount_waived
    FROM fines
    GROUP BY DATE_FORMAT(assessed_date, '%Y-%m')
)
SELECT
    fine_month,
    fines_raised,
    amount_assessed,
    amount_collected,
    amount_outstanding,
    amount_waived,
    SUM(amount_collected) OVER (ORDER BY fine_month) AS running_total_collected
FROM monthly
ORDER BY fine_month;
