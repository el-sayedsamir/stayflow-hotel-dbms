-- ============================================================
-- Step 2: Advanced DBMS Logic (Views, Triggers, Stored Procs)
-- Transactions (ACID), Isolation Levels, and Deadlock Handling
-- ============================================================

USE HotelDBMS;
GO

-- ============================================================
-- 1. VIEWS (Reporting & Dashboard)
-- ============================================================

CREATE OR ALTER VIEW vw_DashboardKPIs AS
SELECT
    COUNT(*) AS total_rooms,
    SUM(CASE WHEN status = 'Available'   THEN 1 ELSE 0 END) AS available_rooms,
    SUM(CASE WHEN status = 'Occupied'    THEN 1 ELSE 0 END) AS occupied_rooms,
    SUM(CASE WHEN status = 'Maintenance' THEN 1 ELSE 0 END) AS maintenance_rooms,
    CAST(
        CASE WHEN COUNT(*) = 0 THEN 0
             ELSE (SUM(CASE WHEN status = 'Occupied' THEN 1.0 ELSE 0.0 END) / COUNT(*)) * 100
        END AS DECIMAL(5,2)
    ) AS occupancy_rate_pct,
    (SELECT COUNT(*) FROM Bookings WHERE status IN ('Confirmed', 'CheckedIn')) AS active_bookings,
    ISNULL((SELECT SUM(amount) FROM Payments WHERE payment_status = 'Paid'), 0) AS total_revenue
FROM Rooms;
GO

CREATE OR ALTER VIEW vw_RoomCatalog AS
SELECT
    r.room_id,
    r.room_number,
    r.floor_number,
    r.status,
    rt.type_id,
    rt.type_name,
    rt.base_price,
    rt.max_occupancy,
    rt.description
FROM Rooms r
INNER JOIN RoomTypes rt ON r.type_id = rt.type_id;
GO

CREATE OR ALTER VIEW vw_BookingSummary AS
SELECT
    b.booking_id,
    b.guest_id,
    g.full_name       AS guest_name,
    g.national_id,
    g.phone,
    b.room_id,
    r.room_number,
    rt.type_name      AS room_type,
    b.check_in_date,
    b.check_out_date,
    DATEDIFF(DAY, b.check_in_date, b.check_out_date) AS nights,
    b.status,
    b.total_amount    AS room_total,
    ISNULL(svc.services_total, 0) AS services_total,
    b.total_amount + ISNULL(svc.services_total, 0) AS grand_total,
    ISNULL(pay.paid_amount, 0) AS paid_amount,
    (b.total_amount + ISNULL(svc.services_total, 0)) - ISNULL(pay.paid_amount, 0) AS balance_due,
    b.created_at
FROM Bookings b
INNER JOIN Guests g     ON b.guest_id = g.guest_id
INNER JOIN Rooms r      ON b.room_id  = r.room_id
INNER JOIN RoomTypes rt ON r.type_id  = rt.type_id
LEFT JOIN (
    SELECT booking_id, SUM(quantity * unit_price_at_time) AS services_total
    FROM BookingServices
    GROUP BY booking_id
) svc ON b.booking_id = svc.booking_id
LEFT JOIN (
    SELECT booking_id, SUM(amount) AS paid_amount
    FROM Payments
    WHERE payment_status = 'Paid'
    GROUP BY booking_id
) pay ON b.booking_id = pay.booking_id;
GO

-- ============================================================
-- 2. TRIGGERS (Automation & Audit Trail)
-- ============================================================

CREATE OR ALTER TRIGGER trg_Bookings_AfterUpdate
ON Bookings
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT UPDATE(status) RETURN;

    -- Sync room status to Occupied on Check-in
    UPDATE r
    SET r.status = 'Occupied'
    FROM Rooms r
    INNER JOIN inserted i ON r.room_id = i.room_id
    INNER JOIN deleted  d ON i.booking_id = d.booking_id
    WHERE i.status = 'CheckedIn'
      AND d.status <> 'CheckedIn'
      AND r.status <> 'Maintenance';

    -- Sync room status back to Available on Check-out or Cancellation
    UPDATE r
    SET r.status = 'Available'
    FROM Rooms r
    INNER JOIN inserted i ON r.room_id = i.room_id
    INNER JOIN deleted  d ON i.booking_id = d.booking_id
    WHERE i.status IN ('CheckedOut', 'Cancelled')
      AND d.status NOT IN ('CheckedOut', 'Cancelled')
      AND r.status <> 'Maintenance';

    -- Write audit trail for every status transition
    INSERT INTO AuditLog (event_type, table_name, record_id, details)
    SELECT
        'BOOKING_STATUS_CHANGE',
        'Bookings',
        i.booking_id,
        CONCAT(N'Status changed from ', d.status, N' to ', i.status, N' (Room ID: ', i.room_id, N')')
    FROM inserted i
    INNER JOIN deleted d ON i.booking_id = d.booking_id
    WHERE i.status <> d.status;
