#!/usr/bin/env bash
# =====================================================================================
# LIMPIEZA DE DOCUMENTOS DE TURNOS RECHAZADOS / CANCELADOS
# Farmacia Solidaria Cristiana (producción Somee)
# =====================================================================================
#
# Borra los archivos (imágenes/PDF) de los turnos Rechazados y Cancelados, junto con
# sus filas en TurnoDocumentos y los campos antiguos RecetaMedicaPath y TarjetonPath.
# NO toca los turnos Pendiente, Aprobado ni Completado, ni la carpeta wwwroot/android
# (tienda de APKs de la app MAUI), ni los PDFs de turno salvo que se use --con-pdfs.
#
# USO:
#   bash scripts/cleanup-rejected-turno-docs.sh medir
#       Solo lectura: cuánto espacio liberaría y dónde está el espacio del servidor.
#
#   bash scripts/cleanup-rejected-turno-docs.sh ejecutar [--estados Rechazado,Cancelado] [--con-pdfs] [--dir CARPETA]
#       Ejecución completa: lista -> copia local -> borrado -> actualización de BD -> verificación.
#       --con-pdfs incluye además los PDFs de turno (TurnoPdfPath) de esos estados.
#       --solo-pdfs borra únicamente los PDFs de turno de esos estados (no los documentos).
#       --sin-copia omite la copia local previa (el borrado es irreversible sin ella).
#       Pide escribir ELIMINAR antes de borrar nada. Se puede repetir si se interrumpe.
#
# Las contraseñas de SQL y FTP se piden por pantalla y no se guardan.
# Requiere: bash, sqlcmd (go-sqlcmd), lftp, python3, curl.
# =====================================================================================

set -euo pipefail
umask 077

# ---------- Configuración ----------
SQL_SERVER="FarmaciaDb.mssql.somee.com"
SQL_DB="FarmaciaDb"
SQL_USER="maikelpelaez_SQLLogin_1"
FTP_HOST="farmaciasolidaria.somee.com"
FTP_USER="maikelpelaez"
FTP_REMOTE_PATH="/www.farmaciasolidaria.somee.com"
BASE_URL="https://farmaciasolidaria.somee.com"

DIR_TURNOS="wwwroot/uploads/turnos"
DIR_PDFS="wwwroot/pdfs/turnos"
DIRS_MEDIR=("$DIR_TURNOS" "$DIR_PDFS" "wwwroot/uploads/patient-documents" "wwwroot/android" "wwwroot/uploads/decorations" "wwwroot/images/sponsors")

# Estados que este script permite limpiar. Pendiente y Aprobado nunca.
ESTADOS_PERMITIDOS="Rechazado Cancelado Completado"
ESTADOS="Rechazado,Cancelado"
INCLUIR_PDFS=0
SOLO_PDFS=0
CON_COPIA=1

MODO="${1:-medir}"
[ $# -gt 0 ] && shift
while [ $# -gt 0 ]; do
    case "$1" in
        --estados) ESTADOS="${2:?--estados requiere un valor}"; shift 2 ;;
        --con-pdfs) INCLUIR_PDFS=1; shift ;;
        --solo-pdfs) INCLUIR_PDFS=1; SOLO_PDFS=1; shift ;;
        --sin-copia) CON_COPIA=0; shift ;;
        --dir) WORK_DIR_BASE="${2:?--dir requiere un valor}"; shift 2 ;;
        *) echo "Opción desconocida: $1" >&2; exit 2 ;;
    esac
done

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log()  { printf '%s\n' "$*"; }
ok()   { printf "${GREEN}%s${NC}\n" "$*"; }
warn() { printf "${YELLOW}%s${NC}\n" "$*"; }
err()  { printf "${RED}%s${NC}\n" "$*" >&2; }
titulo() { printf "\n${BLUE}== %s ==${NC}\n" "$*"; }
mb() { awk -v b="$1" 'BEGIN{ if (b>=1073741824) printf "%.2f GB", b/1073741824; else printf "%.1f MB", b/1048576 }'; }

