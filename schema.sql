-- =====================================================================
-- RFID-Based Library Management System
-- Schema definition (MySQL 8.0+)
--
-- Normalized to 3NF. Seven tables covering the full circulation
-- lifecycle: membership, catalog, physical inventory, borrowing,
-- reservations, fines, and raw RFID scan events.
-- =====================================================================

DROP DATABASE IF EXISTS library_rfid;
CREATE DATABASE library_rfid
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_unicode_ci;
USE library_rfid;


-- ---------------------------------------------------------------------
-- 1. MEMBERS
-- `referred_by` is a self-referencing FK: a member may be introduced by
-- an existing member. Enables referral-chain queries (self join /
-- recursive CTE). ON DELETE SET NULL so removing a referrer does not
-- cascade away the people they introduced.
-- ---------------------------------------------------------------------
CREATE TABLE members (
    member_id    INT AUTO_INCREMENT PRIMARY KEY,
    name         VARCHAR(100)  NOT NULL,
    email        VARCHAR(120)  NOT NULL,
    phone        VARCHAR(15),
    join_date    DATE          NOT NULL,
    expiry_date  DATE          NOT NULL,
    referred_by  INT           NULL,
    status       ENUM('active','expired','suspended')
                               NOT NULL DEFAULT 'active',

    CONSTRAINT uq_members_email     UNIQUE (email),
    CONSTRAINT fk_members_referrer  FOREIGN KEY (referred_by)
                                    REFERENCES members(member_id)
                                    ON DELETE SET NULL,
    CONSTRAINT chk_members_validity CHECK (expiry_date > join_date),
    CONSTRAINT chk_members_email    CHECK (email LIKE '%_@_%._%')
) ENGINE=InnoDB;

CREATE INDEX idx_members_status ON members(status);


-- ---------------------------------------------------------------------
-- 2. BOOKS  (bibliographic title — the abstract work)
-- One row per ISBN. Physical objects live in book_copies.
-- ---------------------------------------------------------------------
CREATE TABLE books (
    book_id    INT AUTO_INCREMENT PRIMARY KEY,
    isbn       VARCHAR(17)  NOT NULL,
    title      VARCHAR(200) NOT NULL,
    author     VARCHAR(120) NOT NULL,
    publisher  VARCHAR(120),
    category   ENUM('fiction','science','history','technology',
                    'biography','reference','children')
                            NOT NULL,
    pub_year   SMALLINT,

    CONSTRAINT uq_books_isbn    UNIQUE (isbn),
    CONSTRAINT chk_books_year   CHECK (pub_year BETWEEN 1450 AND 2100)
) ENGINE=InnoDB;

CREATE INDEX idx_books_author   ON books(author);
CREATE INDEX idx_books_category ON books(category);
CREATE INDEX idx_books_title    ON books(title);


