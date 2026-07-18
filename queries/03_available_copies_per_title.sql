-- 03_available_copies_per_title.sql
-- Q: For every title, how many copies does the library own and how many are
--    on the shelf right now?
--
-- Demonstrates : chained LEFT JOIN, conditional aggregation, the ON-vs-WHERE trap
-- Expected     : 104 rows (ALL titles, including the 3 that own zero copies)
--
-- *** THE TRAP -- this is the query to understand ***
--
--   Writing it this way LOOKS right and is WRONG:
--
--       FROM books b
--       LEFT JOIN book_copies bc ON bc.book_id = b.book_id
--       LEFT JOIN issues i       ON i.copy_id  = bc.copy_id
--       WHERE i.return_date IS NULL          <-- kills the outer join
--
--   For a title with no copy currently out, the LEFT JOIN produces NULL in
--   every issues column. WHERE then tests NULL IS NULL -> TRUE, so it survives...
--   but any title whose copies are ALL out gets rows where return_date IS NOT
--   NULL and is silently dropped. Move an open-loan filter into WHERE and the
--   LEFT JOIN degrades into an INNER JOIN. 66 titles vanish.
--
--   THE FIX: the condition belongs in the ON clause, where it filters what the
--   join MATCHES -- not in WHERE, which filters what SURVIVES the join.
--   ON runs during the join; WHERE runs after it. That ordering is the whole
--   answer, and it is the classic tough-join interview question.

SELECT
    b.book_id,
    b.title,
    b.author,
    b.category,
    COUNT(DISTINCT bc.copy_id)                                   AS copies_owned,
    COUNT(DISTINCT CASE WHEN bc.copy_status = 'ACTIVE'
                        THEN bc.copy_id END)                     AS copies_active,
    COUNT(DISTINCT i.copy_id)                                    AS copies_on_loan,
    COUNT(DISTINCT CASE WHEN bc.copy_status = 'ACTIVE'
                        THEN bc.copy_id END)
      - COUNT(DISTINCT i.copy_id)                                AS copies_available
FROM books b
LEFT JOIN book_copies bc
       ON bc.book_id = b.book_id
LEFT JOIN issues i
       ON i.copy_id = bc.copy_id
      AND i.return_date IS NULL          -- <-- in ON, NOT in WHERE. This is the point.
GROUP BY b.book_id, b.title, b.author, b.category
ORDER BY copies_available ASC, b.title;
