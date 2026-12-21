# StayFlow HMS — Hotel Management & Booking System

[https://img.shields.io/badge/Microsoft%20SQL%20Server-T--SQL-CC2927?style=for-the-badge&logo=microsoftsqlserver&logoColor=white]
[https://img.shields.io/badge/FastAPI-Python-009688?style=for-the-badge&logo=fastapi&logoColor=white]
[https://img.shields.io/badge/Schema-3NF%20(8%20Tables]-2563EB?style=for-the-badge)
[https://img.shields.io/badge/ACID-Isolation%20%26%20Deadlock%20Lab-D97706?style=for-the-badge]

A full-stack Hotel Management and Booking Web Application built on **Microsoft SQL Server (T-SQL)**, **Python FastAPI (`pyodbc`)**, and **Vanilla HTML/CSS/JS**.  
Designed as a practical showcase of core **Database Management System (DBMS)** engineering: 3NF relational modeling, DB-level business rules, views, triggers, stored procedures, ACID transactions, isolation levels, live deadlock recovery (`Error 1205`), audit logging, and backup/restore verification.

---

## Application Preview

| Dashboard & Live SQL Charts | Bookings, Billing & Payment History |
| :---: | :---: |
| [screenshots/01_dashboard.png] | [screenshots/02_bookings.png] |

| DBMS Concurrency Lab (Isolation & Error 1205) | SQL Server Backup & Verification (SSMS) |
| :---: | :---: |
| [screenshots/03_concurrency_lab.png] | [screenshots/04_ssms_backup.png] |

---

## Key Features
- **3NF Relational Database (8 Tables)**: Clean separation of `RoomTypes`, `Rooms`, `Guests`, `Bookings`, `Payments`, `Services`, `BookingServices` (M:N bridge), and `AuditLog`.
- **Database-Enforced Business Rules**: Double-booking prevention under `SERIALIZABLE` locks, DB-level payment validation against remaining balance (`sp_RecordPayment`), unique `national_id`, filtered unique `email` index, and foreign key protection for historical records.
- **Automated Audit Trail**: Triggers automatically sync room status (`Available` / `Occupied`) and record lifecycle events (`BOOKING_CREATED`, `BOOKING_CHECKED_IN`, `BOOKING_CHECKED_OUT`, `BOOKING_CANCELLED`, `PAYMENT_RECORDED`, `GUEST_REGISTERED`, `DEADLOCK_DETECTED`).
- **Live DBMS Concurrency Lab**: Built directly into the web app to run two concurrent SQL Server sessions live:
  - **Isolation Levels Demo**: Compares `READ UNCOMMITTED` (Dirty Read of a rolled-back `9999 EGP` update) vs. `READ COMMITTED` (blocks safely until `ROLLBACK`).
  - **Deadlock Simulation & Auto-Retry**: Triggers a real opposite-order lock cycle (`Room 101 <-> Room 102`), catches **SQL Server Error 1205**, rolls back, logs to `AuditLog`, and recovers cleanly via bounded retry logic.
- **Zero-CDN Offline Frontend**: Fast, responsive UI with live SQL-backed bar charts, search/status filters, guest/room editing, and booking detail modals.

---

## Project Structure

```text
hotel-dbms-webapp/
├── db.py                                   # SQL Server ODBC connection helper (pyodbc)
├── main.py                                 # FastAPI REST API + Concurrency Lab endpoints
├── requirements.txt                        # Python dependencies
├── .gitignore
├── README.md
├── sql/
│   ├── 01_schema_and_seed.sql              # Database, 8 tables (3NF), constraints, indexes, seed data
│   ├── 02_views_triggers_procedures.sql    # Core Views, Triggers, and Stored Procedures
│   ├── 03_audit_payments_deadlock_retry.sql# Enhanced AuditLog, sp_RecordPayment, Analytics Views, Retry logic
│   └── 04_backup_restore.sql               # Full Backup, RESTORE VERIFYONLY, and Restore scripts
├── static/
│   ├── index.html                          # Web App UI
│   ├── styles.css                          # Styling & offline charts
│   └── app.js                              # API client, filters, modals, Concurrency Lab UI
└── screenshots/                            # App & SSMS verification screenshots
```

---

## Entity-Relationship Diagram (ERD)

```mermaid
erDiagram
    RoomTypes ||--o{ Rooms : "classifies (1:N)"
    Rooms ||--o{ Bookings : "reserved_in (1:N)"
    Guests ||--o{ Bookings : "makes (1:N)"
    Bookings ||--o{ Payments : "settled_by (1:N)"
    Bookings ||--o{ BookingServices : "includes (1:N)"
    Services ||--o{ BookingServices : "ordered_via (1:N)"

    RoomTypes {
        INT type_id PK
        NVARCHAR type_name UK
        DECIMAL base_price "CHECK > 0"
        INT max_occupancy "CHECK 1..10"
        NVARCHAR description
    }

    Rooms {
        INT room_id PK
        VARCHAR room_number UK
        INT floor_number "CHECK >= 0"
        INT type_id FK
        VARCHAR status "Available|Occupied|Maintenance"
    }

    Guests {
        INT guest_id PK
        NVARCHAR full_name
        VARCHAR national_id UK
        VARCHAR phone
        VARCHAR email "Filtered UK (NOT NULL)"
        NVARCHAR nationality
        DATETIME2 created_at
    }

    Bookings {
        INT booking_id PK
        INT guest_id FK
        INT room_id FK
        DATE check_in_date
        DATE check_out_date "CHECK > check_in_date"
        VARCHAR status "Pending|Confirmed|CheckedIn|CheckedOut|Cancelled"
        DECIMAL total_amount "CHECK >= 0"
        DATETIME2 created_at
    }

    Payments {
        INT payment_id PK
        INT booking_id FK
        DECIMAL amount "CHECK > 0"
        VARCHAR payment_method "Cash|Card|BankTransfer|Wallet"
        VARCHAR payment_status "Pending|Paid|Refunded"
        DATETIME2 paid_at
    }

    Services {
        INT service_id PK
        NVARCHAR service_name UK
        DECIMAL unit_price "CHECK > 0"
    }

    BookingServices {
        INT booking_service_id PK
        INT booking_id FK
        INT service_id FK
        INT quantity "CHECK > 0"
        DECIMAL unit_price_at_time "CHECK > 0"
        DATETIME2 requested_at
    }

    AuditLog {
        INT log_id PK
        VARCHAR event_type
        VARCHAR table_name
        INT record_id
        NVARCHAR details
        DATETIME2 created_at
    }
```

---

## SQL Server Objects (6 Views · 3 Triggers · 6 Procedures)

| Type | Object Name | Purpose |
| :--- | :--- | :--- |
| **View** | `vw_DashboardKPIs` | Occupancy rate, room status counts, active bookings, collected revenue |
| **View** | `vw_RoomCatalog` | Room inventory joined with room type pricing and capacity |
| **View** | `vw_BookingSummary` | Complete booking financials (`room_total`, `services_total`, `grand_total`, `paid_amount`, `balance_due`) |
| **View** | `vw_BookingStatusDistribution` | Booking counts and totals grouped by status |
| **View** | `vw_OccupancyByRoomType` | Occupied vs. total rooms per room type |
| **View** | `vw_RevenueByMethod` | Collected revenue grouped by payment method |
| **Trigger** | `trg_Bookings_AfterUpdate` | Syncs `Rooms.status` and logs `BOOKING_CHECKED_IN`, `BOOKING_CHECKED_OUT`, `BOOKING_CANCELLED` |
| **Trigger** | `trg_BookingServices_AfterInsert` | Logs `SERVICE_ADDED` entries to `AuditLog` |
| **Trigger** | `trg_Guests_AfterInsert` | Logs `GUEST_REGISTERED` entries to `AuditLog` |
| **Procedure** | `sp_GetAvailableRooms` | Returns non-maintenance rooms with zero date overlaps |
| **Procedure** | `sp_CreateBooking` | Atomic booking under `SERIALIZABLE` isolation with `UPDLOCK, HOLDLOCK` and Error `1205` retry |
| **Procedure** | `sp_UpdateBookingStatus` | Transactional booking status transition |
| **Procedure** | `sp_AddBookingService` | Adds extra service with price snapshot (`unit_price_at_time`) |
| **Procedure** | `sp_RecordPayment` | `SERIALIZABLE` payment validation against `balance_due` + `PAYMENT_RECORDED` audit entry |
| **Procedure** | `sp_DeadlockWorker` | Opposite-order lock worker demonstrating Error `1205` detection, rollback, and auto-retry |

---

## Setup & Installation

### Prerequisites
- Microsoft SQL Server (2019/2022+) & SSMS
- ODBC Driver 17 or 18 for SQL Server
- Python 3.10+

### Steps
1. **Initialize SQL Server Database**: Run the scripts inside `sql/` in order using SSMS:
   - `sql/01_schema_and_seed.sql`
   - `sql/02_views_triggers_procedures.sql`
   - `sql/03_audit_payments_deadlock_retry.sql`
2. **Configure Server Name**: If your SQL Server instance is not `localhost`, update `SERVER` in `db.py` (or set `SQL_SERVER_HOST`).
3. **Install Dependencies & Run**:
   ```powershell
   pip install -r requirements.txt
   uvicorn main:app --reload
   ```
4. Open `http://127.0.0.1:8000` (Swagger API docs available at `http://127.0.0.1:8000/docs`).

---

## Backup & Restore
Full scripts are provided in `sql/04_backup_restore.sql`:
```sql
BACKUP DATABASE HotelDBMS
TO DISK = N'D:\HotelDBMS.bak'
WITH FORMAT, INIT, NAME = N'HotelDBMS-Full-Backup';
GO

RESTORE VERIFYONLY FROM DISK = N'D:\HotelDBMS.bak';
GO
```

---

## Testing & Validation Report
| # | Test Case | Expected Result | Actual Result | Status |
| :--- | :--- | :--- | :--- | :--- |
| 1 | Schema & seed deployment | 8 tables, constraints, and indexes created | Verified in SSMS (`No issues found`) | Pass |
| 2 | Views, Triggers & Procedures | 6 Views, 3 Triggers, 6 Procedures deployed | Verified via SQL Server catalog views | Pass |
| 3 | API ↔ SQL Server health | `/api/health` returns `connected` | Connected to `HotelDBMS` on local SQL Server | Pass |
| 4 | Overlap & double-booking check | Conflicting dates rejected (`Error 50004`) | Blocked under `SERIALIZABLE` range lock | Pass |
| 5 | Duplicate National ID check | Duplicate insert rejected by `UNIQUE` | Blocked at DB layer; error shown in UI | Pass |
| 6 | Payment balance validation | Rejects `<= 0` or `> balance_due` | Enforced in `sp_RecordPayment` + logged | Pass |
| 7 | Check-In / Check-Out / Cancel | Room status synced + `AuditLog` updated | Trigger synced `Rooms` and logged exact event | Pass |
| 8 | Isolation Level Demo | Dirty Read (`9999`) vs. Safe Read (`1200`) | Both confirmed live after writer `ROLLBACK` | Pass |
| 9 | Deadlock Simulation & Retry | Victim hits Error `1205`, logs, retries & commits | Recovered cleanly on Attempt 2 | Pass |
| 10 | Backup & Restore verification | `.bak` created and verified valid | 754 pages backed up in 0.051s; verified valid | Pass |