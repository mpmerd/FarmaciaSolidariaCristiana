# Limpieza de documentos de turnos en Somee (liberar espacio)

Guía para usar `scripts/cleanup-rejected-turno-docs.sh` (+ su ayudante
`scripts/cleanup-rejected-turno-docs.py`), que borra de la web de Somee los archivos
(imágenes y PDFs) de los turnos, junto con sus registros en la base de datos, para
no llegar al límite de 4 GB del plan de Somee.

## Cuándo usarlo

- Cuando el panel de Somee muestre poco espacio libre en la web.
- Lo habitual será 1 o 2 veces al año. Primero `medir`, luego decidir.
- Los turnos Rechazados y Cancelados ya no necesitan sus documentos: se borran sin más.
- Los documentos de turnos Completados **no** se borran por defecto, porque antes hay
  que confirmar que ya están importados en las fichas de los pacientes (la importación
  es manual). Solo se han borrado, por ahora, los PDFs de los Completados.

## Requisitos

- macOS con `sqlcmd` (go-sqlcmd), `lftp`, `python3` y `curl` instalados (`brew install sqlcmd lftp`).
- Contraseña de SQL Server de Somee: el usuario `maikelpelaez_SQLLogin_1`; la contraseña
  está en `pwd` de `DefaultConnection` en `FarmaciaSolidariaCristiana/appsettings.json`.
- Contraseña FTP: la de la cuenta de Somee.
- Las contraseñas se piden por pantalla en cada ejecución y no se guardan.

## Comandos

### 1) Medir (solo lectura, no cambia nada)

```bash
./scripts/cleanup-rejected-turno-docs.sh medir
```

Muestra cuántos turnos, documentos y peso hay por estado, el espacio por carpeta del
servidor, los archivos del servidor sin registro en la base de datos, y una estimación
del peso de los PDFs (muestra de 30). Deja un `informe.txt` en la carpeta de trabajo
(`~/.farmacia-cleanup-docs/<fecha-hora>/`).

### 2) Borrar documentos de Rechazados y Cancelados

```bash
./scripts/cleanup-rejected-turno-docs.sh ejecutar --sin-copia
```

- Borra los archivos de `wwwroot/uploads/turnos/` de turnos en estado Rechazado o
  Cancelado, y sus filas en `TurnoDocumentos`.
- Limpia los campos antiguos `RecetaMedicaPath` y `TarjetonPath` de esos turnos.
- **No toca los PDFs de turno** (se quedan los de Aprobado, Completado y Cancelado).
- No borra nada hasta escribir `ELIMINAR` en la confirmación.
- `--sin-copia` omite la copia local previa. Sin esa bandera, el script descarga primero
  los archivos a tu Mac como respaldo (puede tardar más de una hora con muchos archivos).

### 3) Borrar solo los PDFs de los Completados

```bash
./scripts/cleanup-rejected-turno-docs.sh ejecutar --estados Completado --solo-pdfs --sin-copia
```

- Borra únicamente los PDFs de `wwwroot/pdfs/turnos/` de turnos Completados y deja en
  blanco su `TurnoPdfPath`. No toca los documentos de esos turnos ni ningún otro archivo.
- Quien intente abrir el PDF de un turno completado después verá que "no está disponible".

### Otras opciones

| Opción | Efecto |
|---|---|
| `--estados Rechazado,Cancelado` | Estados a limpiar (por defecto). Permitidos: `Rechazado`, `Cancelado`, `Completado`. Nunca `Pendiente` ni `Aprobado`. |
| `--con-pdfs` | Incluye los PDFs de turno de los estados elegidos (junto con sus documentos). |
| `--solo-pdfs` | Solo los PDFs, sin documentos ni campos antiguos. |
| `--sin-copia` | No descarga copia local antes de borrar (más rápido; el borrado no se puede deshacer). |
| `--dir CARPETA` | Carpeta base de trabajo (por defecto `~/.farmacia-cleanup-docs`). |

## Qué garantiza el script

- Lista de borrado construida **solo desde la base de datos** (rutas `wwwroot/uploads/turnos/`
  o `wwwroot/pdfs/turnos/`); cualquier ruta fuera de esas dos carpetas se descarta.
- **Nunca toca:** `wwwroot/android` (tienda de APKs de la app MAUI), documentos de
  pacientes (`patient-documents`), patrocinadores, decoraciones, ni los turnos en estados
  no elegidos. Rechazado y Cancelado son estados finales (no pueden volver atrás).
- Antes de borrar guarda una "foto" de las referencias protegidas y las vuelve a consultar
  al final; si algo se perdió, lo avisa. También comprueba por HTTP que documentos de
  otros turnos sigan accesibles.
- Si un archivo no se puede borrar (error `550`), su fila se conserva en la base de datos;
  repetir el comando completa lo que falte. Si se corta la ejecución a mitad, repetirla
  la completa (es idempotente).
- Si se interrumpe durante la copia local, no se ha borrado nada todavía.

## Resultados reales (17 dic 2026)

- Paso 1: 2992 documentos de Rechazados/Cancelados + 7 recetas/tarjetones antiguos
  (575 MB) → quedaron 2 GB libres.
- Paso 2: 1399 PDFs de turnos Completados (≈863 MB) → quedaron 3 GB libres.
- Quedan sin tocar por decisión: documentos de Completados (~556 MB), PDFs de Aprobados
  (~168) y Cancelados (~319).

## Posibles pasadas futuras

- **PDFs de Cancelados y Aprobados:** solo si se decide que ya no hacen falta
  (`ejecutar --estados Cancelado,Aprobado --solo-pdfs` o medir antes).
- **Documentos de Completados (~556 MB):** antes hay que comprobar que cada documento
  ya tiene copia en la ficha del paciente (la importación es manual y la búsqueda de
  documentos para importar solo cubre turnos Aprobados). Hacerlo sin esa comprobación
  perdería recetas de pacientes que no se importaron.

## Duración y cuidados

- El borrado hace una operación por archivo: 15–30 minutos para ~1400–3000 archivos.
  No cerrar la terminal ni dejar dormir el Mac durante la ejecución.
- Las carpetas de trabajo (`~/.farmacia-cleanup-docs/<fecha-hora>/`) guardan el respaldo
  de las filas borradas de la base de datos (y la copia local si no se usó `--sin-copia`).
  Borrarlas cuando ya no hagan falta.
- Al pegar contraseñas en la terminal de Mac se usa Cmd+V; al escribirlas no se ve nada
  en pantalla y se termina con Enter. Si el FTP responde `530 User cannot log in`,
  revisar la contraseña de la cuenta de Somee.

## Problemas conocidos (ya resueltos, por si reaparecen)

- Los listados del FTP salen en otra codificación cuando el nombre lleva tilde; el
  script lo maneja.
- El listado con tamaños (`ls -l`) puede tardar muchísimo en Somee (pide el tamaño de
  cada archivo por separado); el script lista solo nombres y toma los tamaños de la
  base de datos o de una muestra de 30 archivos.
- La carpeta `wwwroot/android` no aparece por FTP en la ruta esperada; no afecta, porque
  el script no la toca.
