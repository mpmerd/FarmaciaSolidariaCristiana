-- ============================================================
-- AJUSTE: Combodart (Id 517) y Dutasteride/Tamsulosine EG (Id 372) -> stock 0
--
-- CAUSA RAÍZ DEL ERROR DE LA APP (confirmada por investigación):
--   Ambos registros tienen Description > 1000 caracteres (1152 y 1451).
--   El DTO de la API exige Description <= 1000 (StringLength), pero la
--   web MVC no lo valida. Por eso editar ESTOS medicamentos desde la
--   app falla siempre con "Error al actualizar stock" (400 silencioso),
--   mientras el resto funciona. Truncar la descripción arregla la app.
--
-- STOCK: el físico real es 0; el stock en BD quedó inflado por el error
--   de contabilización (cancelaciones que devolvieron stock).
--
-- VERIFICACIÓN PREVIA (investigación 2026-12-09):
--   - NO hay turnos Aprobados pendientes de entrega para 517 ni 372
--     (los 7 aprobados pendientes son del Id 8 "Tamsulosine 0,4mg",
--     que NO se toca en este script).
--   - Hay 1 turno Pendiente (5254) que solicita el Id 372: no reservó
--     stock; el farmacéutico debe RECHAZARLO desde el sistema.
--
-- ⚠️ Se usan Ids EXACTOS (517, 372). No usar patrones LIKE con
--   '%Tamsulosin%': coincidiría también con el Id 8 (stock 1187,
--   con 7 turnos aprobados activos).
--
-- Ejecutar UNA SOLA VEZ en Somee.
-- ============================================================

-- 1) Estado ANTES (backup visual)
SELECT Id, Name, LEN(COALESCE(Description,'')) AS LenDescription, StockQuantity AS Stock_Antes
FROM Medicines
WHERE Id IN (517, 372)
ORDER BY Id;

-- 2) ARREGLO DE LA CAUSA: truncar descripciones que exceden el límite de la API (1000)
UPDATE Medicines
SET Description = LEFT(Description, 1000)
WHERE Id IN (517, 372)
  AND LEN(COALESCE(Description,'')) > 1000;

-- 3) Ajuste de stock: llevar a 0 SOLO lo que esté por encima de 0 (guarda: idempotente)
UPDATE Medicines
SET StockQuantity = 0
WHERE Id IN (517, 372)
  AND StockQuantity > 0;

-- 4) Verificación final: ambos en 0 y descripciones dentro del límite
SELECT Id, Name, LEN(COALESCE(Description,'')) AS LenDescription, StockQuantity AS Stock_Final
FROM Medicines
WHERE Id IN (517, 372)
ORDER BY Id;

-- 5) Verificar que la app ya puede editarlos (opcional):
--    En la app Android: Medicamentos -> seleccionar el medicamento ->
--    "Ajustar stock" -> reenviar el mismo valor (0). Debe mostrar
--    "Stock actualizado" en lugar del error.
