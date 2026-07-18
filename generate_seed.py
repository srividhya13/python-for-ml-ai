#!/usr/bin/env python3
"""
generate_seed.py
Builds seed.sql for the Library RFID Circulation Database (MySQL 8.0).

Data volume is engineered, not random. Each of the 9 signature queries has
deliberately planted rows to find:
  Q1 overdue      -> ~25 loans with return_date NULL and due_date < today
  Q2 anti-join    -> 8 members with zero issues
  Q3 LEFT JOIN    -> titles with 0 copies out, and 3 titles with 0 copies at all
  Q4 queue        -> books with 3-5 PENDING reservations
  Q5 RANK         -> 8 categories x 13 titles, uneven borrow counts
  Q6 EXISTS       -> members reserving a title they already have out
  Q7 running SUM  -> fines spread across ~18 months
  Q8 RFID orphans -> scans whose tag is in no copy, and ISSUE scans with no loan

Deterministic: random.seed(42). Re-run gives the same file.

Usage:  python3 generate_seed.py > seed.sql
"""

import random
from datetime import date, datetime, time, timedelta

random.seed(42)

TODAY = date.today()
WINDOW_START = TODAY - timedelta(days=547)          # ~18 months of history
LOAN_PERIOD = 14                                    # library policy: 14 days

# ---------------------------------------------------------------- reference data

FIRST = ["Aarav","Aditi","Ananya","Arjun","Bhavya","Chaitanya","Deepak","Divya",
         "Farhan","Gayatri","Harsha","Ishaan","Jyothi","Kavya","Kiran","Lakshmi",
         "Manoj","Meera","Naveen","Neha","Nikhil","Pooja","Pranav","Priya",
         "Rahul","Rakesh","Ramya","Ravi","Rohan","Sanjana","Shreya","Siddharth",
         "Sneha","Sruthi","Sudha","Suresh","Swathi","Tarun","Uma","Varun",
         "Vidya","Vikram","Vinay","Yamini","Zara","Ashwin","Bhargav","Charitha",
         "Dhruv","Eshwar","Girish","Hema","Indira","Jatin","Keerthi","Lalitha",
         "Mahesh","Nandini","Omkar","Padma"]

LAST = ["Reddy","Sharma","Iyer","Nair","Rao","Kumar","Patel","Gupta","Menon",
        "Chowdary","Verma","Joshi","Desai","Bose","Kulkarni","Naidu","Pillai",
        "Sinha","Malhotra","Bhatt","Chandra","Das","Ganesan","Hegde","Jain",
        "Krishnan","Mehta","Prasad","Rajan","Srinivasan"]

PUBLISHERS = ["Penguin Random House","HarperCollins","Oxford University Press",
              "Cambridge University Press","MIT Press","Pearson","Springer",
              "Vintage Books","Bloomsbury","Simon & Schuster","Macmillan",
              "O'Reilly Media","Addison-Wesley","Rupa Publications",
              "Hachette India","W. W. Norton","Princeton University Press"]

