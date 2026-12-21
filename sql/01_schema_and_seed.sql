-- ============================================================
-- Step 1: Hotel Management & Booking System (HotelDBMS)
-- Schema (3NF), Constraints, Indexes, and Seed Data
-- ============================================================

USE master;
GO

IF DB_ID('HotelDBMS') IS NULL
BEGIN
    CREATE DATABASE HotelDBMS;
END
GO

USE HotelDBMS;
GO

-- 1. RoomTypes (Separated from Rooms to satisfy 3NF)
CREATE TABLE RoomTypes (
    type_id       INT IDENTITY(1,1) PRIMARY KEY,
    type_name     NVARCHAR(50)  NOT NULL UNIQUE,
    base_price    DECIMAL(10,2) NOT NULL CONSTRAINT CHK_RoomTypes_Price CHECK (base_price > 0),
    max_occupancy INT           NOT NULL CONSTRAINT CHK_RoomTypes_Occupancy CHECK (max_occupancy BETWEEN 1 AND 10),
    description   NVARCHAR(255) NULL
);
GO

-- 2. Rooms
CREATE TABLE Rooms (
    room_id      INT IDENTITY(1,1) PRIMARY KEY,
    room_number  VARCHAR(10) NOT NULL UNIQUE,
    floor_number INT         NOT NULL CONSTRAINT CHK_Rooms_Floor CHECK (floor_number >= 0),
    type_id      INT         NOT NULL CONSTRAINT FK_Rooms_RoomTypes FOREIGN KEY REFERENCES RoomTypes(type_id),
    status       VARCHAR(20) NOT NULL CONSTRAINT DF_Rooms_Status DEFAULT 'Available'
                             CONSTRAINT CHK_Rooms_Status CHECK (status IN ('Available', 'Occupied', 'Maintenance'))
);
GO

-- 3. Guests
CREATE TABLE Guests (
    guest_id    INT IDENTITY(1,1) PRIMARY KEY,
    full_name   NVARCHAR(100) NOT NULL,
    national_id VARCHAR(30)   NOT NULL UNIQUE,
    phone       VARCHAR(20)   NOT NULL,
    email       VARCHAR(100)  NULL,
    nationality NVARCHAR(50)  NOT NULL CONSTRAINT DF_Guests_Nationality DEFAULT N'Egyptian',
    created_at  DATETIME2     NOT NULL CONSTRAINT DF_Guests_CreatedAt DEFAULT SYSDATETIME()
);
GO

-- Filtered Unique Index so multiple NULL emails are allowed while non-NULL emails stay unique
CREATE UNIQUE INDEX UX_Guests_Email
    ON Guests(email)
    WHERE email IS NOT NULL;
GO

-- 4. Bookings
CREATE TABLE Bookings (
    booking_id     INT IDENTITY(1,1) PRIMARY KEY,
    guest_id       INT           NOT NULL CONSTRAINT FK_Bookings_Guests FOREIGN KEY REFERENCES Guests(guest_id),
    room_id        INT           NOT NULL CONSTRAINT FK_Bookings_Rooms  FOREIGN KEY REFERENCES Rooms(room_id),
    check_in_date  DATE          NOT NULL,
    check_out_date DATE          NOT NULL,
    status         VARCHAR(20)   NOT NULL CONSTRAINT DF_Bookings_Status DEFAULT 'Confirmed'
                                 CONSTRAINT CHK_Bookings_Status CHECK (status IN ('Pending', 'Confirmed', 'CheckedIn', 'CheckedOut', 'Cancelled')),
    total_amount   DECIMAL(10,2) NOT NULL CONSTRAINT DF_Bookings_Total DEFAULT 0
                                 CONSTRAINT CHK_Bookings_Total CHECK (total_amount >= 0),
    created_at     DATETIME2     NOT NULL CONSTRAINT DF_Bookings_CreatedAt DEFAULT SYSDATETIME(),
    CONSTRAINT CHK_Bookings_Dates CHECK (check_out_date > check_in_date)
);
GO

-- 5. Payments
CREATE TABLE Payments (
    payment_id     INT IDENTITY(1,1) PRIMARY KEY,
    booking_id     INT           NOT NULL CONSTRAINT FK_Payments_Bookings FOREIGN KEY REFERENCES Bookings(booking_id),
    amount         DECIMAL(10,2) NOT NULL CONSTRAINT CHK_Payments_Amount CHECK (amount > 0),
    payment_method VARCHAR(20)   NOT NULL CONSTRAINT CHK_Payments_Method CHECK (payment_method IN ('Cash', 'Card', 'BankTransfer', 'Wallet')),
    payment_status VARCHAR(20)   NOT NULL CONSTRAINT DF_Payments_Status DEFAULT 'Paid'
                                 CONSTRAINT CHK_Payments_Status CHECK (payment_status IN ('Pending', 'Paid', 'Refunded')),
    paid_at        DATETIME2     NOT NULL CONSTRAINT DF_Payments_PaidAt DEFAULT SYSDATETIME()
);
GO

-- 6. Services (Extra hotel services)
CREATE TABLE Services (
    service_id   INT IDENTITY(1,1) PRIMARY KEY,
    service_name NVARCHAR(80)  NOT NULL UNIQUE,
    unit_price   DECIMAL(10,2) NOT NULL CONSTRAINT CHK_Services_Price CHECK (unit_price > 0)
);
GO

