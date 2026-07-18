# Library Management System — RFID Circulation Database

A MySQL 8.0 database modelling the **circulation** side of a library: the
borrow → return → reserve → fine loop, driven by RFID tags on physical books.

Seven tables, a generated dataset with edge cases planted on purpose, and nine
queries that each exist to answer one real operational question.

> **Scope note — why "circulation" and not "library management".**
> Circulation is the library term for the borrowing lifecycle, and it names
> exactly the slice this repo models. Acquisitions, vendor purchasing,
> cataloguing/call numbers, notifications, and role-based auth are **deliberately
> out of scope**. Every table here earns its place by supporting a question the
> circulation desk actually asks.

---

## Quick start

```sql
-- 1. Creates library_db and all 7 tables. Re-runnable from zero.
SOURCE schema.sql;

-- 2. ~2,000 lines of generated data. Also re-runnable.
SOURCE seed.sql;

-- 3. Any query
SOURCE queries/01_overdue_books.sql;
```

Or in MySQL Workbench: **File → Open SQL Script** → run `schema.sql`, then
`seed.sql`.

Verify the load:

| table | rows |
|---|---|
| members | 50 |
| books | 104 |
| book_copies | 236 |
| issues | 541 |
| reservations | 80 |
| fines | 120 |
| rfid_scans | 795 |

---

## Schema

```mermaid
erDiagram
    members ||--o{ issues : "borrows"
    members ||--o{ reservations : "places"
    books ||--o{ book_copies : "exists physically as"
    books ||--o{ reservations : "is reserved as a title"
    book_copies ||--o{ issues : "is lent as"
    book_copies |o--o{ reservations : "fulfils"
    issues ||--o{ fines : "incurs"
    book_copies }o..o{ rfid_scans : "matched by tag at QUERY time (no FK)"

    members {
        int member_id PK
        varchar email UK "unique, mutable"
        date membership_expiry
    }
    books {
        int book_id PK "the TITLE - a concept"
        char isbn UK "externally controlled"
        varchar category
    }
    book_copies {
        int copy_id PK "the PHYSICAL object"
        int book_id FK
        varchar rfid_tag UK "one tag per copy"
        enum copy_status "ACTIVE/LOST/DAMAGED/WITHDRAWN"
    }
    issues {
        int issue_id PK
        int copy_id FK "a COPY, not a title"
        int member_id FK
        date due_date
        date return_date "NULL = still out"
    }
    reservations {
        int reservation_id PK
        int book_id FK "a TITLE, not a copy"
        datetime reserved_at "queue order"
        int fulfilled_by_copy_id FK "NULL until satisfied"
    }
    fines {
        int fine_id PK
        int issue_id FK "NOT unique - see #5"
        decimal amount "DECIMAL(8,2), never FLOAT"
    }
    rfid_scans {
        int scan_id PK
        varchar rfid_tag "raw string - NO FK"
        enum scan_type "ISSUE/RETURN/INVENTORY"
    }
```

---

## Design decisions

### 1. `books` and `book_copies` are separate tables

A library owns five physical copies of one title. The common shortcut is a
single table with a `num_copies` integer — and then *"is this book available?"*
becomes unanswerable, because there is no row representing the object a member
is actually holding.

Splitting them means:

- **An RFID tag lives on `book_copies`, not `books`.** You tag objects, not
  concepts. This is the physical reality the schema has to match.
- **`issues` references a copy**, so the database knows *which* object is out
  and who has it.
- **Availability becomes a join**, not a counter that can drift out of sync.

### 2. There is no `is_available` flag

Availability is **derived**, never stored:

```sql
-- a copy is out  <=>  it has an issue row with no return date
LEFT JOIN issues i ON i.copy_id = bc.copy_id AND i.return_date IS NULL
```

A stored flag would need a second write on every issue and every return. If
either write fails, the flag lies and nothing errors — the classic denormalised
bug. Deriving it means it cannot be wrong.

`copy_status` still exists because it carries a **different kind of fact**:
`LOST`, `DAMAGED`, `WITHDRAWN` describe the object itself, not whether someone
currently has it. "On loan" and "damaged" are orthogonal.

### 3. `return_date IS NULL` means the book is out

Not a status column. One nullable date carries the state, which makes the two
most common questions trivial:

