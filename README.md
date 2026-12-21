<div align="center">

# StayFlow HMS
### Hotel Management & Booking System — Microsoft SQL Server · FastAPI · Concurrency Lab

<p>
  <img src="https://img.shields.io/badge/Microsoft_SQL_Server-T--SQL-CC2927?style=for-the-badge&logo=microsoftsqlserver&logoColor=white" alt="SQL Server" />
  <img src="https://img.shields.io/badge/FastAPI-Python_3-009688?style=for-the-badge&logo=fastapi&logoColor=white" alt="FastAPI" />
  <img src="https://img.shields.io/badge/Database-3NF_8_Tables-2563EB?style=for-the-badge" alt="3NF Database" />
  <img src="https://img.shields.io/badge/Concurrency-Isolation_%26_Error_1205-D97706?style=for-the-badge" alt="Concurrency Lab" />
</p>

<p>
  A full-stack Hotel Management and Booking Web Application built on <strong>Microsoft SQL Server (T-SQL)</strong>,
  <strong>Python FastAPI (<code>pyodbc</code>)</strong>, and <strong>Vanilla HTML/CSS/JS</strong>.<br />
  Engineered to demonstrate production-grade <strong>DBMS concepts</strong>: 3NF relational modeling, DB-level constraints,
  views, triggers, stored procedures, ACID transactions, isolation levels, live deadlock recovery (<code>Error 1205</code>),
  audit logging, and backup/restore verification.
</p>

<p>
  <a href="#application-preview"><img src="https://img.shields.io/badge/Preview-1E293B?style=flat-square" alt="Preview" /></a>
  <a href="#database-design--erd-3nf"><img src="https://img.shields.io/badge/ERD_%26_Schema-1E293B?style=flat-square" alt="ERD & Schema" /></a>
  <a href="#sql-server-objects-6-views--3-triggers--6-procedures"><img src="https://img.shields.io/badge/SQL_Objects-1E293B?style=flat-square" alt="SQL Objects" /></a>
  <a href="#api-endpoints-reference"><img src="https://img.shields.io/badge/API_Reference-1E293B?style=flat-square" alt="API Reference" /></a>
  <a href="#setup--running-locally"><img src="https://img.shields.io/badge/Setup-1E293B?style=flat-square" alt="Setup" /></a>
  <a href="#testing--validation-report"><img src="https://img.shields.io/badge/Testing-1E293B?style=flat-square" alt="Testing" /></a>
</p>

</div>

---

## Application Preview

<table>
  <tr>
    <td align="center" width="50%">
      <strong>Dashboard &amp; Live SQL Charts</strong><br /><br />
      <img src="screenshots/01_dashboard.jpeg" alt="Dashboard and Live SQL Charts" width="100%" />
    </td>
    <td align="center" width="50%">
      <strong>Bookings, Billing &amp; Payment History</strong><br /><br />
      <img src="screenshots/02_bookings.jpeg" alt="Bookings and Payment History" width="100%" />
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <strong>DBMS Concurrency Lab (Isolation &amp; Error 1205)</strong><br /><br />
      <img src="screenshots/03_concurrency_lab.jpeg" alt="DBMS Concurrency Lab" width="100%" />
    </td>
    <td align="center" width="50%">
      <strong>SQL Server Backup &amp; Verification (SSMS)</strong><br /><br />
      <img src="screenshots/04_ssms_backup.jpeg" alt="SQL Server Backup Verification" width="100%" />
    </td>
  </tr>
</table>

---

## Database Design — ERD (3NF)

Actual **SQL Server Management Studio (SSMS)** Database Diagram for the 8 tables in `HotelDBMS`:

<p align="center">
  <img src="screenshots/05_erd_ssms.png" alt="SQL Server 3NF Database Diagram" width="78%" />
</p>

<details>
<summary><strong>Expand Interactive Mermaid ERD (Columns, Keys &amp; Constraints)</strong></summary>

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

</details>