END;
GO

CREATE OR ALTER TRIGGER trg_BookingServices_AfterInsert
ON BookingServices
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO AuditLog (event_type, table_name, record_id, details)
    SELECT
        'SERVICE_ADDED',
        'BookingServices',
        i.booking_id,
        CONCAT(N'Added service ID ', i.service_id, N' x', i.quantity, N' @ ', i.unit_price_at_time, N' EGP')
    FROM inserted i;
END;
GO

-- ============================================================
-- 3. STORED PROCEDURES (ACID, Isolation Levels, Deadlock Retry)
-- ============================================================

-- 3.1 Search available rooms for a given date range
CREATE OR ALTER PROCEDURE sp_GetAvailableRooms
    @check_in  DATE,
    @check_out DATE
AS
BEGIN
    SET NOCOUNT ON;

    IF @check_out <= @check_in
    BEGIN
        THROW 50001, 'Check-out date must be after check-in date.', 1;
    END

    SELECT
        r.room_id,
        r.room_number,
        r.floor_number,
        r.status,
        rt.type_name,
        rt.base_price,
        rt.max_occupancy,
        DATEDIFF(DAY, @check_in, @check_out) * rt.base_price AS estimated_total
    FROM Rooms r
    INNER JOIN RoomTypes rt ON r.type_id = rt.type_id
    WHERE r.status <> 'Maintenance'
      AND NOT EXISTS (
          SELECT 1
          FROM Bookings b
          WHERE b.room_id = r.room_id
            AND b.status IN ('Pending', 'Confirmed', 'CheckedIn')
            AND b.check_in_date  < @check_out
            AND b.check_out_date > @check_in
      )
    ORDER BY r.room_number;
END;
GO

-- 3.2 Atomic booking creation with SERIALIZABLE isolation + Deadlock Retry (Error 1205)
CREATE OR ALTER PROCEDURE sp_CreateBooking
    @guest_id        INT,
    @room_id         INT,
    @check_in        DATE,
    @check_out       DATE,
    @initial_payment DECIMAL(10,2) = 0,
    @payment_method  VARCHAR(20)   = 'Card'
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    IF @check_out <= @check_in
        THROW 50001, 'Check-out date must be after check-in date.', 1;

    DECLARE @attempt INT = 1;
    DECLARE @max_retries INT = 3;
    DECLARE @new_booking_id INT;
    DECLARE @total_amount DECIMAL(10,2);

    WHILE @attempt <= @max_retries
    BEGIN
        BEGIN TRY
            SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
            BEGIN TRANSACTION;

            -- Verify room exists and is not under maintenance (UPDLOCK prevents concurrent race)
            DECLARE @base_price DECIMAL(10,2);
            DECLARE @room_status VARCHAR(20);

            SELECT @base_price = rt.base_price, @room_status = r.status
            FROM Rooms r WITH (UPDLOCK, HOLDLOCK)
            INNER JOIN RoomTypes rt ON r.type_id = rt.type_id
            WHERE r.room_id = @room_id;

            IF @base_price IS NULL
                THROW 50002, 'Room not found.', 1;

            IF @room_status = 'Maintenance'
                THROW 50003, 'Room is currently under maintenance.', 1;

            -- Prevent overlapping bookings under SERIALIZABLE range lock
            IF EXISTS (
                SELECT 1
                FROM Bookings WITH (UPDLOCK, HOLDLOCK)
                WHERE room_id = @room_id
                  AND status IN ('Pending', 'Confirmed', 'CheckedIn')
                  AND check_in_date  < @check_out
                  AND check_out_date > @check_in
            )
                THROW 50004, 'Room is already booked for the selected dates.', 1;

            SET @total_amount = DATEDIFF(DAY, @check_in, @check_out) * @base_price;

            INSERT INTO Bookings (guest_id, room_id, check_in_date, check_out_date, status, total_amount)
            VALUES (@guest_id, @room_id, @check_in, @check_out, 'Confirmed', @total_amount);

            SET @new_booking_id = SCOPE_IDENTITY();

            IF @initial_payment > 0
            BEGIN
                INSERT INTO Payments (booking_id, amount, payment_method, payment_status)
                VALUES (@new_booking_id, @initial_payment, @payment_method, 'Paid');
            END

            INSERT INTO AuditLog (event_type, table_name, record_id, details)
            VALUES (
                'BOOKING_CREATED',
                'Bookings',
                @new_booking_id,
                CONCAT(N'Created booking under SERIALIZABLE isolation (Attempts: ', @attempt, N', Total: ', @total_amount, N' EGP)')
            );

            COMMIT TRANSACTION;

            SELECT @new_booking_id AS booking_id, @total_amount AS total_amount, @attempt AS attempts_used;
            RETURN;
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0
                ROLLBACK TRANSACTION;

            -- Error 1205 = Deadlock Victim -> log and retry
            IF ERROR_NUMBER() = 1205 AND @attempt < @max_retries
            BEGIN
                INSERT INTO AuditLog (event_type, table_name, record_id, details)
                VALUES (
                    'DEADLOCK_RETRY',
                    'Bookings',
                    @room_id,
                    CONCAT(N'Deadlock (Error 1205) caught on attempt ', @attempt, N'; retrying transaction...')
                );
                SET @attempt += 1;
                WAITFOR DELAY '00:00:00.200';
            END
            ELSE
            BEGIN
                THROW;
            END
        END CATCH
    END