LFTP_TMP=""
cleanup() { [ -n "$LFTP_TMP" ] && rm -f "$LFTP_TMP"; }
trap cleanup EXIT

# ---------- Validación de opciones ----------
for e in $(printf '%s' "$ESTADOS" | tr ',' ' '); do
    case " $ESTADOS_PERMITIDOS " in
        *" $e "*) ;;
        *) err "Estado no permitido: '$e'. Permitidos: $ESTADOS_PERMITIDOS"; exit 2 ;;
    esac
done
ESTADOS_SQL="'$(printf '%s' "$ESTADOS" | sed "s/,/','/g")'"

for c in sqlcmd lftp python3 curl; do
    command -v "$c" >/dev/null 2>&1 || { err "Falta instalar: $c"; exit 1; }
done

WORK_DIR_BASE="${WORK_DIR_BASE:-$HOME/.farmacia-cleanup-docs}"
WORK_DIR="$WORK_DIR_BASE/$(date '+%Y%m%d-%H%M%S')"
mkdir -p "$WORK_DIR"

# ---------- Utilidades ----------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Utilidades de análisis y validación (Python, sin librerías externas)
py() { BASE_URL="$BASE_URL" python3 "$SCRIPT_DIR/cleanup-rejected-turno-docs.py" "$@"; }

# ---------- Credenciales ----------
SQL_PASS=""
FTP_PASS=""

pedir_credenciales() {
    if [ -z "${SQLCMDPASSWORD:-}" ]; then
        SQL_PASS=""
        leer_clave "Contraseña de SQL Server (Somee): " SQL_PASS
        export SQLCMDPASSWORD="$SQL_PASS"
    fi
    FTP_PASS=""
    leer_clave "Contraseña FTP (Somee): " FTP_PASS
}

# Pide una contraseña hasta que reciba algo; evita seguir con una contraseña vacía.
# $1: mensaje, $2: nombre de la variable donde se deja la contraseña
leer_clave() {
    local v
    while :; do
        read -rsp "$1" v; echo
        v="${v%$'\r'}"
        if [ -n "$v" ]; then
            printf -v "$2" '%s' "$v"
            return 0
        fi
        warn "No se recibió ninguna contraseña. Inténtalo de nuevo."
    done
}

sql_cmd() {  # argumentos completos de sqlcmd
    sqlcmd -C -l 30 -b -r 1 -S "$SQL_SERVER" -d "$SQL_DB" -U "$SQL_USER" "$@"
}

sql_q() {
    sql_cmd -t 120 -W -s '|' -h -1 -Q "SET NOCOUNT ON; $1"
}

sql_tabla() {  # $1: consulta, $2: archivo de salida (con encabezados)
    sql_cmd -t 120 -W -s '|' -Q "SET NOCOUNT ON; $1" > "$2"
}

sql_rutas() {  # $1: consulta, $2: archivo de salida (rutas limpias, una por línea)
    local bruto="$WORK_DIR/sql-bruto.txt"
    sql_cmd -t 120 -W -s '|' -h -1 -Q "SET NOCOUNT ON; $1" > "$bruto"
    { tr -d '\r' < "$bruto" | sed 's/^ *//;s/ *$//' | grep -v '^$' || true; } > "$2"
}

sql_archivo() {
    sqlcmd -C -l 30 -t 300 -b -r 1 -S "$SQL_SERVER" -d "$SQL_DB" -U "$SQL_USER" -i "$1"
}

ftp_run() {  # $1: archivo de comandos lftp; stdout del servidor -> stdout
    LFTP_TMP=$(mktemp "${TMPDIR:-/tmp}/lftp-cleanup.XXXXXX")
    {
        printf 'set ssl:verify-certificate no\n'
        printf 'set ftp:use-feat no\n'
        printf 'set ftp:use-site-chmod no\n'
        printf 'set ftp:ssl-protect-data true\n'
        printf 'set net:timeout 20\n'
        printf 'set net:max-retries 1\n'
        printf 'set net:reconnect-interval-base 5\n'
        printf 'set net:reconnect-interval-max 30\n'
        printf 'set xfer:clobber on\n'
        printf 'open -u %s,%s ftp://%s\n' "$FTP_USER" "$FTP_PASS" "$FTP_HOST"
        printf 'cd %s\n' "$FTP_REMOTE_PATH"
        cat "$1"
    } > "$LFTP_TMP"
    lftp -f "$LFTP_TMP" 2>>"$WORK_DIR/ftp-errores.log"
    local codigo=$?
    rm -f "$LFTP_TMP"; LFTP_TMP=""
    return $codigo
}

