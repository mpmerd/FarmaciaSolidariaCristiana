#!/usr/bin/env bash
# ============================================================
# DIAGNÓSTICO: reproduce el PUT de ajuste de stock que hace la app
# Android contra la API de producción y muestra la respuesta CRUDA
# del servidor (status + body), para identificar la causa exacta del
# error "Error al actualizar stock".
#
# NO MODIFICA DATOS: reenvía el mismo stock que ya tiene el
# medicamento (dry-run). Si el servidor responde con error, veremos
# aquí el cuerpo real que la app oculta tras su mensaje genérico.
#
# Uso:
#   bash scripts/diagnostico-api-stock.sh <email> <idMedicamento>
#
#   - <email>: cuenta con rol Admin o Farmaceutico (la misma que usa en la app)
#   - <idMedicamento>: Id del medicamento (ver sección 1 de
#     sql/investigacion-stock-combodart-dutasteride.sql)
#
# Pedirá la contraseña de forma segura (no se pasa como argumento).
# Requiere: bash, curl y python3 (incluidos en macOS).
# ============================================================

set -euo pipefail

BASE_URL="https://farmaciasolidaria.somee.com"
APP_VERSION="1.0.5"   # versión mínima aceptada por el middleware

EMAIL="${1:?Uso: $0 <email> <idMedicamento>}"
MED_ID="${2:?Uso: $0 <email> <idMedicamento>}"

read -rsp "Contraseña: " PASSWORD; echo ""

echo ""
echo "== 1) Login (POST /api/auth/login) =="
LOGIN_BODY=$(python3 -c 'import json,sys; print(json.dumps({"email": sys.argv[1], "password": sys.argv[2]}))' "$EMAIL" "$PASSWORD")
LOGIN_RESP=$(curl -sS -w "\n%{http_code}" -X POST "$BASE_URL/api/auth/login" \
    -H "Content-Type: application/json" -H "X-App-Version: $APP_VERSION" \
    -d "$LOGIN_BODY") || { echo "Fallo de conexión con $BASE_URL"; exit 1; }
LOGIN_CODE=$(echo "$LOGIN_RESP" | tail -n1)
LOGIN_JSON=$(echo "$LOGIN_RESP" | sed '$d')
echo "Status: $LOGIN_CODE"
[ "$LOGIN_CODE" != "200" ] && { echo "Body: $LOGIN_JSON"; echo "No se pudo iniciar sesión."; exit 1; }

TOKEN=$(printf '%s' "$LOGIN_JSON" | python3 -c '
import json,sys
d=json.load(sys.stdin)
data=d.get("data") or {}
print(data.get("token") or data.get("Token") or "")')
[ -z "$TOKEN" ] && { echo "No se encontró el token en la respuesta de login."; exit 1; }
echo "Login OK."

echo ""
echo "== 2) GET /api/medicines/$MED_ID (datos actuales) =="
GET_RESP=$(curl -sS -w "\n%{http_code}" "$BASE_URL/api/medicines/$MED_ID" \
    -H "Authorization: Bearer $TOKEN" -H "X-App-Version: $APP_VERSION")
GET_CODE=$(echo "$GET_RESP" | tail -n1)
GET_JSON=$(echo "$GET_RESP" | sed '$d')
echo "Status: $GET_CODE"
echo "$GET_JSON" | python3 -m json.tool || echo "$GET_JSON"
[ "$GET_CODE" != "200" ] && exit 1

# Construir el mismo payload que envía la app MAUI (Modelo Medicine completo,
# propiedades PascalCase) pero SIN cambiar el stock (dry-run)
PUT_BODY=$(printf '%s' "$GET_JSON" | python3 -c '
import json,sys
d=json.load(sys.stdin)
data=d.get("data") or {}
print(json.dumps({
    "Id": data.get("id"),
    "Name": data.get("name"),
    "Description": data.get("description"),
    "StockQuantity": data.get("stockQuantity"),
    "Unit": data.get("unit"),
    "NationalCode": data.get("nationalCode"),
}))')

echo ""
echo "== 3) PUT /api/medicines/$MED_ID (dry-run: mismo stock, sin cambios) =="
PUT_RESP=$(curl -sS -w "\n%{http_code}" -X PUT "$BASE_URL/api/medicines/$MED_ID" \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $TOKEN" -H "X-App-Version: $APP_VERSION" \
    -d "$PUT_BODY")
PUT_CODE=$(echo "$PUT_RESP" | tail -n1)
PUT_JSON=$(echo "$PUT_RESP" | sed '$d')
echo "Status: $PUT_CODE"
echo "Body:"
echo "$PUT_JSON" | python3 -m json.tool 2>/dev/null || echo "$PUT_JSON"

echo ""
echo "============================================================"
if [ "$PUT_CODE" = "200" ]; then
    echo "El PUT funciona desde fuera de la app → el problema está"
    echo "en el canal de la app (versión instalada, JWT/roles del"
    echo "usuario de la app, o conectividad)."
else
    echo "Status $PUT_CODE = fallo del servidor. El cuerpo de arriba"
    echo "es la causa real que la app oculta tras el mensaje genérico."
    case "$PUT_CODE" in
        400) echo "→ 400: fallo de validación del DTO (revisar longitudes de"
             echo "  campos en la sección 2 del script de investigación SQL)." ;;
        403) echo "→ 403: la cuenta NO tiene rol Admin/Farmaceutico." ;;
        401) echo "→ 401: token inválido/expirado." ;;
        426) echo "→ 426: versión de app no soportada por el middleware." ;;
        503) echo "→ 503: el sistema está en modo mantenimiento." ;;
        *)   echo "→ Error del servidor/hosting (revisar logs de Somee)." ;;
    esac
fi
echo "============================================================"
