-- 09_member_borrowing_history.sql
-- Q: For the 10 most active members, show every loan with its sequence number,
--    the gap since their previous borrow, and whether it came back late.
--
-- Demonstrates : CTE, IN-subquery, ROW_NUMBER(), LAG(), COUNT() OVER (),
--                CASE over a NULL-bearing column
-- Expected     : ~150-200 rows
--
-- WHAT LAG() DOES:
--   LAG(issue_date) OVER (PARTITION BY member_id ORDER BY issue_date) reaches
--   BACKWARDS to the previous row inside that member's window. It is how you
--   compare a row to its neighbour without self-joining the table to itself.
--   The first loan per member has no previous row -> LAG returns NULL -> the
--   gap is NULL. That NULL is correct and meaningful: there was no prior borrow.
--
-- WHY THE STATUS CASE ORDERS ITS BRANCHES THIS WAY:
--   CASE evaluates top-down and stops at the first TRUE. return_date IS NULL
--   must be tested FIRST -- otherwise  return_date > due_date  on an open loan
--   evaluates to UNKNOWN (not TRUE), falls through, and an overdue book that is
--   still out gets silently labelled 'ON TIME'. Three-valued logic again.
--
-- WHY COUNT(*) OVER (PARTITION BY member_id):
--   Puts each member's lifetime total on EVERY one of their rows, without
--   collapsing them and without a second query. GROUP BY cannot do this --
--   it would destroy the per-loan detail.

WITH top_members AS (
    SELECT member_id
    FROM issues
    GROUP BY member_id
    ORDER BY COUNT(*) DESC
    LIMIT 10
)
SELECT
    m.full_name,
    ROW_NUMBER() OVER (PARTITION BY i.member_id ORDER BY i.issue_date) AS loan_seq,
    COUNT(*)     OVER (PARTITION BY i.member_id)                       AS lifetime_loans,
    b.title,
    i.issue_date,
    i.due_date,
    i.return_date,
    LAG(i.issue_date) OVER (PARTITION BY i.member_id ORDER BY i.issue_date)
        AS previous_issue_date,
    DATEDIFF(
        i.issue_date,
        LAG(i.issue_date) OVER (PARTITION BY i.member_id ORDER BY i.issue_date)
    ) AS days_since_previous_borrow,
    CASE
        WHEN i.return_date IS NULL  AND i.due_date < CURDATE() THEN 'OVERDUE - STILL OUT'
        WHEN i.return_date IS NULL                             THEN 'ON LOAN'
        WHEN i.return_date > i.due_date                        THEN 'RETURNED LATE'
        ELSE                                                        'RETURNED ON TIME'
    END AS loan_status
FROM issues i
INNER JOIN members     m  ON m.member_id = i.member_id
INNER JOIN book_copies bc ON bc.copy_id  = i.copy_id
INNER JOIN books       b  ON b.book_id   = bc.book_id
WHERE i.member_id IN (SELECT member_id FROM top_members)
ORDER BY m.full_name, loan_seq;
