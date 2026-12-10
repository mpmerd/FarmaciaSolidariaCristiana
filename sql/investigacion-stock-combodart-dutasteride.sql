-- ============================================================
-- INVESTIGACIÓN: Stock de Combodart y Dutasteride/Tamsulosina
-- Objetivo: diagnosticar por qué no se pueden llevar a 0 desde la app
--   1) Estado actual de ambos medicamentos (y comprobar si alguno es Insumo)
--   2) Longitudes de campos vs límites del DTO de la API (CAUSA DEL ERROR DE LA APP)
--   3) Turnos Aprobados pendientes de entrega (stock RESERVADO: hay que resolverlos antes de poner 0)
--   4) Turnos Pendientes que aún los solicitan (no reservan stock)
--   5) Balance: donaciones - entregas vs stock actual (cuantifica el error de contabilización)
--   6) Cancelaciones que devolvieron stock (historia de la inflación)
-- Ejecutar en Somee (solo SELECT, es seguro).
-- Patrón de nombres: Combodart y Dutasteride/Tamsulosine pueden estar
-- registrados con variantes; se busca por principio activo.
-- ============================================================

-- ============================================================
-- 1) Estado actual: ¿existen como Medicamentos? ¿Alguno como Insumo?
-- ============================================================
SELECT Id, Name, StockQuantity, Unit, NationalCode
FROM Medicines
WHERE Name LIKE '%Combodart%'
   OR Name LIKE '%Dutasterid%'
   OR Name LIKE '%Tamsulosin%'
ORDER BY Name;

-- ¿Alguno está registrado por error como Insumo?
SELECT Id, Name, StockQuantity, Unit
FROM Supplies
WHERE Name LIKE '%Combodart%'
   OR Name LIKE '%Dutasterid%'
   OR Name LIKE '%Tamsulosin%'
ORDER BY Name;

-- ============================================================
-- 2) LONGITUDES DE CAMPOS vs LÍMITES DEL DTO DE LA API
--    La app (PUT /api/medicines/{id}) rechaza con 400 SIN mensaje si:
--      Name > 200 | Description > 1000 | Unit > 50 | NationalCode > 50
--    La WEB MVC no tiene esos límites: si aquí hay un campo que los
--    excede, la web funciona pero la app falla con el error genérico
--    "Error al actualizar stock". ESTA ES LA CAUSA MÁS PROBABLE.
-- ============================================================
SELECT Id, Name,
       LEN(Name)          AS LenName,          -- límite API: 200
       LEN(COALESCE(Description,'')) AS LenDescription,  -- límite API: 1000
       LEN(Unit)          AS LenUnit,          -- límite API: 50
       LEN(COALESCE(NationalCode,'')) AS LenNationalCode, -- límite API: 50
       CASE WHEN LEN(Name) > 200 THEN '>>> NAME EXCEDE 200 (falla la app)'
            WHEN LEN(COALESCE(Description,'')) > 1000 THEN '>>> DESCRIPTION EXCEDE 1000 (falla la app)'
            WHEN LEN(Unit) > 50 THEN '>>> UNIT EXCEDE 50 (falla la app)'
            WHEN LEN(COALESCE(NationalCode,'')) > 50 THEN '>>> NATIONALCODE EXCEDE 50 (falla la app)'
            ELSE 'OK: dentro de límites' END AS DiagnosticoApp
FROM Medicines
WHERE Name LIKE '%Combodart%'
   OR Name LIKE '%Dutasterid%'
   OR Name LIKE '%Tamsulosin%'
ORDER BY Name;

-- ============================================================
-- 3) Turnos Aprobados pendientes de entrega con estos medicamentos
--    (el stock de esos renglones YA está descontado/reservado)
--    ⚠️ IMPORTANTE: si esta consulta devuelve filas, hay que resolver
--    esos turnos ANTES de poner el stock en 0:
--      - Si se entregan luego: fallará con "Stock insuficiente".
--      - Si se cancelan luego: DEVUELVEN la cantidad al stock
--        (lo volvería a inflar por encima de 0).
-- ============================================================
SELECT t.Id AS TurnoId,
       t.NumeroTurno,
       t.Estado,
       CAST(t.FechaPreferida AS varchar(30)) AS FechaTurno,
       u.UserName AS Paciente,
       m.Name AS Medicamento,
       tm.CantidadAprobada,
       DATEDIFF(day, t.FechaPreferida, GETDATE()) AS DiasDesdeFecha
FROM Turnos t
JOIN TurnoMedicamentos tm ON tm.TurnoId = t.Id
JOIN Medicines m ON m.Id = tm.MedicineId
LEFT JOIN AspNetUsers u ON u.Id = t.UserId
LEFT JOIN Deliveries d ON d.TurnoId = t.Id AND d.MedicineId = tm.MedicineId
WHERE (m.Name LIKE '%Combodart%' OR m.Name LIKE '%Dutasterid%' OR m.Name LIKE '%Tamsulosin%')
  AND t.Estado = 'Aprobado'
  AND tm.CantidadAprobada IS NOT NULL
  AND d.Id IS NULL
