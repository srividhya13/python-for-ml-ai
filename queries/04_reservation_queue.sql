-- 04_reservation_queue.sql
-- Q: For every title with people waiting, what is each member's position in
--    the queue?
--
-- Demonstrates : ROW_NUMBER() OVER (PARTITION BY ... ORDER BY ...)
-- Expected     : ~22 rows across ~8 titles
--
-- WHY ROW_NUMBER AND NOT RANK:
--   A queue position must be unique -- no two people can both be "2nd in line".
--   RANK() would give 1,1,3 on a tie and DENSE_RANK() 1,1,2. ROW_NUMBER() always
--   gives 1,2,3. reserved_at is a DATETIME (not DATE) precisely so ties are
--   effectively impossible and the ordering is deterministic.
--
-- WHY PARTITION BY book_id:
--   The queue restarts at 1 for each title. PARTITION BY is the window-function
--   equivalent of GROUP BY -- except it does NOT collapse rows. Every reservation
--   stays visible AND gets its position. That is the difference: GROUP BY reduces,
--   PARTITION BY annotates.

SELECT
    b.title,
    b.author,
    m.full_name    AS member_name,
    m.email,
    r.reserved_at,
    ROW_NUMBER() OVER (PARTITION BY r.book_id ORDER BY r.reserved_at) AS queue_position
FROM reservations r
INNER JOIN books   b ON b.book_id   = r.book_id
INNER JOIN members m ON m.member_id = r.member_id
WHERE r.status = 'PENDING'
ORDER BY b.title, queue_position;