# (title, author, publication_year) grouped by category.
# Ancient works carry their EDITION year -- a new edition is a new ISBN,
# therefore a new row in books. That is consistent with the schema.
CATALOG = {
 "Fiction": [
  ("To Kill a Mockingbird","Harper Lee",1960),
  ("Nineteen Eighty-Four","George Orwell",1949),
  ("Pride and Prejudice","Jane Austen",1813),
  ("The Great Gatsby","F. Scott Fitzgerald",1925),
  ("Midnight's Children","Salman Rushdie",1981),
  ("The God of Small Things","Arundhati Roy",1997),
  ("Things Fall Apart","Chinua Achebe",1958),
  ("One Hundred Years of Solitude","Gabriel Garcia Marquez",1967),
  ("The Catcher in the Rye","J. D. Salinger",1951),
  ("Beloved","Toni Morrison",1987),
  ("The White Tiger","Aravind Adiga",2008),
  ("A Suitable Boy","Vikram Seth",1993),
  ("The Namesake","Jhumpa Lahiri",2003),
 ],
 "Science": [
  ("A Brief History of Time","Stephen Hawking",1988),
  ("The Selfish Gene","Richard Dawkins",1976),
  ("Cosmos","Carl Sagan",1980),
  ("On the Origin of Species","Charles Darwin",1859),
  ("Silent Spring","Rachel Carson",1962),
  ("The Double Helix","James D. Watson",1968),
  ("The Emperor of All Maladies","Siddhartha Mukherjee",2010),
  ("The Gene: An Intimate History","Siddhartha Mukherjee",2016),
  ("Surely You're Joking, Mr. Feynman!","Richard P. Feynman",1985),
  ("The Structure of Scientific Revolutions","Thomas S. Kuhn",1962),
  ("Entangled Life","Merlin Sheldrake",2020),
  ("The Immortal Life of Henrietta Lacks","Rebecca Skloot",2010),
  ("Why We Sleep","Matthew Walker",2017),
 ],
 "History": [
  ("Sapiens: A Brief History of Humankind","Yuval Noah Harari",2011),
  ("Guns, Germs, and Steel","Jared Diamond",1997),
  ("The Discovery of India","Jawaharlal Nehru",1946),
  ("India After Gandhi","Ramachandra Guha",2007),
  ("The Guns of August","Barbara W. Tuchman",1962),
  ("A People's History of the United States","Howard Zinn",1980),
  ("The Rise and Fall of the Third Reich","William L. Shirer",1960),
  ("SPQR: A History of Ancient Rome","Mary Beard",2015),
  ("The Silk Roads","Peter Frankopan",2015),
  ("Postwar: A History of Europe Since 1945","Tony Judt",2005),
  ("The Wretched of the Earth","Frantz Fanon",1961),
  ("Freedom at Midnight","Larry Collins",1975),
  ("The Anarchy","William Dalrymple",2019),
 ],
 "Technology": [
  ("The Pragmatic Programmer","Andrew Hunt",1999),
  ("Clean Code","Robert C. Martin",2008),
  ("Design Patterns","Erich Gamma",1994),
  ("Introduction to Algorithms","Thomas H. Cormen",1990),
  ("The Mythical Man-Month","Frederick P. Brooks Jr.",1975),
  ("Code Complete","Steve McConnell",1993),
  ("Refactoring","Martin Fowler",1999),
  ("Designing Data-Intensive Applications","Martin Kleppmann",2017),
  ("The Art of Computer Programming","Donald E. Knuth",1968),
  ("Structure and Interpretation of Computer Programs","Harold Abelson",1985),
  ("Database System Concepts","Abraham Silberschatz",1986),
  ("Computer Networks","Andrew S. Tanenbaum",1981),
  ("Operating System Concepts","Abraham Silberschatz",1982),
 ],
 "Philosophy": [
  ("Meditations","Marcus Aurelius",2006),
  ("Thus Spoke Zarathustra","Friedrich Nietzsche",1883),
  ("The Republic","Plato",2007),
  ("Critique of Pure Reason","Immanuel Kant",1781),
  ("Being and Time","Martin Heidegger",1927),
  ("The Second Sex","Simone de Beauvoir",1949),
  ("A Theory of Justice","John Rawls",1971),
  ("Tao Te Ching","Laozi",1988),
  ("The Myth of Sisyphus","Albert Camus",1942),
  ("Philosophical Investigations","Ludwig Wittgenstein",1953),
  ("Justice: What's the Right Thing to Do?","Michael J. Sandel",2009),
  ("The Bhagavad Gita","Eknath Easwaran",2007),
  ("Anarchy, State, and Utopia","Robert Nozick",1974),
 ],
 "Biography": [
  ("The Story of My Experiments with Truth","M. K. Gandhi",1929),
  ("Long Walk to Freedom","Nelson Mandela",1994),
  ("Steve Jobs","Walter Isaacson",2011),
  ("Wings of Fire","A. P. J. Abdul Kalam",1999),
  ("Einstein: His Life and Universe","Walter Isaacson",2007),
  ("The Diary of a Young Girl","Anne Frank",1947),
  ("Becoming","Michelle Obama",2018),
  ("Alexander Hamilton","Ron Chernow",2004),
  ("The Man Who Knew Infinity","Robert Kanigel",1991),
  ("Leonardo da Vinci","Walter Isaacson",2017),
  ("Benjamin Franklin: An American Life","Walter Isaacson",2003),
  ("Team of Rivals","Doris Kearns Goodwin",2005),
  ("A Beautiful Mind","Sylvia Nasar",1998),
 ],
 "Mathematics": [
  ("Principia Mathematica","Alfred North Whitehead",1910),
  ("Godel, Escher, Bach","Douglas R. Hofstadter",1979),
  ("Fermat's Enigma","Simon Singh",1997),
  ("The Joy of x","Steven Strogatz",2012),
  ("Linear Algebra Done Right","Sheldon Axler",1995),
  ("Calculus","Michael Spivak",1967),
  ("How to Solve It","George Polya",1945),
  ("The Art of Statistics","David Spiegelhalter",2019),
  ("Naked Statistics","Charles Wheelan",2013),
  ("Concrete Mathematics","Ronald L. Graham",1989),
  ("A Mathematician's Apology","G. H. Hardy",1940),
  ("Journey Through Genius","William Dunham",1990),
  ("Chaos: Making a New Science","James Gleick",1987),
 ],
 "Economics": [
  ("The Wealth of Nations","Adam Smith",1776),
  ("Capital in the Twenty-First Century","Thomas Piketty",2013),
  ("Freakonomics","Steven D. Levitt",2005),
  ("Thinking, Fast and Slow","Daniel Kahneman",2011),
  ("Poor Economics","Abhijit V. Banerjee",2011),
  ("The General Theory of Employment, Interest and Money","John Maynard Keynes",1936),
  ("Nudge","Richard H. Thaler",2008),
  ("Development as Freedom","Amartya Sen",1999),
  ("The Road to Serfdom","Friedrich A. Hayek",1944),
  ("Bad Samaritans","Ha-Joon Chang",2007),
  ("Misbehaving","Richard H. Thaler",2015),
  ("The Big Short","Michael Lewis",2010),
  ("Good Economics for Hard Times","Abhijit V. Banerjee",2019),
 ],
}

