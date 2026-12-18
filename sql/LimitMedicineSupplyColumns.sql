-- ============================================================================
-- Farmacia Solidaria Cristiana — Parche: límites de caracteres Medicine/Supply
-- ============================================================================
-- Acompaña a la migración EF 20261218150548_LimitMedicineSupplyColumns
-- (los atributos [StringLength] de los modelos que nunca llegaron a la BD).
--
-- SEGURO por diseño: primero verifica que NINGÚN valor existente supere los
-- límites del modelo. Si algo no cabe, NO altera nada y lo avisa con PRINT
-- (en ese caso no continúes y avisa al desarrollador).
-- Si todo cabe: estrecha las 7 columnas y registra la migración en
-- __EFMigrationsHistory (idempotente; se puede re-ejecutar sin daño).
-- ============================================================================

DECLARE @Problem nvarchar(MAX) = N'';

IF EXISTS (SELECT 1 FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'Supplies')
BEGIN
    IF (SELECT MAX(LEN([Unit])) FROM Supplies) > 50 SET @Problem += N'Supplies.Unit; ';
    IF (SELECT MAX(LEN([Name])) FROM Supplies) > 200 SET @Problem += N'Supplies.Name; ';
    IF (SELECT MAX(LEN(ISNULL([Description], N''))) FROM Supplies) > 1000 SET @Problem += N'Supplies.Description; ';
END;

IF EXISTS (SELECT 1 FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'Medicines')
BEGIN
    IF (SELECT MAX(LEN([Unit])) FROM Medicines) > 50 SET @Problem += N'Medicines.Unit; ';
    IF (SELECT MAX(LEN(ISNULL([NationalCode], N''))) FROM Medicines) > 50 SET @Problem += N'Medicines.NationalCode; ';
    IF (SELECT MAX(LEN([Name])) FROM Medicines) > 200 SET @Problem += N'Medicines.Name; ';
    IF (SELECT MAX(LEN(ISNULL([Description], N''))) FROM Medicines) > 1000 SET @Problem += N'Medicines.Description; ';
END;

IF @Problem <> N''
BEGIN
    PRINT N'NO SE ALTERÓ NADA. Estas columnas tienen valores más largos que el límite del modelo: ' + @Problem;
    PRINT N'No registres la migración 20261218150548 en __EFMigrationsHistory y avisa al desarrollador.';
END
ELSE
BEGIN
    ALTER TABLE [Supplies] ALTER COLUMN [Unit] nvarchar(50) NOT NULL;
    ALTER TABLE [Supplies] ALTER COLUMN [Name] nvarchar(200) NOT NULL;
    ALTER TABLE [Supplies] ALTER COLUMN [Description] nvarchar(1000) NULL;

    ALTER TABLE [Medicines] ALTER COLUMN [Unit] nvarchar(50) NOT NULL;
    ALTER TABLE [Medicines] ALTER COLUMN [NationalCode] nvarchar(50) NULL;
    ALTER TABLE [Medicines] ALTER COLUMN [Name] nvarchar(200) NOT NULL;
    ALTER TABLE [Medicines] ALTER COLUMN [Description] nvarchar(1000) NULL;

    IF OBJECT_ID('__EFMigrationsHistory') IS NOT NULL
    BEGIN
        INSERT INTO __EFMigrationsHistory (MigrationId, ProductVersion)
        SELECT N'20261218150548_LimitMedicineSupplyColumns', N'10.0.7'
        WHERE NOT EXISTS (
            SELECT 1 FROM __EFMigrationsHistory h
            WHERE h.MigrationId = N'20261218150548_LimitMedicineSupplyColumns'
        );
    END;

    PRINT N'Columnas de Medicines/Supplies ajustadas a los límites del modelo y migración registrada.';
END;