### Key Schema & Integrity Decisions
- **3NF Normalization**: Pricing and occupancy live in `RoomTypes` instead of repeating in `Rooms`. Extra hotel services use the `BookingServices` junction table (`M:N`) with `unit_price_at_time` to preserve historical invoice accuracy even if service prices change later.
- **Database-Level Protection**: Foreign keys avoid `ON DELETE CASCADE` to protect rooms and guests tied to historical bookings. A filtered unique index (`UX_Guests_Email`) enforces unique non-null emails while allowing multiple `NULL` values.
- **Query-Driven Indexing**: Non-clustered indexes on `(room_id, check_in_date, check_out_date) INCLUDE (status)`, `Bookings(guest_id)`, `Payments(booking_id)`, and `Rooms(status, type_id)`.

---

## SQL Server Objects (6 Views · 3 Triggers · 6 Procedures)

| Type | Object Name | Purpose |
| :--- | :--- | :--- |
| **View** | `vw_DashboardKPIs` | Occupancy rate, room status counts, active bookings, and collected revenue |
| **View** | `vw_RoomCatalog` | Room inventory joined with room type pricing and capacity |
| **View** | `vw_BookingSummary` | Complete booking financials (`room_total`, `services_total`, `grand_total`, `paid_amount`, `balance_due`) |
| **View** | `vw_BookingStatusDistribution` | Booking counts and totals grouped by status |
| **View** | `vw_OccupancyByRoomType` | Occupied vs. total rooms per room type |
| **View** | `vw_RevenueByMethod` | Collected revenue grouped by payment method |
| **Trigger** | `trg_Bookings_AfterUpdate` | Syncs `Rooms.status` and logs `BOOKING_CHECKED_IN`, `BOOKING_CHECKED_OUT`, and `BOOKING_CANCELLED` |
| **Trigger** | `trg_BookingServices_AfterInsert` | Logs `SERVICE_ADDED` entries to `AuditLog` |
| **Trigger** | `trg_Guests_AfterInsert` | Logs `GUEST_REGISTERED` entries to `AuditLog` |
| **Procedure** | `sp_GetAvailableRooms` | Returns non-maintenance rooms with zero date overlaps |
| **Procedure** | `sp_CreateBooking` | Atomic booking under `SERIALIZABLE` isolation (`UPDLOCK, HOLDLOCK`) with Error `1205` retry |
| **Procedure** | `sp_UpdateBookingStatus` | Transactional booking lifecycle status update |
| **Procedure** | `sp_AddBookingService` | Adds extra service with price snapshot inside a transaction |
| **Procedure** | `sp_RecordPayment` | `SERIALIZABLE` payment validation against `balance_due` + `PAYMENT_RECORDED` audit entry |
| **Procedure** | `sp_DeadlockWorker` | Opposite-order lock worker demonstrating Error `1205` detection, rollback, and safe auto-retry |

---

## API Endpoints Reference

| Method | Endpoint | Description |
| :--- | :--- | :--- |
| `GET` | `/api/health` | Verifies live SQL Server connection (`@@SERVERNAME`, `DB_NAME()`) |
| `GET` | `/api/dashboard` | Returns KPIs, 3 analytics views, and recent `AuditLog` events |
| `GET` / `PUT` | `/api/rooms`, `/api/rooms/{id}` | Lists/filters room inventory and updates floor/status |
| `GET` | `/api/rooms/available` | Calls `sp_GetAvailableRooms` for a selected date range |
| `GET` / `POST` / `PUT` | `/api/guests`, `/api/guests/{id}` | Searches, registers, updates guests, and loads booking history |
| `GET` / `POST` | `/api/bookings` | Lists/filters bookings and creates atomic bookings via `sp_CreateBooking` |
| `GET` / `PATCH` | `/api/bookings/{id}/details`, `/status` | Fetches full payment/service history and updates status via `sp_UpdateBookingStatus` |
| `POST` | `/api/bookings/{id}/services`, `/payments` | Adds services (`sp_AddBookingService`) and validates payments (`sp_RecordPayment`) |
| `POST` | `/api/lab/isolation-demo` | Live 2-session `READ UNCOMMITTED` vs. `READ COMMITTED` experiment |
| `POST` | `/api/lab/deadlock-demo` | Live 2-session opposite-order Deadlock (`Error 1205`) + auto-retry demo |

