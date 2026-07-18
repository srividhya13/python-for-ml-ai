-- 08_rfid_reconciliation.sql
-- Q: Which RFID scans cannot be reconciled against the catalogue or the loan log?
--
-- Demonstrates : LEFT JOIN anti-join on a de-normalised event log,
--                UNION ALL, correlated NOT EXISTS
-- Expected     : ~45 rows (30 unknown tags + ~15 desk errors)
--
-- *** WHY rfid_scans HAS NO FOREIGN KEY -- the design decision ***
--   A scanner reads a tag and emits a string. It has no idea whether that tag
--   maps to anything. If rfid_scans.rfid_tag were an FK to book_copies, an
--   unregistered or misread tag would be REJECTED AT INSERT and the event would
--   simply vanish -- but that event is exactly what this query needs to surface.
--   So the log stores raw truth and the join happens at QUERY time. The FK would
--   have bought referential integrity at the cost of losing the anomalies.
--   Integrity vs. fidelity: for an event log, fidelity wins.
--
-- TWO KINDS OF ANOMALY, DELIBERATELY SEPARATED:
--   UNKNOWN_TAG : the tag is on no copy at all -> misread, or a book that was
--                 never registered in the catalogue. Physical/data-entry problem.
--   NO_LOAN     : the tag IS a real copy and the desk scanned it as an ISSUE,
--                 but no loan was recorded that day -> the transaction was
--                 abandoned or the software dropped it. Process problem.
--   Different causes, different owners, different fixes. Merging them into one
--   "bad scans" count would tell the librarian nothing actionable.

-- Anomaly 1: scanned tag matches no physical copy
SELECT
    'UNKNOWN_TAG'   AS anomaly,
    s.scan_id,
    s.rfid_tag,
    s.scanned_at,
    s.scan_type,
    NULL            AS title
FROM rfid_scans s
LEFT JOIN book_copies bc ON bc.rfid_tag = s.rfid_tag
WHERE bc.copy_id IS NULL          -- the anti-join: no match was found

UNION ALL

-- Anomaly 2: real copy, scanned as ISSUE, but no loan recorded that day
SELECT
    'NO_LOAN'       AS anomaly,
    s.scan_id,
    s.rfid_tag,
    s.scanned_at,
    s.scan_type,
    b.title
FROM rfid_scans s
INNER JOIN book_copies bc ON bc.rfid_tag = s.rfid_tag
INNER JOIN books       b  ON b.book_id   = bc.book_id
WHERE s.scan_type = 'ISSUE'
  AND NOT EXISTS (
        SELECT 1
        FROM issues i
        WHERE i.copy_id    = bc.copy_id
          AND i.issue_date = DATE(s.scanned_at)
  )
ORDER BY anomaly, scanned_at;