-- 7. BookingServices (Bridge table resolving M:N between Bookings and Services)
CREATE TABLE BookingServices (
    booking_service_id INT IDENTITY(1,1) PRIMARY KEY,
    booking_id         INT           NOT NULL CONSTRAINT FK_BookingServices_Bookings FOREIGN KEY REFERENCES Bookings(booking_id),
    service_id         INT           NOT NULL CONSTRAINT FK_BookingServices_Services FOREIGN KEY REFERENCES Services(service_id),
    quantity           INT           NOT NULL CONSTRAINT DF_BookingServices_Qty DEFAULT 1
                                     CONSTRAINT CHK_BookingServices_Qty CHECK (quantity > 0),
    unit_price_at_time DECIMAL(10,2) NOT NULL CONSTRAINT CHK_BookingServices_Price CHECK (unit_price_at_time > 0),
    requested_at       DATETIME2     NOT NULL CONSTRAINT DF_BookingServices_ReqAt DEFAULT SYSDATETIME()
);
GO

-- 8. AuditLog (Tracks Trigger events, status changes, and Deadlock retries)
CREATE TABLE AuditLog (
    log_id     INT IDENTITY(1,1) PRIMARY KEY,
    event_type VARCHAR(50)   NOT NULL,
    table_name VARCHAR(50)   NOT NULL,
    record_id  INT           NULL,
    details    NVARCHAR(500) NOT NULL,
    created_at DATETIME2     NOT NULL CONSTRAINT DF_AuditLog_CreatedAt DEFAULT SYSDATETIME()
);
GO

-- ============================================================
-- Performance Indexes for Frequent Queries
-- ============================================================
CREATE NONCLUSTERED INDEX IX_Bookings_Room_Dates
    ON Bookings(room_id, check_in_date, check_out_date)
    INCLUDE (status);

CREATE NONCLUSTERED INDEX IX_Bookings_Guest
    ON Bookings(guest_id);

CREATE NONCLUSTERED INDEX IX_Payments_Booking
    ON Payments(booking_id);

CREATE NONCLUSTERED INDEX IX_Rooms_Status_Type
    ON Rooms(status, type_id);
GO

-- ============================================================
-- Seed Data
-- ============================================================
INSERT INTO RoomTypes (type_name, base_price, max_occupancy, description) VALUES
(N'Standard Single', 1200.00, 1, N'Cozy room with one single bed and city view'),
(N'Standard Double', 1800.00, 2, N'Comfortable room with queen bed and workspace'),
(N'Deluxe Sea View', 2800.00, 3, N'Spacious balcony room overlooking the sea'),
(N'Royal Suite',     4500.00, 4, N'Luxury suite with living area and private terrace');
GO

INSERT INTO Rooms (room_number, floor_number, type_id, status) VALUES
('101', 1, 1, 'Available'),
('102', 1, 2, 'Available'),
('103', 1, 2, 'Available'),
('201', 2, 3, 'Occupied'),
('202', 2, 3, 'Available'),
('203', 2, 1, 'Available'),
('301', 3, 4, 'Available'),
('302', 3, 4, 'Maintenance');
GO

INSERT INTO Guests (full_name, national_id, phone, email, nationality) VALUES
(N'Ahmed Hassan',    '29901011601234', '01012345678', 'ahmed.hassan@example.com',  N'Egyptian'),
(N'Sara Mahmoud',    '30105121605678', '01123456789', 'sara.mahmoud@example.com',  N'Egyptian'),
(N'Omar El-Sayed',   '29809201609012', '01234567890', 'omar.elsayed@example.com',  N'Egyptian'),
(N'Laila Mansour',   '30211031603456', '01545678901', 'laila.mansour@example.com', N'Egyptian'),
(N'David Miller',    'P84920173',      '+4477009001', 'david.miller@example.com',  N'British');
GO

INSERT INTO Services (service_name, unit_price) VALUES
(N'Breakfast Buffet',   250.00),
(N'Room Service Meal',  400.00),
(N'Laundry Service',    180.00),
(N'Spa Session',        950.00),
(N'Airport Transfer',   600.00);
GO

INSERT INTO Bookings (guest_id, room_id, check_in_date, check_out_date, status, total_amount) VALUES
(1, 1, '2026-12-10', '2026-12-13', 'CheckedOut', 3600.00),
(2, 4, '2026-12-20', '2026-12-24', 'CheckedIn',  11200.00),
(3, 2, '2026-12-26', '2026-12-29', 'Confirmed',  5400.00),
(5, 7, '2026-12-15', '2026-12-17', 'Cancelled',  9000.00);
GO

INSERT INTO Payments (booking_id, amount, payment_method, payment_status) VALUES
(1, 3600.00, 'Card',         'Paid'),
(2, 5000.00, 'BankTransfer', 'Paid'),
(3, 5400.00, 'Wallet',       'Paid');
GO

INSERT INTO BookingServices (booking_id, service_id, quantity, unit_price_at_time) VALUES
(1, 1, 3, 250.00),
(2, 2, 2, 400.00),
(2, 4, 1, 950.00);
GO

INSERT INTO AuditLog (event_type, table_name, record_id, details) VALUES
('SYSTEM_INIT', 'HotelDBMS', NULL, N'Database schema and seed data initialized successfully.');
GO

-- ============================================================
-- Verification Query
-- ============================================================
SELECT 'RoomTypes'       AS TableName, COUNT(*) AS [RowCount] FROM RoomTypes
UNION ALL SELECT 'Rooms',           COUNT(*) FROM Rooms
UNION ALL SELECT 'Guests',          COUNT(*) FROM Guests
UNION ALL SELECT 'Bookings',        COUNT(*) FROM Bookings
UNION ALL SELECT 'Payments',        COUNT(*) FROM Payments
UNION ALL SELECT 'Services',        COUNT(*) FROM Services
UNION ALL SELECT 'BookingServices', COUNT(*) FROM BookingServices
UNION ALL SELECT 'AuditLog',        COUNT(*) FROM AuditLog;
GO