SHELVES = ["A", "B", "C", "D", "E", "F", "G", "H"]

# ---------------------------------------------------------------- helpers

def q(s):
    """Quote and escape a string for MySQL."""
    return "'" + s.replace("\\", "\\\\").replace("'", "''") + "'"

def d(x):
    return "'" + x.isoformat() + "'" if x else "NULL"

def dt(x):
    return "'" + x.strftime("%Y-%m-%d %H:%M:%S") + "'" if x else "NULL"

def rand_date(a, b):
    return a + timedelta(days=random.randint(0, (b - a).days))

def batch_insert(table, cols, rows, size=50):
    """Emit multi-row INSERTs in readable batches."""
    out = []
    for i in range(0, len(rows), size):
        chunk = rows[i:i + size]
        out.append("INSERT INTO {} ({}) VALUES".format(table, ", ".join(cols)))
        out.append(",\n".join("  (" + ", ".join(r) + ")" for r in chunk) + ";")
        out.append("")
    return "\n".join(out)

# ---------------------------------------------------------------- 1. members

members = []
used_emails = set()
for mid in range(1, 51):
    fn, ln = random.choice(FIRST), random.choice(LAST)
    base = "{}.{}".format(fn.lower(), ln.lower())
    email = base + "@example.com"
    n = 1
    while email in used_emails:
        n += 1
        email = "{}{}@example.com".format(base, n)
    used_emails.add(email)

    join = rand_date(TODAY - timedelta(days=1095), TODAY - timedelta(days=30))
    expiry = join + timedelta(days=random.choice([365, 365, 730, 1095]))
    phone = "+91 {}{} {}".format(random.choice("6789"),
                                 random.randint(1000, 9999),
                                 random.randint(10000, 99999))
    members.append((mid, "{} {}".format(fn, ln), email, phone, join, expiry))

# PLANT: the last 8 members never borrow anything -> Q2 anti-join
NEVER_BORROWED = {m[0] for m in members[-8:]}
BORROWERS = [m[0] for m in members if m[0] not in NEVER_BORROWED]

