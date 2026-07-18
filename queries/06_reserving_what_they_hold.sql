-- 06_reserving_what_they_hold.sql
-- Q: Which members have a PENDING reservation on a title they ALREADY have out?
--    (A real desk problem -- they should renew, not queue behind themselves.)
--
-- Demonstrates : correlated subquery with EXISTS, semi-join
-- Expected     : 6 rows
--
-- WHY EXISTS AND NOT A JOIN:
--   A JOIN would duplicate the reservation row once per matching open loan -- if
--   the member holds 2 copies of the same title, the reservation appears twice.
--   EXISTS asks a yes/no question and stops at the first match. It returns rows
--   from the LEFT side only, never multiplies them. That is a SEMI-JOIN.
--
-- WHY IT IS "CORRELATED":
--   The inner query references r.member_id and r.book_id from the outer query,
--   so it cannot run standalone -- it is re-evaluated per outer row. That is the
--   definition of a correlated subquery.
--
-- WHY NOT  NOT IN:
--   For the inverse of this question, NOT IN silently returns ZERO rows if the
--   subquery yields even one NULL, because  x NOT IN (1, NULL)  evaluates to
--   UNKNOWN, never TRUE. NOT EXISTS is NULL-safe. Same three-valued logic that
--   lets CHECK (return_date >= issue_date) accept NULLs.

SELECT
    m.full_name,
    m.email,
    b.title,
    r.reserved_at,
    r.status
FROM reservations r
INNER JOIN members m ON m.member_id = r.member_id
INNER JOIN books   b ON b.book_id   = r.book_id
WHERE r.status = 'PENDING'
  AND EXISTS (
        SELECT 1
        FROM issues i
        INNER JOIN book_copies bc ON bc.copy_id = i.copy_id
        WHERE i.member_id     = r.member_id     -- correlated to the outer row
          AND bc.book_id      = r.book_id       -- correlated to the outer row
          AND i.return_date IS NULL             -- ...and still holding it
  )
ORDER BY r.reserved_at;