ORDER BY t.FechaPreferida;

-- ============================================================
-- 4) Turnos Pendientes (aún sin aprobar) que los solicitan
--    (no reservan stock; son la demanda que hay que frenar poniendo stock 0)
-- ============================================================
SELECT t.Id AS TurnoId,
       t.NumeroTurno,
       t.Estado,
       CAST(t.FechaSolicitud AS varchar(30)) AS FechaSolicitud,
       u.UserName AS Paciente,
       m.Name AS Medicamento,
       tm.CantidadSolicitada
FROM Turnos t
JOIN TurnoMedicamentos tm ON tm.TurnoId = t.Id
JOIN Medicines m ON m.Id = tm.MedicineId
LEFT JOIN AspNetUsers u ON u.Id = t.UserId
WHERE (m.Name LIKE '%Combodart%' OR m.Name LIKE '%Dutasterid%' OR m.Name LIKE '%Tamsulosin%')
  AND t.Estado = 'Pendiente'
ORDER BY t.FechaSolicitud DESC;

-- ============================================================
-- 5) Balance por medicamento desde el 1 de enero de 2026:
--    entradas (donaciones) - salidas (entregas) - reservas (aprobados sin entrega)
--    vs stock actual. La diferencia sin explicar es el error de contabilización.
-- ============================================================
;WITH M AS (
    SELECT Id, Name, StockQuantity FROM Medicines
    WHERE Name LIKE '%Combodart%' OR Name LIKE '%Dutasterid%' OR Name LIKE '%Tamsulosin%'
),
E AS (
    SELECT dn.MedicineId, COALESCE(SUM(dn.Quantity),0) AS Donaciones
    FROM Donations dn JOIN M ON dn.MedicineId = M.Id
    WHERE dn.DonationDate >= '2026-01-01'
    GROUP BY dn.MedicineId
),
S AS (
    SELECT d.MedicineId, COALESCE(SUM(d.Quantity),0) AS Entregas
    FROM Deliveries d JOIN M ON d.MedicineId = M.Id
    WHERE d.DeliveryDate >= '2026-01-01'
    GROUP BY d.MedicineId
),
R AS (
    SELECT tm.MedicineId, COALESCE(SUM(tm.CantidadAprobada),0) AS Reservado
    FROM TurnoMedicamentos tm
    JOIN Turnos t ON t.Id = tm.TurnoId
    JOIN M ON M.Id = tm.MedicineId
    WHERE t.Estado = 'Aprobado' AND tm.CantidadAprobada IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM Deliveries d WHERE d.TurnoId = t.Id AND d.MedicineId = tm.MedicineId)
    GROUP BY tm.MedicineId
)
SELECT M.Id, M.Name,
       M.StockQuantity AS StockActual,
       COALESCE(E.Donaciones,0) AS DonacionesDesdeEnero,
       COALESCE(S.Entregas,0) AS EntregasDesdeEnero,
       COALESCE(R.Reservado,0) AS ReservadoAprobadosSinEntrega,
       COALESCE(E.Donaciones,0) - COALESCE(S.Entregas,0) - COALESCE(R.Reservado,0) AS BalanceCalculado,
       M.StockQuantity
         - (COALESCE(E.Donaciones,0) - COALESCE(S.Entregas,0) - COALESCE(R.Reservado,0)) AS DiferenciaSinExplicar
FROM M
LEFT JOIN E ON E.MedicineId = M.Id
LEFT JOIN S ON S.MedicineId = M.Id
LEFT JOIN R ON R.MedicineId = M.Id
ORDER BY M.Name;

-- ============================================================
-- 6) Historia de la inflación: turnos cancelados/rechazados con
--    CantidadAprobada (cada uno DEVOLVIÓ stock al inventario).
--    Incluye los que además tienen entregas (doble contabilización:
--    se entregó y también se devolvió el stock) — bug de enero 2026.
-- ============================================================
SELECT t.Id AS TurnoId,
       t.NumeroTurno,
       t.Estado,
       CAST(t.FechaRevision AS varchar(30)) AS FechaCancelacion,
       m.Name AS Medicamento,
       tm.CantidadAprobada AS CantidadDevueltaAlStock,
       CASE WHEN EXISTS (SELECT 1 FROM Deliveries d WHERE d.TurnoId = t.Id AND d.MedicineId = m.Id)
            THEN '⚠️ CON ENTREGA (stock devuelto por error)' ELSE 'cancelado sin entrega' END AS Situacion
FROM Turnos t
JOIN TurnoMedicamentos tm ON tm.TurnoId = t.Id
JOIN Medicines m ON m.Id = tm.MedicineId
WHERE (m.Name LIKE '%Combodart%' OR m.Name LIKE '%Dutasterid%' OR m.Name LIKE '%Tamsulosin%')
  AND t.Estado IN ('Rechazado','Cancelado')
  AND tm.CantidadAprobada IS NOT NULL
ORDER BY t.FechaRevision DESC;
