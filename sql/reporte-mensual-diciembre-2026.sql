-- Reporte mensual de Diciembre 2026
-- Ejecutar en la consola SQL de Somee (o sqlcmd contra FarmaciaDb.mssql.somee.com)
-- Ventana: 2026-12-01 a 2026-12-31 (America/Havana)
-- Nota: la farmacia operó solo hasta el martes 22 de diciembre por las
--       actividades navideñas y de fin de año de la Iglesia Local.

-- 1) Usuarios registrados (web y app Android)
SELECT COUNT(*) AS TotalUsuarios
FROM AspNetUsers;

-- 2) Medicamentos disponibles (con stock)
SELECT COUNT(*) AS MedicamentosConStock
FROM Medicines
WHERE StockQuantity > 0;

-- 3) Insumos registrados (con stock)
SELECT COUNT(*) AS InsumosConStock
FROM Supplies
WHERE StockQuantity > 0;

-- 4) Donaciones de diciembre (medicamentos e insumos)
SELECT
    SUM(CASE WHEN d.MedicineId IS NOT NULL THEN 1 ELSE 0 END)       AS DonacionesMedicamentos,
    SUM(CASE WHEN d.SupplyId IS NOT NULL THEN 1 ELSE 0 END)         AS DonacionesInsumos,
    COUNT(*)                                                        AS TotalDonaciones,
    SUM(CASE WHEN d.MedicineId IS NOT NULL THEN d.Quantity ELSE 0 END) AS UnidadesMedicamentos,
    SUM(CASE WHEN d.SupplyId IS NOT NULL THEN d.Quantity ELSE 0 END)   AS UnidadesInsumos
FROM Donations d
WHERE d.DonationDate >= '2026-12-01'
  AND d.DonationDate < '2027-01-01';

-- 5) Pacientes atendidos en diciembre (pacientes distintos con al menos una entrega)
SELECT COUNT(DISTINCT d.PatientId) AS PacientesAtendidos
FROM Deliveries d
WHERE d.DeliveryDate >= '2026-12-01'
  AND d.DeliveryDate < '2027-01-01';

-- 6) Entregas de medicamentos e insumos en diciembre, con pacientes distintos
SELECT
    SUM(CASE WHEN d.MedicineId IS NOT NULL THEN 1 ELSE 0 END) AS EntregasMedicamentos,
    COUNT(DISTINCT CASE WHEN d.MedicineId IS NOT NULL THEN d.PatientId END) AS PacientesMedicamentos,
    SUM(CASE WHEN d.SupplyId IS NOT NULL THEN 1 ELSE 0 END)   AS EntregasInsumos,
    COUNT(DISTINCT CASE WHEN d.SupplyId IS NOT NULL THEN d.PatientId END)   AS PacientesInsumos
FROM Deliveries d
WHERE d.DeliveryDate >= '2026-12-01'
  AND d.DeliveryDate < '2027-01-01';
