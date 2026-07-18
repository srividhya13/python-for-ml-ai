-- =====================================================
-- Library Management System — RFID Circulation Database
-- schema.sql  |  MySQL 8.0  |  re-runnable from zero
--
-- 7 tables covering the circulation lifecycle:
--   members, books, book_copies, issues, reservations, fines, rfid_scans
-- =====================================================

CREATE DATABASE IF NOT EXISTS library_db;
USE library_db;

-- Drop children before parents (FKs are RESTRICT by default)
DROP TABLE IF EXISTS rfid_scans;
DROP TABLE IF EXISTS fines;
DROP TABLE IF EXISTS reservations;
DROP TABLE IF EXISTS issues;
DROP TABLE IF EXISTS book_copies;
DROP TABLE IF EXISTS books;
DROP TABLE IF EXISTS members;


-- -----------------------------------------------------
-- members : a person who can borrow.
-- member_id is a surrogate key: email is unique but mutable,
-- and every child row would otherwise carry 254 chars.
-- -----------------------------------------------------
CREATE TABLE members (
    member_id           INT UNSIGNED NOT NULL AUTO_INCREMENT,
    full_name           VARCHAR(120) NOT NULL,
    email               VARCHAR(254) NOT NULL,
    phone               VARCHAR(20),
    join_date           DATE         NOT NULL,
    membership_expiry   DATE         NOT NULL,

    PRIMARY KEY (member_id),
    CONSTRAINT uq_members_email UNIQUE (email),
    CONSTRAINT chk_members_expiry CHECK (membership_expiry >= join_date)
) ENGINE=InnoDB;


-- -----------------------------------------------------
-- books : the TITLE — a concept, not a physical object.
-- ISBN is UNIQUE but is not the PK: it is externally controlled,
-- 13 bytes wide in every FK, and a new edition is a new row.
-- -----------------------------------------------------
CREATE TABLE books (
    book_id             INT UNSIGNED      NOT NULL AUTO_INCREMENT,
    isbn                CHAR(13)          NOT NULL,
    title               VARCHAR(200)      NOT NULL,
    author              VARCHAR(120)      NOT NULL,
    publisher           VARCHAR(120),
    category            VARCHAR(50)       NOT NULL,
    publication_year    SMALLINT UNSIGNED NOT NULL,

    PRIMARY KEY (book_id),
    CONSTRAINT uq_books_isbn UNIQUE (isbn),
    CONSTRAINT chk_books_pub_year CHECK (publication_year BETWEEN 1450 AND 2100)
) ENGINE=InnoDB;


-- -----------------------------------------------------
-- book_copies : the PHYSICAL object. One RFID tag per copy.
-- No is_available flag — availability is DERIVED from issues.
-- copy_status carries a different kind of fact (lost/damaged/withdrawn).
-- -----------------------------------------------------
CREATE TABLE book_copies (
    copy_id             INT UNSIGNED NOT NULL AUTO_INCREMENT,
    book_id             INT UNSIGNED NOT NULL,
    rfid_tag            VARCHAR(64)  NOT NULL,
    shelf_location      VARCHAR(30)  NOT NULL,
    copy_status         ENUM('ACTIVE','LOST','DAMAGED','WITHDRAWN')
                        NOT NULL DEFAULT 'ACTIVE',

    PRIMARY KEY (copy_id),
    CONSTRAINT uq_book_copies_rfid UNIQUE (rfid_tag),
    CONSTRAINT fk_book_copies_book
        FOREIGN KEY (book_id) REFERENCES books(book_id)
) ENGINE=InnoDB;


-- -----------------------------------------------------
-- issues : one borrowing event. Points at a COPY, not a title.
-- return_date IS NULL  <=>  the book is still out.
-- KNOWN LIMIT: nothing stops two open loans on the same copy.
-- MySQL has no partial/filtered unique index; enforced upstream.
-- -----------------------------------------------------
CREATE TABLE issues (
    issue_id            INT UNSIGNED NOT NULL AUTO_INCREMENT,
    copy_id             INT UNSIGNED NOT NULL,
    member_id           INT UNSIGNED NOT NULL,
    issue_date          DATE         NOT NULL,
    due_date            DATE         NOT NULL,
    return_date         DATE,

    PRIMARY KEY (issue_id),
    CONSTRAINT fk_issues_copy
        FOREIGN KEY (copy_id) REFERENCES book_copies(copy_id),
    CONSTRAINT fk_issues_member
        FOREIGN KEY (member_id) REFERENCES members(member_id),
    CONSTRAINT chk_issues_due CHECK (due_date >= issue_date),
    -- Redundant by design: NULL >= date is UNKNOWN, and CHECK rejects
    -- only FALSE. Kept explicit so the NULL case reads as intentional.
    CONSTRAINT chk_issues_return CHECK (return_date IS NULL OR return_date >= issue_date)
) ENGINE=InnoDB;


-- -----------------------------------------------------
-- reservations : you reserve a TITLE, not a copy.
-- fulfilled_by_copy_id is NULL until a physical copy satisfies it.
-- -----------------------------------------------------
CREATE TABLE reservations (
    reservation_id       INT UNSIGNED NOT NULL AUTO_INCREMENT,
    book_id              INT UNSIGNED NOT NULL,
    member_id            INT UNSIGNED NOT NULL,
    reserved_at          DATETIME     NOT NULL,
    status               ENUM('PENDING','FULFILLED','CANCELLED','EXPIRED')
                         NOT NULL DEFAULT 'PENDING',
    fulfilled_by_copy_id INT UNSIGNED,

    PRIMARY KEY (reservation_id),
    FOREIGN KEY (book_id)              REFERENCES books(book_id),
    FOREIGN KEY (member_id)            REFERENCES members(member_id),
    FOREIGN KEY (fulfilled_by_copy_id) REFERENCES book_copies(copy_id)
) ENGINE=InnoDB;


-- -----------------------------------------------------
-- fines : money owed on an overdue return.
-- DECIMAL(8,2) — never FLOAT. Money must be exact base-10.
-- issue_id is NOT unique: one loan can be overdue AND damaged.
-- -----------------------------------------------------
CREATE TABLE fines (
    fine_id             INT UNSIGNED NOT NULL AUTO_INCREMENT,
    issue_id            INT UNSIGNED NOT NULL,
    amount              DECIMAL(8,2) NOT NULL,
    assessed_date       DATE         NOT NULL,
    paid_date           DATE,
    status              ENUM('UNPAID','PAID','WAIVED')
                        NOT NULL DEFAULT 'UNPAID',

    PRIMARY KEY (fine_id),
    FOREIGN KEY (issue_id) REFERENCES issues(issue_id),
    CHECK (amount >= 0),
    CHECK (paid_date IS NULL OR paid_date >= assessed_date)
) ENGINE=InnoDB;


-- -----------------------------------------------------
-- rfid_scans : raw scanner log. NO foreign key, deliberately.
-- A reader emits a tag string and has no idea what it maps to.
-- An FK would REJECT unregistered/misread tags at insert — but those
-- events are exactly what we want to see. The join to book_copies
-- happens at query time; unmatched tags surface as an anti-join.
-- -----------------------------------------------------
CREATE TABLE rfid_scans (
    scan_id             INT UNSIGNED NOT NULL AUTO_INCREMENT,
    rfid_tag            VARCHAR(64)  NOT NULL,
    scanned_at          DATETIME     NOT NULL,
    scan_type           ENUM('ISSUE','RETURN','INVENTORY') NOT NULL,

    PRIMARY KEY (scan_id)
) ENGINE=InnoDB;
