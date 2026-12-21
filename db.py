import os
import datetime
from decimal import Decimal
import pyodbc

# Change this to your SSMS server name if needed (run `SELECT @@SERVERNAME;` in SSMS)
SERVER = os.getenv("SQL_SERVER_HOST", "localhost")
DATABASE = os.getenv("SQL_SERVER_DB", "HotelDBMS")


def _pick_driver() -> str:
    installed = pyodbc.drivers()
    for preferred in (
        "ODBC Driver 18 for SQL Server",
        "ODBC Driver 17 for SQL Server",
        "SQL Server",
    ):
        if preferred in installed:
            return preferred
    raise RuntimeError(f"No SQL Server ODBC driver found. Installed drivers: {installed}")


DRIVER = _pick_driver()


def get_connection(autocommit: bool = False) -> pyodbc.Connection:
    conn_str = (
        f"DRIVER={{{DRIVER}}};"
        f"SERVER={SERVER};"
        f"DATABASE={DATABASE};"
        "Trusted_Connection=yes;"
        "TrustServerCertificate=yes;"
    )
    return pyodbc.connect(conn_str, autocommit=autocommit, timeout=15)


def _serialize(value):
    if isinstance(value, Decimal):
        return float(value)
    if isinstance(value, (datetime.datetime, datetime.date)):
        return value.isoformat()
    return value


def fetch_all(cursor) -> list[dict]:
    if cursor.description is None:
        return []
    cols = [col[0] for col in cursor.description]
    return [
        {col: _serialize(val) for col, val in zip(cols, row)}
        for row in cursor.fetchall()
    ]


def fetch_one(cursor) -> dict | None:
    rows = fetch_all(cursor)
    return rows[0] if rows else None