END;
GO

-- 3.3 Update booking status (Check-in / Check-out / Cancel)
CREATE OR ALTER PROCEDURE sp_UpdateBookingStatus
    @booking_id INT,
    @new_status VARCHAR(20)
AS
BEGIN
    SET NOCOUNT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

    BEGIN TRY
        BEGIN TRANSACTION;

        IF NOT EXISTS (SELECT 1 FROM Bookings WHERE booking_id = @booking_id)
            THROW 50005, 'Booking not found.', 1;

        UPDATE Bookings
        SET status = @new_status
        WHERE booking_id = @booking_id;

        COMMIT TRANSACTION;

        SELECT booking_id, status FROM Bookings WHERE booking_id = @booking_id;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- 3.4 Add extra service to a booking atomically
CREATE OR ALTER PROCEDURE sp_AddBookingService
    @booking_id INT,
    @service_id INT,
    @quantity   INT = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @price DECIMAL(10,2);
        SELECT @price = unit_price FROM Services WHERE service_id = @service_id;

        IF @price IS NULL
            THROW 50006, 'Service not found.', 1;

        INSERT INTO BookingServices (booking_id, service_id, quantity, unit_price_at_time)
        VALUES (@booking_id, @service_id, @quantity, @price);

        COMMIT TRANSACTION;

        SELECT * FROM vw_BookingSummary WHERE booking_id = @booking_id;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- 3.5 Controlled Deadlock Simulation Worker (for DBMS Concurrency Lab)
CREATE OR ALTER PROCEDURE sp_DeadlockWorker
    @worker_name    VARCHAR(30),
    @first_room_id  INT,
    @second_room_id INT,
    @delay_sec      INT = 2
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

    DECLARE @delay_str CHAR(8) = '00:00:' + RIGHT('00' + CAST(@delay_sec AS VARCHAR(2)), 2);

    BEGIN TRY
        BEGIN TRANSACTION;

        -- Step A: Acquire Exclusive (X) lock on first room
        UPDATE Rooms
        SET floor_number = floor_number
        WHERE room_id = @first_room_id;

        -- Hold lock long enough for the second concurrent session to lock the other room
        WAITFOR DELAY @delay_str;

        -- Step B: Request Exclusive (X) lock on second room -> triggers SQL Server Deadlock (1205)
        UPDATE Rooms
        SET floor_number = floor_number
        WHERE room_id = @second_room_id;

        COMMIT TRANSACTION;

        SELECT
            @worker_name AS worker,
            'COMMITTED'  AS outcome,
            0            AS error_number,
            N'Transaction acquired both locks and committed successfully.' AS message;
    END TRY
    BEGIN CATCH
        DECLARE @err_num INT = ERROR_NUMBER();
        DECLARE @err_msg NVARCHAR(400) = ERROR_MESSAGE();

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        IF @err_num = 1205
        BEGIN
            INSERT INTO AuditLog (event_type, table_name, record_id, details)
            VALUES (
                'DEADLOCK_DETECTED',
                'Rooms',
                @second_room_id,
                CONCAT(@worker_name, N' was chosen as Deadlock Victim (Error 1205) while locking Room ', @first_room_id, N' -> ', @second_room_id)
            );
        END

        SELECT
            @worker_name AS worker,
            CASE WHEN @err_num = 1205 THEN 'DEADLOCK_VICTIM' ELSE 'ERROR' END AS outcome,
            @err_num     AS error_number,
            @err_msg     AS message;
    END CATCH
END;
GO

-- ============================================================
-- Verification Query: List all created Views, Triggers & Procs
-- ============================================================
SELECT 'VIEW' AS ObjectType, name AS ObjectName FROM sys.views
UNION ALL
SELECT 'TRIGGER', name FROM sys.triggers WHERE parent_class = 1
UNION ALL
SELECT 'PROCEDURE', name FROM sys.procedures
ORDER BY ObjectType, ObjectName;
GO