-- ---------------------------------------------------------------------
-- 3. BOOK_COPIES  (physical inventory)
-- The RFID tag lives HERE, not on books. A tag is affixed to a physical
-- object, so the library's five copies of one title are five rows with
-- five distinct tags. This split is what makes per-copy availability
-- answerable at all.
-- ON DELETE CASCADE: a copy has no meaning without its title.
-- ---------------------------------------------------------------------
CREATE TABLE book_copies (
    copy_id        INT AUTO_INCREMENT PRIMARY KEY,
    book_id        INT          NOT NULL,
    rfid_tag       VARCHAR(24)  NOT NULL,
    status         ENUM('available','issued','reserved','lost','damaged')
                                NOT NULL DEFAULT 'available',
    shelf_location VARCHAR(20),
    acquired_date  DATE         NOT NULL,

    CONSTRAINT uq_copies_rfid  UNIQUE (rfid_tag),
    CONSTRAINT fk_copies_book  FOREIGN KEY (book_id)
                               REFERENCES books(book_id)
                               ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE INDEX idx_copies_book   ON book_copies(book_id);
CREATE INDEX idx_copies_status ON book_copies(status);


-- ---------------------------------------------------------------------
-- 4. ISSUES  (borrowing transactions)
-- return_date IS NULL  <=>  the copy is currently out on loan.
-- No redundant "is_returned" flag: the NULL carries the state, which
-- keeps "currently borrowed" and "never returned" as clean NULL tests.
-- ON DELETE RESTRICT protects circulation history from deletion.
-- ---------------------------------------------------------------------
CREATE TABLE issues (
    issue_id      INT AUTO_INCREMENT PRIMARY KEY,
    copy_id       INT      NOT NULL,
    member_id     INT      NOT NULL,
    issue_date    DATE     NOT NULL,
    due_date      DATE     NOT NULL,
    return_date   DATE     NULL,
    renewal_count TINYINT  NOT NULL DEFAULT 0,

    CONSTRAINT fk_issues_copy    FOREIGN KEY (copy_id)
                                 REFERENCES book_copies(copy_id)
                                 ON DELETE RESTRICT,
    CONSTRAINT fk_issues_member  FOREIGN KEY (member_id)
                                 REFERENCES members(member_id)
                                 ON DELETE RESTRICT,
    CONSTRAINT chk_issues_due    CHECK (due_date > issue_date),
    CONSTRAINT chk_issues_return CHECK (return_date IS NULL
                                        OR return_date >= issue_date),
    CONSTRAINT chk_issues_renew  CHECK (renewal_count BETWEEN 0 AND 2)
) ENGINE=InnoDB;

CREATE INDEX idx_issues_member  ON issues(member_id);
CREATE INDEX idx_issues_copy    ON issues(copy_id);
CREATE INDEX idx_issues_open    ON issues(return_date, due_date);


-- ---------------------------------------------------------------------
-- 5. RESERVATIONS
-- Reservations point at book_id (the title), NOT copy_id. A member wants
-- "Sapiens", not "the specific copy with tag RF-0294". Fulfilment binds
-- whichever copy is returned first.
-- ---------------------------------------------------------------------
CREATE TABLE reservations (
    reservation_id INT AUTO_INCREMENT PRIMARY KEY,
    book_id        INT      NOT NULL,
    member_id      INT      NOT NULL,
    reserved_at    DATETIME NOT NULL,
    status         ENUM('pending','fulfilled','cancelled','expired')
                            NOT NULL DEFAULT 'pending',
    expires_on     DATE     NOT NULL,

    CONSTRAINT fk_resv_book   FOREIGN KEY (book_id)
                              REFERENCES books(book_id)
                              ON DELETE CASCADE,
    CONSTRAINT fk_resv_member FOREIGN KEY (member_id)
                              REFERENCES members(member_id)
                              ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE INDEX idx_resv_queue  ON reservations(book_id, status, reserved_at);
CREATE INDEX idx_resv_member ON reservations(member_id);


-- ---------------------------------------------------------------------
-- 6. FINES
-- One fine per overdue issue -> issue_id is UNIQUE, giving a 1:0..1
-- relationship rather than 1:N.
-- paid_date IS NULL <=> outstanding. A fine cannot be both paid and
-- waived; the CHECK enforces that.
-- ---------------------------------------------------------------------
CREATE TABLE fines (
    fine_id   INT AUTO_INCREMENT PRIMARY KEY,
    issue_id  INT           NOT NULL,
    amount    DECIMAL(7,2)  NOT NULL,
    fine_date DATE          NOT NULL,
    paid_date DATE          NULL,
    waived    BOOLEAN       NOT NULL DEFAULT FALSE,

    CONSTRAINT uq_fines_issue   UNIQUE (issue_id),
    CONSTRAINT fk_fines_issue   FOREIGN KEY (issue_id)
                                REFERENCES issues(issue_id)
                                ON DELETE RESTRICT,
    CONSTRAINT chk_fines_amount CHECK (amount > 0),
    CONSTRAINT chk_fines_settle CHECK (NOT (paid_date IS NOT NULL
                                            AND waived = TRUE))
) ENGINE=InnoDB;

CREATE INDEX idx_fines_unpaid ON fines(paid_date);


-- ---------------------------------------------------------------------
-- 7. RFID_SCANS  (raw hardware event log)
-- Deliberately stores rfid_tag as a plain string with NO foreign key.
-- A reader emits a tag ID; it has no knowledge of copy_id and cannot
-- validate against the catalog. Resolution to a copy happens at query
-- time, which makes unmatched scans (unregistered tag, misread, cloned
-- tag) a real and detectable condition rather than an impossible one.
-- This table is append-only.
-- ---------------------------------------------------------------------
CREATE TABLE rfid_scans (
    scan_id   BIGINT AUTO_INCREMENT PRIMARY KEY,
    rfid_tag  VARCHAR(24) NOT NULL,
    scan_time DATETIME    NOT NULL,
    scan_type ENUM('issue','return','inventory','gate_alarm')
                          NOT NULL,
    gate_id   VARCHAR(10) NOT NULL
) ENGINE=InnoDB;

CREATE INDEX idx_scans_tag  ON rfid_scans(rfid_tag, scan_time);
CREATE INDEX idx_scans_time ON rfid_scans(scan_time);