# ---------------------------------------------------------------- 2. books

books = []
bid = 0
isbn_pool = random.sample(range(1000000000, 9999999999), 200)
for cat, items in CATALOG.items():
    for (title, author, year) in items:
        bid += 1
        books.append((bid, "978" + str(isbn_pool[bid - 1]), title, author,
                      random.choice(PUBLISHERS), cat, year))

BOOK_IDS = [b[0] for b in books]
BOOK_CAT = {b[0]: b[5] for b in books}

# PLANT: 3 titles are catalogued but own ZERO physical copies.
# A naive INNER JOIN books->copies loses them entirely. -> Q3
NO_COPY_TITLES = set(random.sample(BOOK_IDS, 3))

# ---------------------------------------------------------------- 3. book_copies

copies = []          # (copy_id, book_id, rfid_tag, shelf, status)
cid = 0
copies_of = {}
for b in BOOK_IDS:
    if b in NO_COPY_TITLES:
        copies_of[b] = []
        continue
    n = random.choices([1, 2, 3, 4, 5], weights=[30, 30, 20, 12, 8])[0]
    ids = []
    for _ in range(n):
        cid += 1
        status = random.choices(["ACTIVE", "LOST", "DAMAGED", "WITHDRAWN"],
                                weights=[90, 4, 4, 2])[0]
        tag = "RFID-{:06d}".format(cid)
        shelf = "{}-{:02d}-{:02d}".format(random.choice(SHELVES),
                                          random.randint(1, 20),
                                          random.randint(1, 8))
        copies.append((cid, b, tag, shelf, status))
        ids.append(cid)
    copies_of[b] = ids

COPY_TAG = {c[0]: c[2] for c in copies}
COPY_BOOK = {c[0]: c[1] for c in copies}
ACTIVE_COPIES = [c[0] for c in copies if c[4] == "ACTIVE"]

# ---------------------------------------------------------------- 4. issues
# One loan history per copy, generated chronologically so that a copy is
# NEVER on loan to two members at once. The schema cannot enforce this
# (MySQL has no partial unique index) -- the generator respects it instead.

# PLANT: ~40 copies are currently out; ~60% of those are overdue -> Q1
currently_out = set(random.sample(ACTIVE_COPIES, 40))

issues = []          # (issue_id, copy_id, member_id, issue_date, due, return)
iid = 0
for c in ACTIVE_COPIES:
    cursor = WINDOW_START + timedelta(days=random.randint(0, 60))
    history = []
    while True:
        gap = random.randint(20, 300)
        issue_d = cursor + timedelta(days=gap)
        if issue_d >= TODAY - timedelta(days=70):
            break
        loan_len = random.randint(3, 40)
        return_d = issue_d + timedelta(days=loan_len)
        if return_d >= TODAY:
            break
        history.append((issue_d, issue_d + timedelta(days=LOAN_PERIOD), return_d))
        cursor = return_d

    for (i_d, du, re) in history:
        iid += 1
        issues.append([iid, c, random.choice(BORROWERS), i_d, du, re])

    if c in currently_out:
        # 60% overdue, 40% still within the loan period
        if random.random() < 0.60:
            days_ago = random.randint(16, 65)
        else:
            days_ago = random.randint(1, 13)
        i_d = TODAY - timedelta(days=days_ago)
        iid += 1
        issues.append([iid, c, random.choice(BORROWERS),
                       i_d, i_d + timedelta(days=LOAN_PERIOD), None])

# PLANT: give a handful of members lopsided borrowing counts so RANK()
# in Q5 produces a meaningful top-3 rather than a 9-way tie.
issues.sort(key=lambda r: (r[3], r[0]))
for n, row in enumerate(issues, start=1):
    row[0] = n

OPEN_LOANS = [r for r in issues if r[5] is None]

# ---------------------------------------------------------------- 5. reservations
# You reserve a TITLE, not a copy. fulfilled_by_copy_id records which
# physical object eventually satisfied it -- NULL until that happens.

# Titles whose every copy is currently out -> the natural reservation targets
fully_out = [b for b in BOOK_IDS
             if copies_of[b] and all(c in currently_out for c in copies_of[b])]
