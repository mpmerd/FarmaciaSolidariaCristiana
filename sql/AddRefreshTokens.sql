-- ============================================================================
-- Farmacia Solidaria Cristiana — Parche: RefreshTokens + baseline de migraciones
-- ============================================================================
-- Qué hace este script (idempotente, se puede re-ejecutar sin daño):
--   1) Crea la tabla [RefreshTokens] si no existe (refresh tokens de la app móvil).
--   2) Registra en [__EFMigrationsHistory] TODAS las migraciones existentes del
--      proyecto. Como la estructura de la BD ya se mantuvo al día con scripts SQL,
--      esto "sincroniza" el historial de EF: a partir de ahora, las migraciones
--      nuevas se aplicarán automáticamente al arrancar la app
--      (DbInitializer ejecuta MigrateAsync) sin pasos manuales.
--
-- IMPORTANTE: ejecutar este script ANTES de subir el nuevo build (o junto con él).
-- Si solo quieres crear la tabla sin tocar el historial, ejecuta solo la sección 1.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Sección 1: tabla de refresh tokens de la app móvil
-- ----------------------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'RefreshTokens')
BEGIN
    CREATE TABLE [RefreshTokens] (
        [Id]            int IDENTITY(1,1) NOT NULL,
        [UserId]        nvarchar(450) NOT NULL,
        [TokenHash]     nvarchar(64)  NOT NULL,
        [CreatedAtUtc]  datetime2 NOT NULL,
        [ExpiresAtUtc]  datetime2 NOT NULL,
        [RevokedAtUtc]  datetime2 NULL,
        [RevokedByRotation] bit NOT NULL DEFAULT(0),
        CONSTRAINT [PK_RefreshTokens] PRIMARY KEY ([Id]),
        CONSTRAINT [FK_RefreshTokens_AspNetUsers_UserId] FOREIGN KEY ([UserId])
            REFERENCES [AspNetUsers] ([Id]) ON DELETE CASCADE
    );
END;

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_RefreshTokens_TokenHash' AND object_id = OBJECT_ID('RefreshTokens'))
BEGIN
    EXEC('CREATE UNIQUE INDEX [IX_RefreshTokens_TokenHash] ON [RefreshTokens] ([TokenHash])');
END;

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_RefreshTokens_UserId' AND object_id = OBJECT_ID('RefreshTokens'))
BEGIN
    EXEC('CREATE INDEX [IX_RefreshTokens_UserId] ON [RefreshTokens] ([UserId])');
END;

-- ----------------------------------------------------------------------------
-- Sección 2: baseline del historial de migraciones de EF Core
-- ----------------------------------------------------------------------------
IF OBJECT_ID('__EFMigrationsHistory') IS NOT NULL
BEGIN
    INSERT INTO __EFMigrationsHistory (MigrationId, ProductVersion)
    SELECT v.MigrationId, N'10.0.7'
    FROM (VALUES
        (N'20251020155103_InitialCreate'),
        (N'20251021154557_AddPatientAndDocuments'),
        (N'20251021232654_AddSponsorsTable'),
        (N'20251023213325_AddPatientIdentificationRequired'),
        (N'20251023225202_AddDeliveryFieldsEnhancement'),
        (N'20251025212114_AddCreatedAtToDeliveries'),
        (N'20251027160229_AddSuppliesTable'),
        (N'20251027164041_AddSupplyToDeliveries'),
        (N'20251027171452_AddSupplyToDonations'),
        (N'20251031141709_AddTurnosSystem'),
        (N'20251031190210_MakeFechaPreferidaNullable'),
        (N'20251031224145_AddTurnoInsumos'),
        (N'20251103154930_AddFechasBloqueadas'),
        (N'20251104004321_AddTurnoIdToDeliveries'),
        (N'20251113150644_AddNavbarDecorations'),
        (N'20260115043112_AddTurnoDocumentos'),
        (N'20260429000000_AddPatientLoanBlock'),
        (N'20261019161303_AddBroadcastEmailQueue'),
        (N'20261218143052_AddRefreshTokens')
    ) AS v(MigrationId)
    WHERE NOT EXISTS (SELECT 1 FROM __EFMigrationsHistory h WHERE h.MigrationId = v.MigrationId);
END;