listar_ftp() {  # $1: directorio remoto, $2: archivo de salida (size<TAB>nombre)
    local cmds="$WORK_DIR/ftp-listar.lftp" bruto="$WORK_DIR/$3"
    log "Listando $1 por FTP..."
    printf 'cls -1 %s || echo __ERR__\n' "$1" > "$cmds"
    ftp_run "$cmds" > "$bruto" || true
    py listar "$2" < "$bruto"
    if [ ! -s "$2" ]; then
        warn "No se pudo interpretar el listado de $1. Primeras líneas recibidas:"
        head -n 5 "$bruto" | sed 's/^/    /'
    fi
}

# Lista varias carpetas en una sola sesión FTP. Argumentos: directorio:archivo-de-salida ...
listar_varios_ftp() {
    local cmds="$WORK_DIR/ftp-listar.lftp" bruto="$WORK_DIR/ftp-listado.bruto" arg
    : > "$cmds"
    for arg in "$@"; do
        local d="${arg%%:*}"
        printf 'echo __DIR__%s\ncls -1 %s || echo __ERR__\necho __FIN__\n' "$d" "$d" >> "$cmds"
        log "Listando $d por FTP..."
    done
    ftp_run "$cmds" > "$bruto" || true
    py dividir "$WORK_DIR/ftp-listado.bruto" "$@"
}

sql_estados() {
    sql_q "SELECT t.Estado + '|' + CAST(COUNT(*) AS varchar) + '|' +
        CAST(SUM(x.Docs) AS varchar) + '|' + CAST(SUM(x.Bytes) AS varchar)
        FROM Turnos t OUTER APPLY (
            SELECT COUNT(*) AS Docs, ISNULL(SUM(d.FileSize), 0) AS Bytes
            FROM TurnoDocumentos d WHERE d.TurnoId = t.Id) x
        GROUP BY t.Estado ORDER BY t.Estado;"
}

sql_legado() {
    sql_q "SELECT t.Estado + '|' +
        CAST(SUM(CASE WHEN t.RecetaMedicaPath IS NOT NULL THEN 1 ELSE 0 END) AS varchar) + '|' +
        CAST(SUM(CASE WHEN t.TarjetonPath IS NOT NULL THEN 1 ELSE 0 END) AS varchar) + '|' +
        CAST(SUM(CASE WHEN t.TurnoPdfPath IS NOT NULL THEN 1 ELSE 0 END) AS varchar)
        FROM Turnos t GROUP BY t.Estado ORDER BY t.Estado;"
}

MANIFIESTO_SQL="SELECT 'DOC', d.Id, t.Id, d.FilePath, d.FileSize
    FROM TurnoDocumentos d INNER JOIN Turnos t ON t.Id = d.TurnoId WHERE t.Estado IN ($ESTADOS_SQL)
    UNION ALL SELECT 'RECETA', 0, t.Id, t.RecetaMedicaPath, 0 FROM Turnos t
    WHERE t.Estado IN ($ESTADOS_SQL) AND t.RecetaMedicaPath IS NOT NULL AND t.RecetaMedicaPath <> ''
    UNION ALL SELECT 'TARJETON', 0, t.Id, t.TarjetonPath, 0 FROM Turnos t
    WHERE t.Estado IN ($ESTADOS_SQL) AND t.TarjetonPath IS NOT NULL AND t.TarjetonPath <> ''"
PDF_SQL="SELECT 'PDF', 0, t.Id, t.TurnoPdfPath, 0 FROM Turnos t
    WHERE t.Estado IN ($ESTADOS_SQL) AND t.TurnoPdfPath IS NOT NULL AND t.TurnoPdfPath <> ''"
