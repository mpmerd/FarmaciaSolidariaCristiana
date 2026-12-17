# Analiza listados y manifiestos para cleanup-rejected-turno-docs.sh. Se invoca desde ese script.
import os, re, sys, urllib.parse, urllib.request

SEPARADOR = "|"

# El servidor FTP de Somee envía los nombres con tilde en Windows-1252; la base de datos los da en UTF-8.
def decodificar(b):
    try:
        return b.decode("utf-8")
    except UnicodeDecodeError:
        return b.decode("cp1252", "replace")

def leer(ruta):
    with open(ruta, "rb") as f:
        return [decodificar(l).rstrip("\r\n") for l in f if l.strip()]

def escribir(ruta, lineas, codificacion="utf-8"):
    with open(ruta, "w", encoding=codificacion) as f:
        for l in lineas:
            f.write(l + "\n")

def ruta_valida(p):
    if not p:
        return False
    p = p.strip()
    # Solo se admiten las dos carpetas de documentos de turno; nunca wwwroot/android ni otras.
    if not (p.startswith("/uploads/turnos/") or p.startswith("/pdfs/turnos/")):
        return False
    if re.search(r"[\"'`;\\$]", p) or re.search(r"[\x00-\x1f\x7f]", p):
        return False
    segs = p.lstrip("/").split("/")
    return len(segs) == 3 and all(s not in ("", ".", "..") for s in segs)

def parsear_linea(linea):
    # Acepta el listado largo de ls -l (permisos ... tamaño nombre) y el de solo nombres.
    partes = linea.split()
    meses = ("ene", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec",
             "jan", "apr", "aug", "dic")
    if len(partes) >= 9 and partes[0][0] in "-dl":
        # formato ls -l: permisos enlaces usuario grupo tamaño mes día hora nombre
        if partes[0][0] == "d":
            return None
        try:
            size = int(partes[4])
        except ValueError:
            return None
        nombre = partes[8]
    elif len(partes) >= 5 and partes[0].isdigit() and partes[1].lower() in meses:
        # formato de lftp: tamaño mes día año nombre
        size = int(partes[0])
        nombre = partes[-1]
    else:
        size = 0
        nombre = linea
    nombre = nombre.strip().rstrip("/").split("/")[-1]
    return (size, nombre) if nombre and not nombre.startswith("__") else None

def listar(ruta_salida):
    filas = [f for f in (parsear_linea(decodificar(l)) for l in sys.stdin.buffer) if f]
    escribir(ruta_salida, ["%d\t%s" % f for f in filas])

def resumen(ruta_rutas_bd, dirs_bd, *pares):
    # dirs_bd: carpetas cuyos archivos deberían estar en la base de datos (separadas por comas).
    en_bd = {}
    for l in leer(ruta_rutas_bd):
        ruta, size = l.split("|", 1)
        en_bd[ruta.strip().lstrip("/").split("/")[-1]] = int(size)
    for par in pares:
        directorio, salida = par.split(":", 1)
        filas = [tuple(l.split("\t", 1)) for l in leer(salida)]
        bytes_listado = sum(int(f[0]) for f in filas)
        con_bd = [f for f in filas if f[1] in en_bd]
        texto = "%6d archivo(s)" % len(filas)
        if not filas:
            texto += "  no se pudo listar (la carpeta no existe o el servidor no la devolvió)"
        elif bytes_listado > 0:
            texto += "  %s" % mb_texto(bytes_listado)
        elif directorio in dirs_bd:
            texto += "  %s (según base de datos)" % mb_texto(sum(en_bd[f[1]] for f in con_bd))
        else:
            texto += "  tamaño no medido"
        print("%-36s %s" % (directorio, texto))
        if directorio in dirs_bd and filas:
            print("%-36s %d archivo(s) sin registro en la base de datos" % ("", len(filas) - len(con_bd)))

# Las rutas de la base de datos son relativas a wwwroot; en el FTP la raíz del sitio contiene wwwroot/.
def ruta_remota(ruta):
    return "wwwroot/" + ruta.strip().lstrip("/")

