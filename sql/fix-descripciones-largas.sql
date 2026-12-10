-- ============================================================
-- DESCRIPCIONES LARGAS: diagnóstico y corrección general
--
-- Contexto: la API móvil rechaza (400 silencioso) registros con:
--   Name > 200 | Description > 1000 | Unit > 50 | NationalCode > 50
-- pero la web MVC nunca validó esos límites, por lo que pueden existir
-- más registros afectados además de los ya corregidos (517, 372).
-- Este script los encuentra en Medicamentos E Insumos y trunca las
-- descripciones que excedan 1000 (Name/Unit/NationalCode solo se
-- reportan: requieren corrección manual, no se pueden truncar).
--
-- Ejecutar en Somee. La Parte 1 es solo SELECT (segura).
-- ============================================================

-- ============================================================
-- PARTE 1: DIAGNÓSTICO (solo SELECT)
-- ============================================================
SELECT Id, Name,
       LEN(Name) AS LenName,
       LEN(COALESCE(Description,'')) AS LenDescription,
       LEN(Unit) AS LenUnit,
       LEN(COALESCE(NationalCode,'')) AS LenNationalCode
FROM Medicines
WHERE LEN(Name) > 200
   OR LEN(COALESCE(Description,'')) > 1000
   OR LEN(Unit) > 50
   OR LEN(COALESCE(NationalCode,'')) > 50
ORDER BY Id;

SELECT Id, Name,
       LEN(Name) AS LenName,
       LEN(COALESCE(Description,'')) AS LenDescription,
       LEN(Unit) AS LenUnit
FROM Supplies
WHERE LEN(Name) > 200
   OR LEN(COALESCE(Description,'')) > 1000
   OR LEN(Unit) > 50
ORDER BY Id;

-- ============================================================
-- PARTE 2: CORRECCIÓN de descripciones que exceden 1000
-- (solo si la Parte 1 reportó filas con LenDescription > 1000;
--  revisa la lista antes de ejecutar)
-- ============================================================
UPDATE Medicines
SET Description = LEFT(Description, 1000)
WHERE LEN(COALESCE(Description,'')) > 1000;

UPDATE Supplies
SET Description = LEFT(Description, 1000)
WHERE LEN(COALESCE(Description,'')) > 1000;

-- ============================================================
-- PARTE 3: VERIFICACIÓN: no debe devolver filas
-- ============================================================
SELECT Id, 'Medicine' AS Tabla, LEN(COALESCE(Description,'')) AS LenDescription
FROM Medicines WHERE LEN(COALESCE(Description,'')) > 1000
UNION ALL
SELECT Id, 'Supply', LEN(COALESCE(Description,''))
FROM Supplies WHERE LEN(COALESCE(Description,'')) > 1000;