if [ "$SOLO_PDFS" = 1 ]; then
    MANIFIESTO_SQL="$PDF_SQL"
elif [ "$INCLUIR_PDFS" = 1 ]; then
    MANIFIESTO_SQL="$MANIFIESTO_SQL UNION ALL $PDF_SQL"
fi

# Con --solo-pdfs todo lo demás queda protegido, incluidos los documentos de los turnos elegidos.
if [ "$SOLO_PDFS" = 1 ]; then PROTEGIDOS_WHERE="1 = 1"; else PROTEGIDOS_WHERE="t.Estado NOT IN ($ESTADOS_SQL)"; fi
PROTEGIDOS_SQL="SELECT CAST(d.Id AS varchar) + '|' + d.FilePath FROM TurnoDocumentos d
    INNER JOIN Turnos t ON t.Id = d.TurnoId WHERE $PROTEGIDOS_WHERE
    UNION ALL SELECT '0|' + t.RecetaMedicaPath FROM Turnos t
    WHERE $PROTEGIDOS_WHERE AND t.RecetaMedicaPath IS NOT NULL
    UNION ALL SELECT '0|' + t.TarjetonPath FROM Turnos t
    WHERE $PROTEGIDOS_WHERE AND t.TarjetonPath IS NOT NULL
    UNION ALL SELECT '0|' + t.TurnoPdfPath FROM Turnos t
    WHERE t.Estado NOT IN ($ESTADOS_SQL) AND t.TurnoPdfPath IS NOT NULL"

RUTAS_BD_SQL="SELECT FilePath, FileSize FROM TurnoDocumentos
    UNION ALL SELECT FilePath, FileSize FROM PatientDocuments
    UNION ALL SELECT TurnoPdfPath, 0 FROM Turnos WHERE TurnoPdfPath IS NOT NULL
    UNION ALL SELECT RecetaMedicaPath, 0 FROM Turnos WHERE RecetaMedicaPath IS NOT NULL
    UNION ALL SELECT TarjetonPath, 0 FROM Turnos WHERE TarjetonPath IS NOT NULL"

