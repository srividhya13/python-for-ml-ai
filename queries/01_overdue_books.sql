-- 01_overdue_books.sql
-- Q: Which books are currently out AND past their due date, and who has them?
--
-- Demonstrates : 4-table INNER JOIN, IS NULL as a state test, date arithmetic
-- Expected     : ~23 rows
--
-- WHY BOTH FILTERS ARE NEEDED:
--   return_date IS NULL  alone -> everything currently out, including the 17
--                                 loans that are not yet due.
--   due_date < CURDATE() alone -> every loan whose due date has passed,
--                                 including the ~500 already returned on time.
--   Together = still out AND already late. That is what "overdue" means.

SELECT
    m.full_name,
    m.email,
    b.title,
    bc.rfid_tag,
    i.issue_date,
    i.due_date,
    DATEDIFF(CURDATE(), i.due_date) AS days_overdue
FROM issues i
INNER JOIN book_copies bc ON bc.copy_id   = i.copy_id
INNER JOIN books       b  ON b.book_id    = bc.book_id
INNER JOIN members     m  ON m.member_id  = i.member_id
WHERE i.return_date IS NULL
  AND i.due_date < CURDATE()
ORDER BY days_overdue DESC, m.full_name;