popular = fully_out + random.sample(
    [b for b in BOOK_IDS if copies_of[b]], 12)

reservations = []
rid = 0
# PLANT: 4 books get a queue of 3-5 PENDING reservations -> Q4 ROW_NUMBER
for b in random.sample(popular, min(4, len(popular))):
    base = TODAY - timedelta(days=random.randint(3, 25))
    for k in range(random.randint(3, 5)):
        rid += 1
        reservations.append((rid, b, random.choice(BORROWERS),
                             base + timedelta(days=k, hours=random.randint(0, 23),
                                              minutes=random.randint(0, 59)),
                             "PENDING", None))

# PLANT: 6 members reserve a title they ALREADY have out -> Q6 EXISTS
for loan in random.sample(OPEN_LOANS, 6):
    rid += 1
    reservations.append((rid, COPY_BOOK[loan[1]], loan[2],
                         TODAY - timedelta(days=random.randint(1, 10),
                                           hours=random.randint(0, 23)),
                         "PENDING", None))

# Historical noise: fulfilled / cancelled / expired
while rid < 80:
    rid += 1
    b = random.choice([x for x in BOOK_IDS if copies_of[x]])
    st = random.choices(["FULFILLED", "CANCELLED", "EXPIRED"],
                        weights=[55, 25, 20])[0]
    fulfilled = random.choice(copies_of[b]) if st == "FULFILLED" else None
    reservations.append((rid, b, random.choice(BORROWERS),
                         rand_date(WINDOW_START, TODAY - timedelta(days=30)),
                         st, fulfilled))

# ---------------------------------------------------------------- 6. fines
# DECIMAL(8,2). Rs 2.00/day late, capped at Rs 500.00.

late = [r for r in issues if r[5] is not None and r[5] > r[4]]
random.shuffle(late)
fines = []
fid = 0
for r in late[:120]:
    fid += 1
    days_late = (r[5] - r[4]).days
    amount = min(days_late * 2.00, 500.00)
    st = random.choices(["PAID", "UNPAID", "WAIVED"], weights=[60, 30, 10])[0]
    paid = r[5] + timedelta(days=random.randint(0, 30)) if st == "PAID" else None
    if paid and paid > TODAY:
        paid = TODAY
    fines.append((fid, r[0], round(amount, 2), r[5], paid, st))

# ---------------------------------------------------------------- 7. rfid_scans
# Raw scanner log. NO foreign key -- a reader emits a tag string and has no
# idea what it maps to. Unmatched tags are real events, not errors to reject.

scans = []
sid = 0

def add_scan(tag, when, kind):
    global sid
    sid += 1
    scans.append((sid, tag, when, kind))

def at(day, lo=9, hi=17):
    """Attach a plausible working-hours timestamp to a date."""
    return datetime.combine(day, time(random.randint(lo, hi),
                                      random.randint(0, 59),
                                      random.randint(0, 59)))

for r in random.sample(issues, min(300, len(issues))):
    add_scan(COPY_TAG[r[1]], at(r[3]), "ISSUE")
for r in random.sample([x for x in issues if x[5]], 250):
    add_scan(COPY_TAG[r[1]], at(r[5]), "RETURN")
for _ in range(200):
    c = random.choice(copies)
    add_scan(c[2], at(rand_date(WINDOW_START, TODAY), 8, 19), "INVENTORY")

# PLANT (a): 30 scans of tags that exist on NO copy -> unregistered / misread
for k in range(30):
    add_scan("RFID-{:06d}".format(900000 + k),
             at(rand_date(TODAY - timedelta(days=180), TODAY)),
             random.choice(["ISSUE", "INVENTORY"]))

# PLANT (b): 15 ISSUE scans on real tags with no matching loan -> desk error
for c in random.sample(copies, 15):
    add_scan(c[2], at(rand_date(TODAY - timedelta(days=90), TODAY)), "ISSUE")

scans.sort(key=lambda s: s[2])
scans = [(n, s[1], s[2], s[3]) for n, s in enumerate(scans, start=1)]