- currently out → `WHERE return_date IS NULL`
- never borrowed → `LEFT JOIN … WHERE issue_id IS NULL` (an anti-join)

### 4. Surrogate keys over natural keys

`member_id` exists even though `email` is already `UNIQUE`. Email is
**mutable** — a member switching to a new address would orphan every child row —
and it is 254 characters wide in every foreign key.

Same for `books`: ISBN is `UNIQUE` but is not the primary key, because it is
**externally controlled** (typos, reassignment, mis-scans), 13 bytes wide in
every FK, and some books simply have no ISBN — pre-1970 titles, theses,
self-published works. A primary key cannot be NULL.

*(A new edition receives a new ISBN, so it is a new row in `books` — not a
changed value. The catalogue holds editions, which is why ancient works carry a
modern publication year.)*

### 5. `fines.issue_id` is deliberately not unique

One loan can be overdue **and** damaged — two different charges with two
different reasons. Forcing uniqueness would mean merging unrelated amounts into
one row and losing why each was raised. The cost: nothing stops two overdue
fines on the same loan. That is an application-layer rule.

`amount` is `DECIMAL(8,2)`, never `FLOAT`. Binary floating point cannot
represent `0.10` exactly, so 120 fines summed would drift and never reconcile
against the cash drawer. `DECIMAL` is exact base-10.

### 6. `rfid_scans` has no foreign key — on purpose

This is the most important decision in the schema.

A scanner reads a tag and emits a **string**. It has no idea whether that tag
maps to anything in the catalogue. If `rfid_scans.rfid_tag` were a foreign key
to `book_copies`, an unregistered or misread tag would be **rejected at insert**
and the event would vanish.

But that event is exactly what we need to see.

So the log stores raw truth and the join to `book_copies` happens **at query
time**. Unmatched tags surface as an anti-join
([query 08](queries/08_rfid_reconciliation.sql)). The FK would have bought
referential integrity at the cost of losing the anomalies — and for an event
log, fidelity beats integrity.

---

## Known limitations

**Nothing stops two open loans on the same copy.** Two rows in `issues` with the
same `copy_id` and both `return_date IS NULL` would be accepted.

This cannot be expressed declaratively in MySQL. It needs a *partial* (filtered)
unique index — "unique `copy_id` **where** `return_date IS NULL`" — which
PostgreSQL supports and MySQL does not. The options are a `BEFORE INSERT`
trigger or an application-layer check.

It is documented here rather than pretended away. `generate_seed.py` builds each
copy's loan history chronologically, so the shipped dataset does not violate the
invariant even though the schema cannot enforce it.

---

## The data

`seed.sql` is **generated**, not hand-written — `generate_seed.py` produces it
with a fixed random seed, so the output is reproducible. Both are committed.

The data is **engineered, not random**. Every query has rows planted for it to
find; without them, the queries would look correct and demonstrate nothing:

| planted case | count | proves |
|---|---|---|
| loans still out and past due | 23 | overdue detection |
| members who never borrowed | 8 | anti-join |
| titles owning **zero** copies | 3 | outer join keeps unmatched parents |
| titles with copies but **none on loan** | 66 | the `ON` vs `WHERE` trap |
| books with 3–5 pending reservations | 4 | queue ordering |
| members reserving a title they hold | 6 | correlated `EXISTS` |
| months with fine activity | 16 | running total |
| scans matching **no** copy | 30 | RFID reconciliation |
| `ISSUE` scans with no matching loan | 15 | desk-process errors |

Dates are anchored to the generation date, so re-running `generate_seed.py`
keeps "overdue" genuinely overdue.

---

## Queries

Each file's header comment states the question, the technique, and **why** the
query is written the way it is.

| # | Question | Technique | Rows |
|---|---|---|---|
| [01](queries/01_overdue_books.sql) | Who has a book that is out and late? | 4-table `INNER JOIN`, `IS NULL` | 23 |
| [02](queries/02_members_never_borrowed.sql) | Which members never borrowed? | `LEFT JOIN` → **anti-join** | 8 |
| [03](queries/03_available_copies_per_title.sql) | Copies owned vs. on the shelf | `LEFT JOIN`, conditional `COUNT` | 104 |
| [04](queries/04_reservation_queue.sql) | Who is next in line for a title? | `ROW_NUMBER() OVER (PARTITION BY)` | 20 |
| [05](queries/05_top_borrowed_per_category.sql) | Top 3 titles per category | CTE + `RANK()` | 30 |
| [06](queries/06_reserving_what_they_hold.sql) | Reserving a book they already hold | correlated `EXISTS` (semi-join) | 6 |
| [07](queries/07_monthly_fine_collection.sql) | Fine revenue + running total | `SUM() OVER (ORDER BY)` | 16 |
| [08](queries/08_rfid_reconciliation.sql) | Which scans reconcile to nothing? | anti-join, `UNION ALL`, `NOT EXISTS` | 45 |
| [09](queries/09_member_borrowing_history.sql) | Per-member loan timeline | `LAG()`, `COUNT() OVER`, `CASE` | 173 |

