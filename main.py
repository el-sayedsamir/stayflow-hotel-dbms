import os
import time
from concurrent.futures import ThreadPoolExecutor
from typing import Literal, Optional

import pyodbc
from fastapi import FastAPI, HTTPException, Query
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

from db import fetch_all, fetch_one, get_connection

app = FastAPI(title="HotelDBMS Web App", version="2.0.0")

if os.path.isdir("static"):
    app.mount("/static", StaticFiles(directory="static"), name="static")


def _clean_sql_error(err: Exception) -> str:
    msg = str(err)
    if "[SQL Server]" in msg:
        msg = msg.split("[SQL Server]")[-1]
    return msg.strip(" ()'")


# -------------------- Pydantic Models --------------------

class GuestCreate(BaseModel):
    full_name: str = Field(..., min_length=2, max_length=100)
    national_id: str = Field(..., min_length=5, max_length=30)
    phone: str = Field(..., min_length=6, max_length=20)
    email: Optional[str] = None
    nationality: str = "Egyptian"


class RoomUpdate(BaseModel):
    floor_number: int = Field(..., ge=0)
    status: Literal["Available", "Occupied", "Maintenance"]


class BookingCreate(BaseModel):
    guest_id: int
    room_id: int
    check_in_date: str   # YYYY-MM-DD
    check_out_date: str  # YYYY-MM-DD
    initial_payment: float = Field(default=0, ge=0)
    payment_method: Literal["Cash", "Card", "BankTransfer", "Wallet"] = "Card"


class StatusUpdate(BaseModel):
    status: Literal["Pending", "Confirmed", "CheckedIn", "CheckedOut", "Cancelled"]


class ServiceAdd(BaseModel):
    service_id: int
    quantity: int = Field(default=1, ge=1)


class PaymentCreate(BaseModel):
    amount: float = Field(..., gt=0)
    payment_method: Literal["Cash", "Card", "BankTransfer", "Wallet"] = "Card"


class IsolationRequest(BaseModel):
    mode: Literal["dirty_read", "safe_read"] = "dirty_read"


# -------------------- Root & Health --------------------

@app.get("/")
def serve_frontend():
    index_path = os.path.join("static", "index.html")
    if os.path.isfile(index_path):
        return FileResponse(index_path)
    return {"message": "HotelDBMS API is running. Visit /docs to test endpoints."}


@app.get("/api/health")
def health_check():
    try:
        with get_connection(autocommit=True) as conn:
            cur = conn.cursor()
            cur.execute("SELECT @@SERVERNAME AS server_name, DB_NAME() AS database_name")
            info = fetch_one(cur)
        return {"status": "connected", **info}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Database connection failed: {e}")


# -------------------- Dashboard & Audit --------------------

@app.get("/api/dashboard")
def get_dashboard():
    with get_connection(autocommit=True) as conn:
        cur = conn.cursor()
        cur.execute("SELECT * FROM vw_DashboardKPIs")
        kpis = fetch_one(cur)

        cur.execute("SELECT * FROM vw_BookingStatusDistribution ORDER BY booking_count DESC")
        status_dist = fetch_all(cur)

        cur.execute("SELECT * FROM vw_OccupancyByRoomType ORDER BY type_name")
        occupancy_by_type = fetch_all(cur)

        cur.execute("SELECT * FROM vw_RevenueByMethod ORDER BY total_revenue DESC")
        revenue_by_method = fetch_all(cur)

        cur.execute("SELECT TOP 15 * FROM AuditLog ORDER BY log_id DESC")
        logs = fetch_all(cur)

    return {
        "kpis": kpis,
        "status_distribution": status_dist,
        "occupancy_by_type": occupancy_by_type,
        "revenue_by_method": revenue_by_method,
        "recent_logs": logs,
    }


@app.get("/api/audit-log")
def get_audit_log(limit: int = Query(default=30, ge=1, le=200)):
    with get_connection(autocommit=True) as conn:
        cur = conn.cursor()
        cur.execute("SELECT TOP (?) * FROM AuditLog ORDER BY log_id DESC", (limit,))
        return fetch_all(cur)


# -------------------- Rooms --------------------

