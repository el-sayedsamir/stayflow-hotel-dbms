-- Full Backup
BACKUP DATABASE HotelDBMS
TO DISK = N'D:\HotelDBMS.bak'
WITH FORMAT, INIT, NAME = N'HotelDBMS-Full-Backup';
GO

-- Verify Backup Integrity (without overwriting live DB)
RESTORE VERIFYONLY FROM DISK = N'D:\HotelDBMS.bak';
GO