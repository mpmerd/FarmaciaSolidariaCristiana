-- Revisar cuántas cuentas tienen el rol Admin (SQL Server, tablas ASP.NET Core Identity)
-- Solo consulta: no modifica nada. Debe devolver una sola cuenta Admin.
-- Uso: ejecutar el script completo contra la base de datos de producción.

SET NOCOUNT ON;

-- 1) Total de cuentas con rol Admin (debe ser 1)
SELECT COUNT(*) AS TotalCuentasAdmin
FROM AspNetUsers u
INNER JOIN AspNetUserRoles ur ON ur.UserId = u.Id
INNER JOIN AspNetRoles r ON r.Id = ur.RoleId
WHERE r.Name = 'Admin';

-- 2) Detalle de cada cuenta Admin
SELECT
    u.Id,
    u.UserName,
    u.Email,
    u.EmailConfirmed,
    CASE WHEN u.LockoutEnd IS NOT NULL AND u.LockoutEnd > SYSUTCDATETIME() THEN 1 ELSE 0 END AS Bloqueada,
    u.AccessFailedCount AS IntentosFallidos,
    u.PhoneNumber
FROM AspNetUsers u
INNER JOIN AspNetUserRoles ur ON ur.UserId = u.Id
INNER JOIN AspNetRoles r ON r.Id = ur.RoleId
WHERE r.Name = 'Admin'
ORDER BY u.Email;

-- 3) Resumen de cuentas por rol
SELECT
    r.Name AS Rol,
    COUNT(ur.UserId) AS Cuentas
FROM AspNetRoles r
LEFT JOIN AspNetUserRoles ur ON ur.RoleId = r.Id
GROUP BY r.Name
ORDER BY r.Name;

-- 4) Cuentas que tienen "Admin" como claim aunque no tengan el rol asignado
--    (la web también acepta un rol declarado como claim)
SELECT u.UserName, u.Email, c.ClaimType, c.ClaimValue
FROM AspNetUserClaims c
INNER JOIN AspNetUsers u ON u.Id = c.UserId
WHERE c.ClaimValue = 'Admin';

-- 5) Posibles cuentas de ejemplo o sospechosas
SELECT u.UserName, u.Email, u.EmailConfirmed,
       CASE WHEN u.LockoutEnd IS NOT NULL AND u.LockoutEnd > SYSUTCDATETIME() THEN 1 ELSE 0 END AS Bloqueada
FROM AspNetUsers u
WHERE u.Email LIKE '%example.com%'
   OR u.Email IS NULL
   OR u.Email = ''
   OR u.UserName IN ('admin', 'Administrador', 'test')
ORDER BY u.Email;

-- 6) Rol duplicado con distinto nombre o mayúsculas/minúsculas
SELECT Id, Name, NormalizedName
FROM AspNetRoles
WHERE UPPER(Name) = 'ADMIN';

-- ============================================================
-- SOLO si la consulta 1 devuelve más de 1: quitar el rol Admin a una cuenta.
-- Sustituir '<correo>' por el correo de la cuenta que NO debe ser Admin y
-- ejecutar únicamente el bloque siguiente.
-- ============================================================
-- DELETE ur
-- FROM AspNetUserRoles ur
-- INNER JOIN AspNetRoles r ON r.Id = ur.RoleId
-- INNER JOIN AspNetUsers u ON u.Id = ur.UserId
-- WHERE r.Name = 'Admin'
--   AND u.Email = '<correo>';