@app.get("/api/rooms")
def list_rooms(status: Optional[str] = None):
    with get_connection(autocommit=True) as conn:
        cur = conn.cursor()
        if status and status in ("Available", "Occupied", "Maintenance"):
            cur.execute(
                "SELECT * FROM vw_RoomCatalog WHERE status = ? ORDER BY room_number",
                (status,),
            )
        else:
            cur.execute("SELECT * FROM vw_RoomCatalog ORDER BY room_number")
        return fetch_all(cur)


@app.put("/api/rooms/{room_id}")
def update_room(room_id: int, payload: RoomUpdate):
    try:
        with get_connection(autocommit=False) as conn:
            cur = conn.cursor()
            cur.execute(
                """
                UPDATE Rooms
                SET floor_number = ?, status = ?
                OUTPUT INSERTED.*
                WHERE room_id = ?
                """,
                (payload.floor_number, payload.status, room_id),
            )
            room = fetch_one(cur)
            if not room:
                raise HTTPException(status_code=404, detail="Room not found.")
            cur.execute(
                """
                INSERT INTO AuditLog (event_type, table_name, record_id, details)
                VALUES ('ROOM_UPDATED', 'Rooms', ?, ?)
                """,
                (room_id, f"Updated Room #{room_id}: Floor {payload.floor_number}, Status {payload.status}"),
            )
            conn.commit()
            return room
    except HTTPException:
        raise
    except pyodbc.Error as e:
        raise HTTPException(status_code=400, detail=_clean_sql_error(e))


@app.get("/api/rooms/available")
def search_available_rooms(check_in: str, check_out: str):
    try:
        with get_connection(autocommit=True) as conn:
            cur = conn.cursor()
            cur.execute("EXEC sp_GetAvailableRooms ?, ?", (check_in, check_out))
            return fetch_all(cur)
    except pyodbc.Error as e:
        raise HTTPException(status_code=400, detail=_clean_sql_error(e))


# -------------------- Guests --------------------

@app.get("/api/guests")
def list_guests(search: Optional[str] = None):
    with get_connection(autocommit=True) as conn:
        cur = conn.cursor()
        if search and search.strip():
            like = f"%{search.strip()}%"
            cur.execute(
                """
                SELECT * FROM Guests
                WHERE full_name LIKE ? OR national_id LIKE ?
                ORDER BY guest_id DESC
                """,
                (like, like),
            )
        else:
            cur.execute("SELECT * FROM Guests ORDER BY guest_id DESC")
        return fetch_all(cur)


@app.post("/api/guests", status_code=201)
def create_guest(payload: GuestCreate):
    try:
        with get_connection(autocommit=False) as conn:
            cur = conn.cursor()
            cur.execute(
                """
                INSERT INTO Guests (full_name, national_id, phone, email, nationality)
                OUTPUT INSERTED.*
                VALUES (?, ?, ?, ?, ?)
                """,
                (
                    payload.full_name,
                    payload.national_id,
                    payload.phone,
                    payload.email or None,
                    payload.nationality,
                ),
            )
            guest = fetch_one(cur)
            conn.commit()
            return guest
    except pyodbc.Error as e:
        raise HTTPException(status_code=400, detail=_clean_sql_error(e))


@app.put("/api/guests/{guest_id}")
def update_guest(guest_id: int, payload: GuestCreate):
    try:
        with get_connection(autocommit=False) as conn:
            cur = conn.cursor()
            cur.execute(
                """
                UPDATE Guests
                SET full_name = ?, national_id = ?, phone = ?, email = ?, nationality = ?
                OUTPUT INSERTED.*
                WHERE guest_id = ?
                """,
                (
                    payload.full_name,
                    payload.national_id,
                    payload.phone,
                    payload.email or None,
                    payload.nationality,
                    guest_id,
                ),
            )
            guest = fetch_one(cur)
            if not guest:
                raise HTTPException(status_code=404, detail="Guest not found.")
            cur.execute(
                """
                INSERT INTO AuditLog (event_type, table_name, record_id, details)
                VALUES ('GUEST_UPDATED', 'Guests', ?, ?)
                """,
                (guest_id, f"Updated guest profile: {payload.full_name}"),
            )
            conn.commit()
            return guest
    except HTTPException:
        raise
    except pyodbc.Error as e:
        raise HTTPException(status_code=400, detail=_clean_sql_error(e))


