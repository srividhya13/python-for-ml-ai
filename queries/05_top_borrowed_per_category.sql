-- 05_top_borrowed_per_category.sql
-- Q: What are the 3 most-borrowed titles in each category?
--
-- Demonstrates : CTE (WITH), RANK() OVER (PARTITION BY), filtering a window result
-- Expected     : ~24-30 rows (8 categories x 3, plus ties)
--
-- WHY A CTE IS REQUIRED HERE, NOT OPTIONAL:
--   You CANNOT write  WHERE RANK() OVER (...) <= 3.
--   SQL's logical execution order is FROM -> WHERE -> GROUP BY -> HAVING ->
--   SELECT -> window functions -> ORDER BY. Window functions run AFTER WHERE,
--   so the rank does not exist yet when WHERE is evaluated. The CTE forces the
--   ranking to complete in one step so the outer query can filter on it in a
--   second step. Same reason you cannot put a window function in HAVING.
--
-- WHY RANK() AND NOT ROW_NUMBER():
--   If two titles are genuinely tied at 40 loans each, ROW_NUMBER() picks a
--   winner arbitrarily and silently drops the other. RANK() gives both the same
--   rank and shows both -- honest about the tie. That is why the row count can
--   exceed 24. For a leaderboard, ties are real information.

WITH title_loans AS (
    SELECT
        b.book_id,
        b.title,
        b.author,
        b.category,
        COUNT(i.issue_id) AS times_borrowed
    FROM books b
    INNER JOIN book_copies bc ON bc.book_id = b.book_id
    INNER JOIN issues      i  ON i.copy_id  = bc.copy_id
    GROUP BY b.book_id, b.title, b.author, b.category
),
ranked AS (
    SELECT
        title_loans.*,
        RANK() OVER (PARTITION BY category ORDER BY times_borrowed DESC) AS rnk
    FROM title_loans
)
SELECT
    category,
    rnk AS rank_in_category,
    title,
    author,
    times_borrowed
FROM ranked
WHERE rnk <= 3
ORDER BY category, rnk, title;