# Comprueba que siguen en el servidor todos los archivos que estaban antes, salvo los borrados a propósito.
# $1: directorio remoto, $2: listado antes, $3: listado después
verificar_servidor() {
    if [ ! -s "$3" ]; then
        warn "No se pudo repetir el listado de $1 para la verificación final."
        return 0
    fi
    awk -F'\t' -v antes="$2" -v borrado="$WORK_DIR/a-borrar.txt" '
        BEGIN {
            while ((getline l < borrado) > 0) { n = split(l, p, "|"); sub(/.*\//, "", p[n - 1]); eliminados[p[n - 1]] = 1 }
            while ((getline l < antes) > 0) { split(l, c, "\t"); previos[c[2]] = 1 }
        }
        { if ($2 in previos) { actuales[$2] = 1; total += $1 } }
        END {
            for (f in previos) if (!(f in eliminados) && !(f in actuales)) perdidos++
            printf "%d\t%d\n", perdidos + 0, total
        }' "$3" > "$WORK_DIR/servidor-check.txt"
    local perdidos restante
    read -r perdidos restante < "$WORK_DIR/servidor-check.txt"
    if [ "$perdidos" = 0 ]; then
        ok "En $1 siguen los demás $(wc -l < "$3" | tr -d ' ') archivos."
    else
        err "En $1 faltan $perdidos archivo(s) que no estaban en la lista de borrado."
    fi
}

conectar_sql() {
    log "Conectando a la base de datos (máximo 30 s)..."
    local salida
    if ! salida=$(sql_q "SELECT 'OK';" 2>&1); then
        err "No se pudo conectar a la base de datos. Respuesta del servidor:"
        printf '%s\n' "$salida" | awk '!v[$0]++' | sed 's/^/    /'
        exit 1
    fi
    ok "Conexión a la base de datos correcta."
}

# Devuelve 0 si el acceso FTP y la carpeta del sitio son correctos.
conectar_ftp() {
    log "Conectando por FTP (máximo 20 s)..."
    printf 'cls -1 . > /dev/null && echo __CONECTADO__\n' > "$WORK_DIR/ftp-conectar.lftp"
    : > "$WORK_DIR/ftp-errores.log"
    if ftp_run "$WORK_DIR/ftp-conectar.lftp" | grep -q '__CONECTADO__'; then
        ok "Conexión FTP correcta."
        return 0
    fi
    err "No se pudo entrar por FTP a $FTP_HOST en $FTP_REMOTE_PATH. Respuesta del servidor:"
    tail -n 3 "$WORK_DIR/ftp-errores.log" | sed 's/^/    /'
    warn "Si la respuesta es '530 User cannot log in', revisa la contraseña FTP de tu cuenta de Somee."
    return 1
}

conectar() {
    conectar_sql
    conectar_ftp || exit 1
}

# Estima el peso medio de los PDFs de turno con una muestra de 30; lo deja en PDF_PROMEDIO (vacío si no se pudo).
muestrear_pdfs() {
    PDF_PROMEDIO=""
    local muestra="$WORK_DIR/pdf-listado.txt" listado_pdf="$WORK_DIR/medir-wwwroot_pdfs_turnos.txt"
    if [ -n "${1:-}" ] && [ -s "$1" ]; then
        cut -f2 "$1" > "$muestra"
    elif [ -s "$listado_pdf" ]; then
        cut -f2 "$listado_pdf" > "$muestra"
    else
        return 0
    fi
    log "Midiendo una muestra de PDFs de turno..."
    printf 'cls -l %s\n' "$(awk -F'\t' -v d="$DIR_PDFS" 'NR <= 30 { printf "\"%s/%s\" ", d, $1 }' "$muestra")" > "$WORK_DIR/ftp-pdf-muestra.lftp"
    ftp_run "$WORK_DIR/ftp-pdf-muestra.lftp" > "$WORK_DIR/ftp-pdf-muestra.bruto" || true
    py listar "$WORK_DIR/pdf-muestra.txt" < "$WORK_DIR/ftp-pdf-muestra.bruto"
    PDF_PROMEDIO=$(awk '$1 > 0 { n++; t += $1 } END { if (n) printf "%d", t / n }' "$WORK_DIR/pdf-muestra.txt")
}

# ---------- MODO: medir ----------
medir() {
    pedir_credenciales
    conectar_sql
    local ftp_ok=0
    conectar_ftp && ftp_ok=1

    titulo "1) Turnos y documentos por estado (base de datos)"
    printf '%-12s %8s %11s %12s\n' "Estado" "Turnos" "Documentos" "Peso docs"
    sql_estados | sed '/^[[:space:]]*$/d' | while IFS='|' read -r estado turnos docs bytes; do
        printf '%-12s %8s %11s %12s\n' "$estado" "$turnos" "$docs" "$(mb "$bytes")"
    done

    titulo "2) Campos antiguos por estado (receta | tarjetón | PDF)"
    sql_legado | sed '/^[[:space:]]*$/d' | while IFS='|' read -r estado receta tarjeton pdf; do
        printf '%-12s recetas:%-6s tarjetones:%-6s PDFs:%s\n' "$estado" "$receta" "$tarjeton" "$pdf"
    done

    titulo "Resumen de documentos"
    sql_estados | sed '/^[[:space:]]*$/d' | awk -F'|' -v estados=",$ESTADOS," '
        { if (index(estados, "," $1 ",") > 0) { docs += $3; bytes += $4; turnos += $2 } else otros += $4 }
        END { printf "Documentos de turnos %s: %d (%.1f MB) en %d turnos.\n", ESTADOS_TXT, docs, bytes/1048576, turnos;
              printf "Documentos del resto de turnos (no se tocan): %.1f MB.\n", otros/1048576 }' ESTADOS_TXT="$ESTADOS"

    if [ "$ftp_ok" = 0 ]; then
        warn "Sin conexión FTP no se puede medir el espacio real del servidor."
        log ""
        log "Informe guardado en: $WORK_DIR"
        exit 1
    fi

    titulo "3) Espacio en el servidor (por carpeta)"
    local args=() arg d f
    for d in "${DIRS_MEDIR[@]}"; do
        args+=("$d:$WORK_DIR/medir-$(echo "$d" | tr '/' '_').txt")
    done
    listar_varios_ftp "${args[@]}"

    # En carpetas con pocos archivos se piden también los tamaños (piden una consulta por archivo).
    for arg in "${args[@]}"; do
        f="${arg#*:}"
        if [ -s "$f" ] && [ "$(wc -l < "$f" | tr -d ' ')" -le 60 ]; then
            d="${arg%%:*}"
            log "Midiendo el tamaño de $d..."
            printf 'echo __DIR__%s\ncls -l %s || echo __ERR__\necho __FIN__\n' "$d" "$d" > "$WORK_DIR/ftp-tamanos.lftp"
            ftp_run "$WORK_DIR/ftp-tamanos.lftp" > "$WORK_DIR/ftp-tamanos.bruto" || true
            py dividir "$WORK_DIR/ftp-tamanos.bruto" "$arg"
        fi
    done

    titulo "4) Resumen del servidor y archivos sin registro en la base de datos"
    local rutas="$WORK_DIR/rutas-bd.txt"
    sql_rutas "$RUTAS_BD_SQL" "$rutas"
    py resumen "$rutas" "$DIR_TURNOS,wwwroot/uploads/patient-documents,$DIR_PDFS" "${args[@]}"

    # El peso de los PDFs no está en la base de datos: se estima con una muestra de 30 archivos.
    titulo "5) Peso estimado de los PDFs de turno (muestra de 30 archivos)"
    muestrear_pdfs
    if [ -n "$PDF_PROMEDIO" ]; then
        sql_legado | sed '/^[[:space:]]*$/d' | awk -F'|' -v p="$PDF_PROMEDIO" '
            { printf "%-12s %6s PDFs  %8.1f MB\n", $1, $4, $4 * p / 1048576; total += $4 * p }
            END { printf "%-12s %6s       %8.1f MB\n", "Total", "", total / 1048576 }'
    else
        warn "No hay PDFs de turno en el servidor o no se pudo medir la muestra."
    fi

    log ""
    log "Informe guardado en: $WORK_DIR"
}

# ---------- MODO: ejecutar ----------
ejecutar() {
    [ "$MODO" = "ejecutar" ] || { err "Modo desconocido: $MODO"; exit 2; }
    pedir_credenciales
    conectar

    local dir_copia="$WORK_DIR/copia"
    mkdir -p "$dir_copia"

    if [ "$SOLO_PDFS" = 1 ]; then QUE="SOLO los PDFs de turno"; else QUE="los documentos y campos antiguos"; fi
    if [ "$INCLUIR_PDFS" = 1 ] && [ "$SOLO_PDFS" = 0 ]; then QUE="$QUE y los PDFs de turno"; fi
    titulo "1) Foto inicial de todo lo que NO se va a borrar"
    log "Se borrará: $QUE de los turnos en estado: $ESTADOS"
    sql_rutas "$PROTEGIDOS_SQL" "$WORK_DIR/protegidos-antes.txt"
    ok "$(wc -l < "$WORK_DIR/protegidos-antes.txt" | tr -d ' ') referencias protegidas guardadas."
    listar_ftp "$DIR_TURNOS" "$WORK_DIR/servidor-turnos-antes.txt" "servidor-turnos-antes.bruto"
    if [ ! -s "$WORK_DIR/servidor-turnos-antes.txt" ]; then
        err "No se pudo listar $DIR_TURNOS. No se continúa."
        exit 1
    fi
    cp "$WORK_DIR/servidor-turnos-antes.txt" "$WORK_DIR/servidor-turnos.txt"
    if [ "$INCLUIR_PDFS" = 1 ]; then
        listar_ftp "$DIR_PDFS" "$WORK_DIR/servidor-pdfs-antes.txt" "servidor-pdfs-antes.bruto"
        if [ ! -s "$WORK_DIR/servidor-pdfs-antes.txt" ]; then
            err "No se pudo listar $DIR_PDFS. No se continúa."
            exit 1
        fi
        cp "$WORK_DIR/servidor-pdfs-antes.txt" "$WORK_DIR/servidor-pdfs.txt"
    fi

    titulo "2) Lista de archivos a limpiar"
    sql_rutas "$MANIFIESTO_SQL" "$WORK_DIR/manifiesto.txt"
    if [ ! -s "$WORK_DIR/manifiesto.txt" ]; then
        ok "No hay documentos ni campos antiguos para esos estados. Nada que hacer."
        exit 0
    fi
    local res
    res=$(py preparar "$WORK_DIR")
    local n_borrar bytes n_filas n_turnos n_ausentes excluidos=0
    IFS=$'\t' read -r n_borrar bytes _ n_filas n_turnos n_ausentes <<<"$(printf '%s\n' "$res" | head -n 1)"
    printf '%s\n' "$res" | grep -q '^EXCLUIDOS' && excluidos=1
    local peso
    if [ "$n_borrar" -gt 0 ] && [ "$bytes" -eq 0 ] && grep -q '^DOC|' "$WORK_DIR/a-borrar.txt"; then
        bytes=$(awk -F'|' '$5 ~ /^[0-9]+$/ { t += $5 } END { printf "%d", t }' "$WORK_DIR/a-borrar.txt")
    fi
    peso=$(mb "$bytes")
    if [ "$n_borrar" -gt 0 ] && [ "$bytes" -eq 0 ] && grep -q '^PDF|' "$WORK_DIR/a-borrar.txt"; then
        awk -F'|' '$1 == "PDF" { p = $4; sub(/.*\//, "", p); print "0\t" p }' "$WORK_DIR/a-borrar.txt" > "$WORK_DIR/pdf-candidatos.txt"
        muestrear_pdfs "$WORK_DIR/pdf-candidatos.txt"
        if [ -n "$PDF_PROMEDIO" ]; then
            bytes=$(awk -v p="$PDF_PROMEDIO" 'END { printf "%d", NR * p }' "$WORK_DIR/pdf-candidatos.txt")
            peso="≈ $(mb "$bytes") (estimado)"
        fi
    fi
    log "  Archivos presentes en el servidor : $n_borrar ($peso)"
    log "  Archivos ya ausentes               : $n_ausentes"
    log "  Filas de TurnoDocumentos a borrar  : $n_filas"
    log "  Turnos afectados                   : $n_turnos"
    if [ "$excluidos" = 1 ]; then
        warn "Hay rutas fuera de las carpetas esperadas; quedaron fuera de la limpieza (ver excluidos.txt)."
    fi

    sql_tabla "SELECT d.* FROM TurnoDocumentos d INNER JOIN Turnos t ON t.Id = d.TurnoId
        WHERE t.Estado IN ($ESTADOS_SQL);" "$WORK_DIR/respaldo-TurnoDocumentos.txt"
    sql_tabla "SELECT t.Id, t.Estado, t.RecetaMedicaPath, t.TarjetonPath, t.TurnoPdfPath FROM Turnos t
        WHERE t.Estado IN ($ESTADOS_SQL);" "$WORK_DIR/respaldo-Turnos.txt"

    if [ "$n_borrar" = 0 ] && [ "$n_ausentes" = 0 ]; then
        ok "Nada que limpiar."
        exit 0
    fi

    titulo "3) Confirmación"
    warn "Se borrarán $n_borrar archivo(s) ($peso) del servidor y $n_filas fila(s) de la base de datos."
    [ "$CON_COPIA" = 1 ] || warn "NO se hará copia local: el borrado no se podrá deshacer."
    read -rsp "Escribe ELIMINAR para continuar: " confirmacion; echo
    if [ "$confirmacion" != "ELIMINAR" ]; then
        warn "Operación cancelada. No se modificó nada."
        exit 0
    fi

    titulo "4) Copia local de los archivos"
    : > "$WORK_DIR/ftp-errores.log"
    if [ "$CON_COPIA" = 0 ]; then
        warn "Copia local omitida por --sin-copia."
    elif [ "$n_borrar" -gt 0 ]; then
        ftp_run "$WORK_DIR/ftp-descarga.lftp" > "$WORK_DIR/descarga.log" || true
        if ! py copia "$WORK_DIR"; then
            err "La copia local está incompleta. NO se borró nada en el servidor."
            exit 1
        fi
    fi
    [ "$CON_COPIA" = 0 ] || ok "Copia completa en: $dir_copia"

    titulo "5) Borrado de archivos en el servidor"
    : > "$WORK_DIR/ftp-errores.log"
    if [ "$n_borrar" -gt 0 ]; then
        ftp_run "$WORK_DIR/ftp-borrar.lftp" > "$WORK_DIR/borrado.log" || true
    else
        : > "$WORK_DIR/borrado.log"
    fi

    titulo "6) Actualización de la base de datos"
    local borrados ausentes errores
    IFS=$'\t' read -r borrados ausentes errores <<<"$(py marcar "$WORK_DIR" "$ESTADOS_SQL")"
    log "  Archivos borrados: $borrados   ya ausentes: $ausentes   con error: $errores"
    if ! sql_cmd -t 300 -i "$WORK_DIR/bd-limpiar.sql"; then
        err "La actualización de la base de datos falló. Los archivos ya borrados quedan señalados como"
        err "ausentes si vuelves a ejecutar el script, que completará la limpieza de la base de datos."
        exit 1
    fi
    log "  Verificación de la base de datos:"
    sql_cmd -t 120 -i "$WORK_DIR/bd-verificar.sql" | sed 's/^/    /'

    titulo "7) Verificación de turnos no incluidos"
    sql_rutas "$PROTEGIDOS_SQL" "$WORK_DIR/protegidos-despues.txt"
    py comparar "$WORK_DIR/protegidos-antes.txt" "$WORK_DIR/protegidos-despues.txt" \
        && ok "Ninguna referencia de la base de datos se perdió." \
        || err "Hay referencias de la base de datos que ya no existen."

    listar_ftp "$DIR_TURNOS" "$WORK_DIR/servidor-turnos-despues.txt" "servidor-turnos-despues.bruto"
    verificar_servidor "$DIR_TURNOS" "$WORK_DIR/servidor-turnos-antes.txt" "$WORK_DIR/servidor-turnos-despues.txt"
    if [ "$INCLUIR_PDFS" = 1 ]; then
        listar_ftp "$DIR_PDFS" "$WORK_DIR/servidor-pdfs-despues.txt" "servidor-pdfs-despues.bruto"
        verificar_servidor "$DIR_PDFS" "$WORK_DIR/servidor-pdfs-antes.txt" "$WORK_DIR/servidor-pdfs-despues.txt"
    fi

    titulo "8) Muestra de documentos de otros turnos (respuesta HTTP)"
    cut -d'|' -f2- "$WORK_DIR/protegidos-despues.txt" | sort -u | head -n 5 > "$WORK_DIR/muestra.txt"
    if [ -s "$WORK_DIR/muestra.txt" ]; then
        py http "$WORK_DIR/muestra.txt" | sed 's/^/    /'
    else
        log "    No hay documentos de otros turnos para comprobar."
    fi

    titulo "Resultado"
    if [ "$errores" != 0 ]; then
        warn "$errores archivo(s) no se pudieron borrar; sus filas se conservaron. Vuelve a ejecutar el script."
    else
        ok "Limpieza terminada: $borrados archivo(s) borrados, $n_filas fila(s) eliminadas de la base de datos."
    fi
    log "Carpeta de trabajo: $WORK_DIR"
    log "Cuando compruebes que todo fue bien, elimina esa carpeta (contiene documentos médicos)."
}

case "$MODO" in
    medir) medir | tee >(sed $'s/\x1b\\[[0-9;]*m//g' > "$WORK_DIR/informe.txt") ;;
    ejecutar) ejecutar ;;
    -h|--help|ayuda) sed -n '3,22p' "$0" ;;
    *) err "Modo desconocido: $MODO (usa 'medir' o 'ejecutar')"; exit 2 ;;
esac