---

## Project Structure

```text
stayflow-hotel-dbms/
├── db.py                                    # SQL Server ODBC connection helper (pyodbc)
├── main.py                                  # FastAPI REST API + Concurrency Lab endpoints
├── requirements.txt                         # Python dependencies
├── .gitignore
├── README.md
├── sql/
│   ├── 01_schema_and_seed.sql               # Database, 8 tables (3NF), constraints, indexes, seed data
│   ├── 02_views_triggers_procedures.sql     # Core Views, Triggers, and Stored Procedures
│   ├── 03_audit_payments_deadlock_retry.sql # Enhanced AuditLog, sp_RecordPayment, Analytics Views, Retry
│   └── 04_backup_restore.sql                # Full Backup, RESTORE VERIFYONLY, and Restore scripts
├── static/
│   ├── index.html                           # Offline-ready Web App UI
│   ├── styles.css                           # Responsive layout & CSS bar charts
│   └── app.js                               # API client, filters, modals, Concurrency Lab UI
└── screenshots/                             # App previews, SSMS Backup & 3NF ERD diagram
```

---

## Setup & Running Locally

### Prerequisites
- Microsoft SQL Server (2019/2022+) & SQL Server Management Studio (SSMS)
- ODBC Driver 17 or 18 for SQL Server
- Python 3.10+

### Quick Start
1. **Deploy the Database**: Open SSMS and execute the scripts in `sql/` in order:
   - `sql/01_schema_and_seed.sql`
   - `sql/02_views_triggers_procedures.sql`
   - `sql/03_audit_payments_deadlock_retry.sql`
2. **Configure Server Name**: If your SQL Server instance is not `localhost`, update `SERVER` in `db.py` (or set `SQL_SERVER_HOST`).
3. **Install Dependencies & Start FastAPI**:
   ```powershell
   pip install -r requirements.txt
   uvicorn main:app --reload
   ```
4. Open `http://127.0.0.1:8000` (interactive Swagger docs at `http://127.0.0.1:8000/docs`).

---

## Backup & Restore
Full scripts are located in `sql/04_backup_restore.sql`:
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

---

## Engineering Takeaways
- **Direct SQL (`pyodbc`) over ORM**: Keeps transaction boundaries, lock hints (`UPDLOCK, HOLDLOCK`), and isolation levels explicit and auditable.
- **Database-First Integrity**: Critical rules (double-booking prevention, payment balance validation, audit trails) live inside SQL Server so no client or script can bypass them.
- **Audit Accuracy on Rollback**: Normal audit entries run inside the main transaction (rolling back on failure), while `DEADLOCK_DETECTED` logs execute after `ROLLBACK` so incident records survive.

## Roadmap / Future Enhancements
- Role-based authentication (`Admin` / `Receptionist`) using JWT.
- Automated `pytest` integration test suite for concurrency and edge cases.
- Docker Compose setup bundling SQL Server Linux + FastAPI.
- Printable PDF invoice generation for guest checkout.

---

## Author

<div align="center">

**El-Sayed Samir Farag**  
Data Engineering & Machine Learning Enthusiast

<p>
  <a href="https://github.com/el-sayedsamir">
    <img src="https://img.shields.io/badge/GitHub-el--sayedsamir-181717?style=for-the-badge&logo=github&logoColor=white" alt="GitHub" />
  </a>
  <a href="https://www.linkedin.com/in/elsayedfarag">
    <img src="https://img.shields.io/badge/LinkedIn-El--Sayed_Farag-0A66C2?style=for-the-badge&logo=linkedin&logoColor=white" alt="LinkedIn" />
  </a>
  <a href="mailto:abohissenelsayed737@gmail.com">
    <img src="https://img.shields.io/badge/Email-Contact_Me-EA4335?style=for-the-badge&logo=gmail&logoColor=white" alt="Email" />
  </a>
</p>

<sub>Released under the MIT License.</sub>

</div>