### The trap in query 03

Writing the open-loan filter in `WHERE` **looks** right and is wrong:

```sql
FROM books b
LEFT JOIN book_copies bc ON bc.book_id = b.book_id
LEFT JOIN issues i       ON i.copy_id  = bc.copy_id
WHERE i.return_date IS NULL          -- silently kills the outer join
```

`ON` filters what the join **matches**. `WHERE` filters what **survives** it —
and it runs *after* the join, so any title whose copies are all out gets rows
where `return_date IS NOT NULL`, fails the test, and disappears. The `LEFT JOIN`
degrades into an `INNER JOIN` with no error.

Measured on this dataset:

| filter placement | titles returned |
|---|---|
| in `WHERE` (wrong) | 50 |
| in `ON` (right) | **104** |

**54 titles lost silently.** The fix is one line — move the condition into `ON`.

### Three-valued logic

SQL has `TRUE`, `FALSE`, and **`UNKNOWN`**. Any comparison against `NULL`
returns `UNKNOWN`, and that single rule explains most of this schema:

- `CHECK (return_date >= issue_date)` accepts open loans, because a `CHECK`
  rejects only `FALSE` — and `NULL >= date` is `UNKNOWN`.
- `NOT IN (1, NULL)` is never `TRUE`, so it silently returns zero rows.
  `NOT EXISTS` is NULL-safe — which is why query 06 uses `EXISTS`.
- In query 09 the `CASE` tests `return_date IS NULL` **first**; otherwise
  `return_date > due_date` on an open loan is `UNKNOWN`, falls through, and an
  overdue book gets labelled "on time".

---

## Sample output

*Generated 2026-07-18. First four rows of each; run the files for the rest.*

**01 — Overdue books** (23 rows)

| full_name | title | rfid_tag | due_date | days_overdue |
|---|---|---|---|---|
| Vidya Nair | Linear Algebra Done Right | RFID-000198 | 2026-05-28 | 51 |
| Divya Srinivasan | Team of Rivals | RFID-000185 | 2026-05-29 | 50 |
| Siddharth Naidu | Design Patterns | RFID-000098 | 2026-05-30 | 49 |
| Arjun Malhotra | The Immortal Life of Henrietta Lacks | RFID-000062 | 2026-06-01 | 47 |

**02 — Members who never borrowed** (8 rows)

| member_id | full_name | email | join_date |
|---|---|---|---|
| 44 | Uma Sharma | uma.sharma@example.com | 2024-01-02 |
| 47 | Sanjana Bhatt | sanjana.bhatt@example.com | 2024-02-08 |
| 50 | Manoj Nair | manoj.nair@example.com | 2024-02-23 |
| 43 | Uma Iyer | uma.iyer@example.com | 2024-11-11 |

**03 — Availability per title** (104 rows — note `A Suitable Boy`: owned but not
`ACTIVE`, so nothing to lend)

| title | copies_owned | copies_active | copies_on_loan | copies_available |
|---|---|---|---|---|
| A Mathematician's Apology | 1 | 1 | 1 | 0 |
| A People's History of the United States | 1 | 1 | 1 | 0 |
| A Suitable Boy | 1 | 0 | 0 | 0 |
| Bad Samaritans | 1 | 0 | 0 | 0 |

**04 — Reservation queue** (20 rows)

| title | member_name | reserved_at | queue_position |
|---|---|---|---|
| A Mathematician's Apology | Harsha Krishnan | 2026-07-14 00:00:00 | 1 |
| Benjamin Franklin: An American Life | Sanjana Rao | 2026-07-12 00:00:00 | 1 |
| Benjamin Franklin: An American Life | Eshwar Srinivasan | 2026-07-13 00:00:00 | 2 |
| Benjamin Franklin: An American Life | Sanjana Pillai | 2026-07-14 00:00:00 | 3 |

