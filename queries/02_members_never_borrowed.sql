-- 02_members_never_borrowed.sql
-- Q: Which members have never borrowed anything?
--
-- Demonstrates : LEFT JOIN -> anti-join (the "find rows that do NOT match" pattern)
-- Expected     : 8 rows
--
-- HOW AN ANTI-JOIN WORKS:
--   LEFT JOIN keeps every member, matched or not. Unmatched members get NULL
--   in every issues column. Filtering WHERE i.issue_id IS NULL therefore keeps
--   exactly the members that had NO match -- the rows the join failed to find.
--   i.issue_id is chosen deliberately: it is the PK, so it can NEVER be NULL
--   in a real matched row. A nullable column here would be a bug.

SELECT
    m.member_id,
    m.full_name,
    m.email,
    m.join_date
FROM members m
LEFT JOIN issues i ON i.member_id = m.member_id
WHERE i.issue_id IS NULL
ORDER BY m.join_date;
