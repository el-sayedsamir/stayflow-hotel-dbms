-- ============================================================
-- Update A: Enhanced AuditLog, sp_RecordPayment, Deadlock Retry,
-- and Analytics Views for Real SQL Server Charts
-- ============================================================

USE HotelDBMS;
GO

-- ============================================================
-- 1. Analytics Views for Dashboard Charts
-- ============================================================

CREATE OR ALTER VIEW vw_BookingStatusDistribution AS
SELECT
    status,
    COUNT(*) AS booking_count,
    ISNULL(SUM(total_amount), 0) AS total_value
FROM Bookings
GROUP BY status;
GO

CREATE OR ALTER VIEW vw_OccupancyByRoomType AS
SELECT
    rt.type_name,
    COUNT(r.room_id) AS total_rooms,
    SUM(CASE WHEN r.status = 'Occupied'    THEN 1 ELSE 0 END) AS occupied_rooms,
    SUM(CASE WHEN r.status = 'Available'   THEN 1 ELSE 0 END) AS available_rooms,
    SUM(CASE WHEN r.status = 'Maintenance' THEN 1 ELSE 0 END) AS maintenance_rooms
FROM RoomTypes rt
LEFT JOIN Rooms r ON r.type_id = rt.type_id
GROUP BY rt.type_name;
GO

CREATE OR ALTER VIEW vw_RevenueByMethod AS
SELECT
    payment_method,
    COUNT(*) AS tx_count,
    ISNULL(SUM(amount), 0) AS total_revenue
FROM Payments
WHERE payment_status = 'Paid'
GROUP BY payment_method;
GO

-- ============================================================
-- 2. Enhanced Triggers (Precise AuditLog Events)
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

    -- Log exact lifecycle event (rolled back automatically if outer transaction fails)
    INSERT INTO AuditLog (event_type, table_name, record_id, details)
    SELECT
        CASE i.status
            WHEN 'CheckedIn'  THEN 'BOOKING_CHECKED_IN'
            WHEN 'CheckedOut' THEN 'BOOKING_CHECKED_OUT'
            WHEN 'Cancelled'  THEN 'BOOKING_CANCELLED'
            ELSE 'BOOKING_STATUS_CHANGE'
        END,
        'Bookings',
        i.booking_id,
        CONCAT(N'Booking #', i.booking_id, N' transitioned from ', d.status, N' to ', i.status, N' (Room ID: ', i.room_id, N')')
    FROM inserted i
    INNER JOIN deleted d ON i.booking_id = d.booking_id
    WHERE i.status <> d.status;
END;
GO

CREATE OR ALTER TRIGGER trg_Guests_AfterInsert
ON Guests
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO AuditLog (event_type, table_name, record_id, details)
    SELECT
        'GUEST_REGISTERED',
        'Guests',
        i.guest_id,
        CONCAT(N'Registered guest ', i.full_name, N' (ID: ', i.national_id, N')')
    FROM inserted i;
END;
GO

-- ============================================================
-- 3. sp_RecordPayment (DB-Level Balance & Negative Validation)
-- ============================================================

CREATE OR ALTER PROCEDURE sp_RecordPayment
    @booking_id     INT,
    @amount         DECIMAL(10,2),
    @payment_method VARCHAR(20) = 'Card'
AS
BEGIN
    SET NOCOUNT ON;

    IF @amount <= 0
        THROW 50007, 'Payment amount must be greater than zero.', 1;

    BEGIN TRY
        SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
        BEGIN TRANSACTION;

        DECLARE @room_total  DECIMAL(10,2);
        DECLARE @svc_total   DECIMAL(10,2);
        DECLARE @paid_total  DECIMAL(10,2);
        DECLARE @balance_due DECIMAL(10,2);
        DECLARE @status      VARCHAR(20);
        DECLARE @new_pay_id  INT;

        SELECT @room_total = total_amount, @status = status
        FROM Bookings WITH (UPDLOCK, HOLDLOCK)
        WHERE booking_id = @booking_id;

        IF @status IS NULL
            THROW 50005, 'Booking not found.', 1;

        IF @status = 'Cancelled'
            THROW 50008, 'Cannot record payment for a cancelled booking.', 1;

        SELECT @svc_total = ISNULL(SUM(quantity * unit_price_at_time), 0)
        FROM BookingServices
        WHERE booking_id = @booking_id;

        SELECT @paid_total = ISNULL(SUM(amount), 0)
        FROM Payments
        WHERE booking_id = @booking_id AND payment_status = 'Paid';

        SET @balance_due = (@room_total + @svc_total) - @paid_total;

        IF @balance_due <= 0
            THROW 50009, 'This booking is already fully paid.', 1;

        IF @amount > @balance_due
            THROW 50010, 'Payment amount exceeds the remaining balance due.', 1;

        INSERT INTO Payments (booking_id, amount, payment_method, payment_status)
        VALUES (@booking_id, @amount, @payment_method, 'Paid');

        SET @new_pay_id = SCOPE_IDENTITY();

        INSERT INTO AuditLog (event_type, table_name, record_id, details)
        VALUES (
            'PAYMENT_RECORDED',
            'Payments',
            @new_pay_id,
            CONCAT(N'Recorded ', @amount, N' EGP via ', @payment_method, N' for Booking #', @booking_id)
        );

        COMMIT TRANSACTION;

        SELECT
            @new_pay_id              AS payment_id,
            @booking_id              AS booking_id,
            @amount                  AS amount,
            @payment_method          AS payment_method,
            (@balance_due - @amount) AS remaining_balance;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- ============================================================