@app.get("/api/guests/{guest_id}/bookings")
def get_guest_bookings(guest_id: int):
    with get_connection(autocommit=True) as conn:
        cur = conn.cursor()
        cur.execute(
            "SELECT * FROM vw_BookingSummary WHERE guest_id = ? ORDER BY booking_id DESC",
            (guest_id,),
        )
        return fetch_all(cur)


# -------------------- Bookings, Services & Payments --------------------

@app.get("/api/bookings")
def list_bookings(status: Optional[str] = None, search: Optional[str] = None):
    with get_connection(autocommit=True) as conn:
        cur = conn.cursor()
        clauses, params = [], []
        if status and status != "ALL":
            clauses.append("status = ?")
            params.append(status)
        if search and search.strip():
            like = f"%{search.strip()}%"
            clauses.append("(guest_name LIKE ? OR room_number LIKE ? OR CAST(booking_id AS VARCHAR(20)) LIKE ?)")
            params.extend([like, like, like])
        where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        cur.execute(f"SELECT * FROM vw_BookingSummary {where_sql} ORDER BY booking_id DESC", params)
        return fetch_all(cur)


@app.get("/api/bookings/{booking_id}/details")
def get_booking_details(booking_id: int):
    with get_connection(autocommit=True) as conn:
        cur = conn.cursor()
        cur.execute("SELECT * FROM vw_BookingSummary WHERE booking_id = ?", (booking_id,))
        booking = fetch_one(cur)
        if not booking:
            raise HTTPException(status_code=404, detail="Booking not found.")
        cur.execute(
            "SELECT * FROM Payments WHERE booking_id = ? ORDER BY paid_at DESC",
            (booking_id,),
        )
        payments = fetch_all(cur)
        cur.execute(
            """
            SELECT bs.booking_service_id, s.service_name, bs.quantity,
                   bs.unit_price_at_time, (bs.quantity * bs.unit_price_at_time) AS line_total,
                   bs.requested_at
            FROM BookingServices bs
            INNER JOIN Services s ON bs.service_id = s.service_id
            WHERE bs.booking_id = ?
            ORDER BY bs.requested_at DESC
            """,
            (booking_id,),
        )
        services = fetch_all(cur)
    return {"booking": booking, "payments": payments, "services": services}


@app.post("/api/bookings", status_code=201)
def create_booking(payload: BookingCreate):
    try:
        with get_connection(autocommit=True) as conn:
            cur = conn.cursor()
            cur.execute(
                "EXEC sp_CreateBooking ?, ?, ?, ?, ?, ?",
                (
                    payload.guest_id,
                    payload.room_id,
                    payload.check_in_date,
                    payload.check_out_date,
                    payload.initial_payment,
                    payload.payment_method,
                ),
            )
            return fetch_one(cur)
    except pyodbc.Error as e:
        raise HTTPException(status_code=400, detail=_clean_sql_error(e))


@app.patch("/api/bookings/{booking_id}/status")
def update_booking_status(booking_id: int, payload: StatusUpdate):
    try:
        with get_connection(autocommit=True) as conn:
            cur = conn.cursor()
            cur.execute("EXEC sp_UpdateBookingStatus ?, ?", (booking_id, payload.status))
            return fetch_one(cur)
    except pyodbc.Error as e:
        raise HTTPException(status_code=400, detail=_clean_sql_error(e))


@app.get("/api/services")
def list_services():
    with get_connection(autocommit=True) as conn:
        cur = conn.cursor()
        cur.execute("SELECT * FROM Services ORDER BY service_id")
        return fetch_all(cur)


@app.post("/api/bookings/{booking_id}/services", status_code=201)
def add_service_to_booking(booking_id: int, payload: ServiceAdd):
    try:
        with get_connection(autocommit=True) as conn:
            cur = conn.cursor()
            cur.execute(
                "EXEC sp_AddBookingService ?, ?, ?",
                (booking_id, payload.service_id, payload.quantity),
            )
            return fetch_one(cur)
    except pyodbc.Error as e:
        raise HTTPException(status_code=400, detail=_clean_sql_error(e))