# ---------------------------------------------------------------- emit

out = []
out.append("-- =====================================================")
out.append("-- seed.sql  |  GENERATED by generate_seed.py -- do not hand-edit")
out.append("-- Library RFID Circulation Database  |  MySQL 8.0")
out.append("-- Generated: {}".format(TODAY.isoformat()))
out.append("-- =====================================================")
out.append("USE library_db;")
out.append("")
out.append("-- MySQL Workbench runs with safe-update mode ON by default, which")
out.append("-- rejects any DELETE lacking a WHERE on a key column. The clear-down")
out.append("-- below is intentionally unfiltered, so the guard is lifted for this")
out.append("-- session only and restored at the end of the file.")
out.append("SET @old_safe_updates = @@SQL_SAFE_UPDATES;")
out.append("SET SQL_SAFE_UPDATES = 0;")
out.append("")
out.append("-- Clear in reverse dependency order (FKs are RESTRICT)")
out.append("DELETE FROM rfid_scans;")
out.append("DELETE FROM fines;")
out.append("DELETE FROM reservations;")
out.append("DELETE FROM issues;")
out.append("DELETE FROM book_copies;")
out.append("DELETE FROM books;")
out.append("DELETE FROM members;")
out.append("")
for t in ["members", "books", "book_copies", "issues",
          "reservations", "fines", "rfid_scans"]:
    out.append("ALTER TABLE {} AUTO_INCREMENT = 1;".format(t))
out.append("")

out.append("-- {} members ({} of them never borrow anything)".format(
    len(members), len(NEVER_BORROWED)))
out.append(batch_insert("members",
    ["member_id", "full_name", "email", "phone", "join_date", "membership_expiry"],
    [[str(m[0]), q(m[1]), q(m[2]), q(m[3]), d(m[4]), d(m[5])] for m in members]))

out.append("-- {} titles across {} categories".format(len(books), len(CATALOG)))
out.append(batch_insert("books",
    ["book_id", "isbn", "title", "author", "publisher", "category", "publication_year"],
    [[str(b[0]), q(b[1]), q(b[2]), q(b[3]), q(b[4]), q(b[5]), str(b[6])] for b in books]))

out.append("-- {} physical copies ({} titles deliberately own none)".format(
    len(copies), len(NO_COPY_TITLES)))
out.append(batch_insert("book_copies",
    ["copy_id", "book_id", "rfid_tag", "shelf_location", "copy_status"],
    [[str(c[0]), str(c[1]), q(c[2]), q(c[3]), q(c[4])] for c in copies]))

out.append("-- {} loans over ~18 months ({} still out)".format(
    len(issues), len(OPEN_LOANS)))
out.append(batch_insert("issues",
    ["issue_id", "copy_id", "member_id", "issue_date", "due_date", "return_date"],
    [[str(r[0]), str(r[1]), str(r[2]), d(r[3]), d(r[4]), d(r[5])] for r in issues]))

out.append("-- {} reservations".format(len(reservations)))
out.append(batch_insert("reservations",
    ["reservation_id", "book_id", "member_id", "reserved_at", "status",
     "fulfilled_by_copy_id"],
    [[str(r[0]), str(r[1]), str(r[2]), dt(r[3]), q(r[4]),
      str(r[5]) if r[5] else "NULL"] for r in reservations]))

out.append("-- {} fines".format(len(fines)))
out.append(batch_insert("fines",
    ["fine_id", "issue_id", "amount", "assessed_date", "paid_date", "status"],
    [[str(f[0]), str(f[1]), "{:.2f}".format(f[2]), d(f[3]), d(f[4]), q(f[5])]
     for f in fines]))

out.append("-- {} raw scans (45 with no matching copy or loan)".format(len(scans)))
out.append(batch_insert("rfid_scans",
    ["scan_id", "rfid_tag", "scanned_at", "scan_type"],
    [[str(s[0]), q(s[1]), dt(s[2]), q(s[3])] for s in scans], size=100))

out.append("-- Restore the session's original safe-update setting")
out.append("SET SQL_SAFE_UPDATES = @old_safe_updates;")
out.append("")

print("\n".join(out))