**05 — Top 3 per category** (30 rows — 30, not 24, because `RANK()` shows ties)

| category | rank_in_category | title | times_borrowed |
|---|---|---|---|
| Biography | 1 | Leonardo da Vinci | 14 |
| Biography | 2 | Einstein: His Life and Universe | 10 |
| Biography | 3 | Wings of Fire | 9 |
| Economics | 1 | Freakonomics | 11 |

**06 — Reserving a title they already hold** (6 rows)

| full_name | title | reserved_at | status |
|---|---|---|---|
| Lakshmi Patel | Philosophical Investigations | 2026-07-11 00:00:00 | PENDING |
| Sneha Bhatt | Refactoring | 2026-07-13 00:00:00 | PENDING |
| Siddharth Naidu | Design Patterns | 2026-07-14 00:00:00 | PENDING |
| Lakshmi Menon | SPQR: A History of Ancient Rome | 2026-07-14 00:00:00 | PENDING |

**07 — Monthly fines + running total** (16 rows)

| fine_month | fines_raised | amount_assessed | amount_collected | running_total_collected |
|---|---|---|---|---|
| 2025-03 | 2 | 62.00 | 0.00 | 0.00 |
| 2025-04 | 2 | 58.00 | 48.00 | 48.00 |
| 2025-05 | 11 | 312.00 | 270.00 | 318.00 |
| 2025-06 | 7 | 226.00 | 136.00 | 454.00 |

**08 — RFID reconciliation** (45 rows: 15 `NO_LOAN` + 30 `UNKNOWN_TAG`)

| anomaly | scan_id | rfid_tag | scanned_at | scan_type |
|---|---|---|---|---|
| NO_LOAN | 669 | RFID-000093 | 2026-04-25 12:16:35 | ISSUE |
| NO_LOAN | 679 | RFID-000216 | 2026-05-01 11:44:16 | ISSUE |
| NO_LOAN | 699 | RFID-000006 | 2026-05-09 16:40:20 | ISSUE |
| NO_LOAN | 715 | RFID-000079 | 2026-05-19 13:13:55 | ISSUE |

Two anomalies, kept separate because they have different causes and different
owners: `UNKNOWN_TAG` is a physical/data-entry problem (misread, or a book never
registered); `NO_LOAN` is a process problem (the desk scanned an issue but the
transaction was never recorded).

**09 — Member borrowing history** (173 rows — note the first loan's `NULL` gap,
correct because there is no previous borrow)

| full_name | loan_seq | title | issue_date | days_since_previous_borrow | loan_status |
|---|---|---|---|---|---|
| Arjun Malhotra | 1 | The Myth of Sisyphus | 2025-02-19 | NULL | RETURNED ON TIME |
| Arjun Malhotra | 2 | Chaos: Making a New Science | 2025-05-16 | 86 | RETURNED LATE |
| Arjun Malhotra | 3 | Leonardo da Vinci | 2025-07-01 | 46 | RETURNED LATE |
| Arjun Malhotra | 4 | India After Gandhi | 2025-08-15 | 45 | RETURNED ON TIME |

---

## Repository

```
.
├── schema.sql            7 tables, DDL only, re-runnable from zero
├── generate_seed.py      builds seed.sql (fixed seed -> reproducible)
├── seed.sql              generated data -- do not hand-edit
├── queries/              9 queries, each with its rationale in the header
│   ├── 01_overdue_books.sql
│   ├── 02_members_never_borrowed.sql
│   ├── 03_available_copies_per_title.sql
│   ├── 04_reservation_queue.sql
│   ├── 05_top_borrowed_per_category.sql
│   ├── 06_reserving_what_they_hold.sql
│   ├── 07_monthly_fine_collection.sql
│   ├── 08_rfid_reconciliation.sql
│   └── 09_member_borrowing_history.sql
└── README.md
```

**Requires MySQL 8.0+** — window functions (`ROW_NUMBER`, `RANK`, `LAG`,
`SUM() OVER`) and `CHECK` constraint enforcement do not exist in 5.7.

Regenerate the data:

```bash
python3 generate_seed.py > seed.sql   # stdlib only, no dependencies
```