@app.post("/api/bookings/{booking_id}/payments", status_code=201)
def record_payment(booking_id: int, payload: PaymentCreate):
    try:
        # Enforces DB-level balance validation & AuditLog inside SERIALIZABLE transaction
        with get_connection(autocommit=True) as conn:
            cur = conn.cursor()
            cur.execute(
                "EXEC sp_RecordPayment ?, ?, ?",
                (booking_id, payload.amount, payload.payment_method),
            )
            return fetch_one(cur)
    except pyodbc.Error as e:
        raise HTTPException(status_code=400, detail=_clean_sql_error(e))


# -------------------- DBMS Concurrency Lab --------------------

@app.post("/api/lab/deadlock-demo")
def run_deadlock_demo():
    started = time.perf_counter()

    def _run_worker(name: str, first_id: int, second_id: int):
        with get_connection(autocommit=True) as conn:
            cur = conn.cursor()
            cur.execute("EXEC sp_DeadlockWorker ?, ?, ?, ?, ?", (name, first_id, second_id, 2, 3))
            return fetch_one(cur)

    with ThreadPoolExecutor(max_workers=2) as pool:
        f1 = pool.submit(_run_worker, "Worker-A (Room 1 -> 2)", 1, 2)
        f2 = pool.submit(_run_worker, "Worker-B (Room 2 -> 1)", 2, 1)
        res_a = f1.result()
        res_b = f2.result()

    elapsed_ms = round((time.perf_counter() - started) * 1000)
    deadlock_occurred = any(w and w.get("deadlock_detected") for w in (res_a, res_b))
    return {
        "scenario": "Two-Session Opposite-Order Locking (Room 101 <-> Room 102)",
        "deadlock_detected": deadlock_occurred,
        "elapsed_ms": elapsed_ms,
        "workers": [res_a, res_b],
    }


@app.post("/api/lab/isolation-demo")
def run_isolation_demo(payload: IsolationRequest):
    iso_sql = (
        "SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED"
        if payload.mode == "dirty_read"
        else "SET TRANSACTION ISOLATION LEVEL READ COMMITTED"
    )

    def _writer():
        t0 = time.perf_counter()
        with get_connection(autocommit=False) as conn:
            cur = conn.cursor()
            cur.execute("SELECT base_price FROM RoomTypes WHERE type_id = 1")
            original = float(cur.fetchone()[0])
            cur.execute("UPDATE RoomTypes SET base_price = 9999.00 WHERE type_id = 1")
            time.sleep(2.5)
            conn.rollback()
            return original, round((time.perf_counter() - t0) * 1000)

    def _reader():
        time.sleep(0.6)
        t0 = time.perf_counter()
        with get_connection(autocommit=True) as conn:
            cur = conn.cursor()
            cur.execute(iso_sql)
            cur.execute("SELECT base_price FROM RoomTypes WHERE type_id = 1")
            seen_price = float(cur.fetchone()[0])
        return seen_price, round((time.perf_counter() - t0) * 1000)

    with ThreadPoolExecutor(max_workers=2) as pool:
        fw = pool.submit(_writer)
        fr = pool.submit(_reader)
        original_price, writer_ms = fw.result()
        seen_price, reader_ms = fr.result()

    return {
        "mode": payload.mode,
        "isolation_level": "READ UNCOMMITTED" if payload.mode == "dirty_read" else "READ COMMITTED",
        "writer_status": "ROLLED BACK (2.5s open transaction)",
        "writer_time_ms": writer_ms,
        "reader_status": "READ UNCOMMITTED VALUE" if seen_price != original_price else "WAITED & READ COMMITTED VALUE",
        "reader_wait_ms": reader_ms,
        "uncommitted_temp_price": 9999.00,
        "reader_saw_price": seen_price,
        "final_committed_price": original_price,
        "dirty_read_occurred": seen_price != original_price,
        "explanation": (
            "Reader bypassed the writer's lock and read uncommitted data (9999.00) that was later rolled back!"
            if seen_price != original_price
            else "Reader waited until the writer executed ROLLBACK, then safely read the true committed price."
        ),
    }