-- 4. Updated sp_DeadlockWorker (Deadlock 1205 + Safe Auto-Retry)
-- ============================================================

CREATE OR ALTER PROCEDURE sp_DeadlockWorker
    @worker_name    VARCHAR(40),
    @first_room_id  INT,
    @second_room_id INT,
    @delay_sec      INT = 2,
    @max_retries    INT = 3
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

    DECLARE @delay_str        CHAR(8) = '00:00:' + RIGHT('00' + CAST(@delay_sec AS VARCHAR(2)), 2);
    DECLARE @attempt          INT = 1;
    DECLARE @deadlock_hit     BIT = 0;
    DECLARE @captured_err     INT = 0;
    DECLARE @captured_msg     NVARCHAR(400) = N'Transaction acquired both locks and committed on first attempt.';

    WHILE @attempt <= @max_retries
    BEGIN
        BEGIN TRY
            BEGIN TRANSACTION;

            -- Step A: Acquire Exclusive (X) lock on first room
            UPDATE Rooms
            SET floor_number = floor_number
            WHERE room_id = @first_room_id;

            -- Hold lock on attempt 1 to reliably trigger opposite-order deadlock
            IF @attempt = 1
                WAITFOR DELAY @delay_str;

            -- Step B: Acquire Exclusive (X) lock on second room
            UPDATE Rooms
            SET floor_number = floor_number
            WHERE room_id = @second_room_id;

            COMMIT TRANSACTION;

            SELECT
                @worker_name  AS worker,
                @deadlock_hit AS deadlock_detected,
                @captured_err AS error_number,
                @attempt      AS attempts_used,
                CASE WHEN @deadlock_hit = 1 THEN 'COMMITTED_AFTER_RETRY' ELSE 'COMMITTED' END AS outcome,
                CASE WHEN @deadlock_hit = 1
                     THEN CONCAT(N'Recovered from Error 1205 and committed safely on attempt ', @attempt, N'.')
                     ELSE @captured_msg
                END AS message;
            RETURN;
        END TRY
        BEGIN CATCH
            DECLARE @err_num INT = ERROR_NUMBER();
            DECLARE @err_msg NVARCHAR(400) = ERROR_MESSAGE();

            IF @@TRANCOUNT > 0
                ROLLBACK TRANSACTION;

            IF @err_num = 1205 AND @attempt < @max_retries
            BEGIN
                SET @deadlock_hit = 1;
                SET @captured_err = 1205;
                SET @captured_msg = @err_msg;

                -- Persisted outside rolled-back transaction
                INSERT INTO AuditLog (event_type, table_name, record_id, details)
                VALUES (
                    'DEADLOCK_DETECTED',
                    'Rooms',
                    @second_room_id,
                    CONCAT(@worker_name, N' hit Error 1205 on attempt ', @attempt, N'; rolled back and retrying.')
                );

                SET @attempt += 1;
                WAITFOR DELAY '00:00:00.300';
            END
            ELSE
            BEGIN
                SELECT
                    @worker_name  AS worker,
                    @deadlock_hit AS deadlock_detected,
                    @err_num      AS error_number,
                    @attempt      AS attempts_used,
                    'FAILED'      AS outcome,
                    @err_msg      AS message;
                RETURN;
            END
        END CATCH
    END
END;
GO

-- ============================================================
-- Verification: Expect 6 Views, 3 Triggers, 6 Procedures
-- ============================================================
SELECT 'VIEW' AS ObjectType, COUNT(*) AS TotalCount FROM sys.views
UNION ALL
SELECT 'TRIGGER', COUNT(*) FROM sys.triggers WHERE parent_class = 1
UNION ALL
SELECT 'PROCEDURE', COUNT(*) FROM sys.procedures;
GO