def preparar(directorio):
    # Archivos presentes en el servidor, por carpeta: uploads/turnos y pdfs/turnos.
    listado = {}
    for carpeta, archivo in (("uploads/turnos", "servidor-turnos.txt"), ("pdfs/turnos", "servidor-pdfs.txt")):
        ruta = os.path.join(directorio, archivo)
        if os.path.exists(ruta):
            for l in leer(ruta):
                size, nombre = l.split("\t", 1)
                listado[(carpeta, nombre)] = int(size)

    borrar, ausentes, excluidos = [], [], []
    filas_manifiesto = []
    for l in leer(os.path.join(directorio, "manifiesto.txt")):
        # Algunas rutas se guardan sin la barra inicial (p. ej. los PDFs: pdfs/turnos/...).
        campos = l.split(SEPARADOR)
        campos[3] = "/" + campos[3].strip().lstrip("/")
        filas_manifiesto.append(SEPARADOR.join(campos))
    escribir(os.path.join(directorio, "manifiesto.txt"), filas_manifiesto)
    for l in filas_manifiesto:
        tipo, doc_id, turno_id, ruta, size = l.split(SEPARADOR)
        try:
            ruta.encode("cp1252")
            codificable = True
        except UnicodeEncodeError:
            codificable = False
        if not ruta_valida(ruta) or not codificable:
            excluidos.append(l)
        elif ("/".join(ruta.strip().lstrip("/").split("/")[:-1]), ruta.strip().lstrip("/").split("/")[-1]) in listado:
            borrar.append(l)
        else:
            ausentes.append(l)

    escribir(os.path.join(directorio, "a-borrar.txt"), borrar)
    escribir(os.path.join(directorio, "ausentes.txt"), ausentes)
    escribir(os.path.join(directorio, "excluidos.txt"), excluidos)

    def remota(l):
        return ruta_remota(l.split(SEPARADOR)[3])

    descargar, eliminar = [], []
    for l in borrar:
        r = remota(l)
        destino = os.path.join(directorio, "copia", r.replace("/", "__"))
        descargar.append('get "%s" -o "%s" && echo "OK|%s" || echo "ERR|%s"' % (r, destino, r, r))
        eliminar.append('rm "%s" && echo "OK|%s" || echo "ERR|%s"' % (r, r, r))
    escribir(os.path.join(directorio, "ftp-descarga.lftp"), descargar, "cp1252")
    escribir(os.path.join(directorio, "ftp-borrar.lftp"), eliminar, "cp1252")

    def rel_bd(l):
        return l.split(SEPARADOR)[3].strip().lstrip("/")
    bytes_borrar = sum(listado[("/".join(rel_bd(l).split("/")[:-1]), rel_bd(l).split("/")[-1])] for l in borrar)
    filas_bd = sum(1 for l in borrar + ausentes if l.startswith("DOC" + SEPARADOR))
    turnos = {l.split(SEPARADOR)[2] for l in borrar + ausentes}
    print("%d\t%d\t%s\t%d\t%d\t%d" % (
        len(borrar), bytes_borrar, mb_texto(bytes_borrar), filas_bd, len(turnos), len(ausentes)))
    if excluidos:
        print("EXCLUIDOS\t%d" % len(excluidos))

def mb_texto(b):
    return ("%.2f GB" % (b / 1073741824)) if b >= 1073741824 else ("%.1f MB" % (b / 1048576))

def copia(directorio):
    fallos = []
    for l in leer(os.path.join(directorio, "a-borrar.txt")):
        tipo, doc_id, turno_id, ruta, size = l.split(SEPARADOR)
        r = ruta.strip().lstrip("/")
        local = os.path.join(directorio, "copia", r.replace("/", "__"))
        if not os.path.isfile(local):
            fallos.append("%s (no descargado)" % r)
        elif tipo == "DOC" and int(size) > 0 and os.path.getsize(local) != int(size):
            fallos.append("%s (tamaño %d, esperado %s)" % (r, os.path.getsize(local), size))
    if fallos:
        for f in fallos:
            print(f)
        sys.exit(1)

def marcar(directorio, estados_sql):
    estado = {}
    for l in leer(os.path.join(directorio, "ausentes.txt")):
        estado[l.split(SEPARADOR)[3].strip()] = "AUSENTE"

    log = os.path.join(directorio, "borrado.log")
    vistas = set()
    if os.path.exists(log):
        for linea in leer(log):
            if "|" in linea:
                res, r = linea.split("|", 1)
                r = r.strip()
                if r.startswith("wwwroot/"):
                    r = "/" + r[len("wwwroot/"):]
                vistas.add((res.strip(), r))
    errores = 0
    for l in leer(os.path.join(directorio, "a-borrar.txt")):
        r = l.split(SEPARADOR)[3].strip()
        if ("OK", r) in vistas:
            estado[r] = "BORRADO"
        else:
            estado[r] = "ERROR"
            errores += 1
    escribir(os.path.join(directorio, "estados-archivos.txt"),
             ["%s%s%s" % (estado[r], SEPARADOR, r) for r in sorted(estado)])

    limpiar = {r for r, e in estado.items() if e in ("BORRADO", "AUSENTE")}

    def ids_para(prefijo):
        return sorted({int(l.split(SEPARADOR)[2]) for l in leer(os.path.join(directorio, "manifiesto.txt"))
                       if l.startswith(prefijo + SEPARADOR) and l.split(SEPARADOR)[3].strip() in limpiar})

    doc_ids = sorted({int(l.split(SEPARADOR)[1]) for l in leer(os.path.join(directorio, "manifiesto.txt"))
                      if l.startswith("DOC" + SEPARADOR) and l.split(SEPARADOR)[3].strip() in limpiar})

    def en(lista):
        return ",".join(str(i) for i in lista)

    # Rutas tal como pueden estar guardadas en la base de datos: con y sin barra inicial.
    rutas_sql = ",".join("'/%s','%s'" % (r.lstrip("/"), r.lstrip("/")) for r in sorted(limpiar)) or "''"

    sql = ["SET NOCOUNT ON;", "SET XACT_ABORT ON;", "BEGIN TRANSACTION;"]
    for i in range(0, len(doc_ids), 1000):
        sql.append(
            "DELETE d FROM TurnoDocumentos d INNER JOIN Turnos t ON t.Id = d.TurnoId "
            "WHERE d.Id IN (%s) AND t.Estado IN (%s);" % (en(doc_ids[i:i + 1000]), estados_sql))
    for tipo, campo in (("RECETA", "RecetaMedicaPath"), ("TARJETON", "TarjetonPath"), ("PDF", "TurnoPdfPath")):
        ids = ids_para(tipo)
        if ids:
            sql.append(
                "UPDATE t SET %s = NULL FROM Turnos t WHERE t.Id IN (%s) AND t.Estado IN (%s);" % (campo, en(ids), estados_sql))
    sql.append("COMMIT;")
    escribir(os.path.join(directorio, "bd-limpiar.sql"), sql)

    # Verificación: no debe quedar nada de lo limpiado
    ver = ["SET NOCOUNT ON;"]
    ver.append("SELECT 'DOCS_RESTANTES' + %r + CAST(COUNT(*) AS varchar) FROM TurnoDocumentos d "
               "INNER JOIN Turnos t ON t.Id = d.TurnoId WHERE t.Estado IN (%s) "
               "AND d.FilePath IN (%s);" % (
                   SEPARADOR, estados_sql,
                   rutas_sql))
    for campo in ("RecetaMedicaPath", "TarjetonPath", "TurnoPdfPath"):
        ver.append("SELECT '%s_RESTANTES%s' + CAST(COUNT(*) AS varchar) FROM Turnos WHERE %s IS NOT NULL "
                   "AND %s IN (%s);" % (
                       campo.upper(), SEPARADOR, campo, campo, rutas_sql))
    escribir(os.path.join(directorio, "bd-verificar.sql"), ver)
    print("%d\t%d\t%d" % (sum(1 for e in estado.values() if e == "BORRADO"),
                          sum(1 for e in estado.values() if e == "AUSENTE"), errores))

def comparar(ruta_antes, ruta_despues):
    antes = set(leer(ruta_antes))
    despues = set(leer(ruta_despues))
    perdidos = sorted(antes - despues)
    if perdidos:
        for p in perdidos[:20]:
            print(p)
        print("PERDIDOS\t%d" % len(perdidos))
        sys.exit(1)
    print("OK\t%d" % len(antes))

def http(muestra):
    for r in leer(muestra):
        url = BASE_URL + urllib.parse.quote(r.strip())
        try:
            with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=20) as resp:
                codigo = resp.status
        except Exception as e:
            codigo = getattr(e, "code", None) or ("ERROR: %s" % e)
        print("%s\t%s" % (codigo, r))

def dividir(ruta_bruto, *pares):
    # Separa el listado de varias carpetas (marcadores __DIR__ / __FIN__) en un archivo por carpeta.
    actual = None
    bloques = {}
    for linea in leer(ruta_bruto):
        if linea.startswith("__DIR__"):
            actual = linea[len("__DIR__"):]
            bloques[actual] = []
        elif linea == "__FIN__":
            actual = None
        elif actual is not None:
            bloques[actual].append(linea)
    for par in pares:
        directorio, salida = par.split(":", 1)
        filas = []
        for linea in bloques.get(directorio, []):
            f = parsear_linea(linea)
            if f:
                filas.append(f)
        escribir(salida, ["%d\t%s" % f for f in filas])

cmds = dict(listar=listar, preparar=preparar, copia=copia,
            marcar=marcar, comparar=comparar, http=http, dividir=dividir, resumen=resumen)

if __name__ == "__main__":
    BASE_URL = os.environ.get("BASE_URL", "")
    cmds[sys.argv[1]](*sys.argv[2:])
