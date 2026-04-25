#!/usr/bin/env bash
# =============================================================================
#  install_php_zip.sh
#  Automatiza la instalación de la extensión ZIP de PHP en contenedores Docker
#  que corren sobre distribuciones Debian/Ubuntu antiguas (EOL).
#
#  Uso directo :  bash install_php_zip.sh
#  Uso remoto  :  curl -fsSL https://tu-repo/install_php_zip.sh | bash
# =============================================================================

# -----------------------------------------------------------------------------
# CONSTANTES Y COLORES
# -----------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

# -----------------------------------------------------------------------------
# HELPERS DE IMPRESIÓN
# -----------------------------------------------------------------------------
info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
error()   { echo -e "${RED}[ERROR]${RESET} $*" >&2; }
header()  { echo -e "\n${BOLD}${CYAN}==> $*${RESET}"; }

# -----------------------------------------------------------------------------
# die() — Termina el flujo del script de forma segura.
#
#   El comportamiento cambia según cómo se invoca el script:
#
#   • "bash script.sh" o "curl | bash"
#     Corre en un subshell → 'exit 1' solo cierra ese subshell.
#     La terminal del usuario no se ve afectada.
#
#   • ". script.sh" (source)
#     Corre en el shell actual → 'exit 1' cerraría la terminal.
#     En su lugar usamos 'return 1' para salir únicamente de main().
#
#   La detección se hace comparando $0 con "bash"/"sh": cuando el script
#   es sourced, $0 es el nombre del shell interactivo, no el del script.
# -----------------------------------------------------------------------------
die() {
    error "$*"
    # Si el script está siendo ejecutado con source (. script.sh),
    # $0 será algo como "-bash" o "bash" (el shell padre), no la ruta del script.
    if [[ "$0" == *"bash"* || "$0" == *"sh"* ]] && \
       [[ "$0" != *"install_php_zip"* ]]; then
        # Modo source → salir de main() sin cerrar la terminal.
        return 1
    else
        # Modo subshell → salir del proceso normalmente.
        exit 1
    fi
}

# -----------------------------------------------------------------------------
# main() — Toda la lógica del script vive aquí.
#
#   Encapsular en main() es lo que permite usar 'return' en die() para
#   abortar el flujo sin afectar al shell padre cuando se usa source.
# -----------------------------------------------------------------------------
main() {

# Activar modo estricto DENTRO de main() solamente.
# Nota: 'set -e' en modo source afecta al shell padre, por eso lo acotamos.
#set -euo pipefail

# -----------------------------------------------------------------------------
# PASO 1 — VERIFICAR DISTRIBUCIÓN DEL HOST
#   Solo se admiten sistemas que cuenten con apt o apt-get (Debian/Ubuntu).
#   Cualquier otra distribución no es compatible y se aborta el flujo.
# -----------------------------------------------------------------------------
header "Verificando distribución del sistema host"

if ! command -v apt-get &>/dev/null && ! command -v apt &>/dev/null; then
    die "Este script requiere apt/apt-get (Debian/Ubuntu). \
Distribución no compatible. Abortando."
fi

success "Distribución compatible detectada (apt/apt-get disponible)."

# -----------------------------------------------------------------------------
# PASO 2 — VERIFICAR QUE DOCKER ESTÁ DISPONIBLE EN EL HOST
# -----------------------------------------------------------------------------
header "Verificando disponibilidad de Docker"

if ! command -v docker &>/dev/null; then
    die "Docker no está instalado o no se encuentra en el PATH. Abortando."
fi

success "Docker encontrado: $(docker --version)"

# -----------------------------------------------------------------------------
# PASO 3 — LISTAR CONTENEDORES ACTIVOS
#   Si el comando falla por permisos, se solicita la contraseña sudo y se
#   reintenta. Si aún así falla, se aborta.
# -----------------------------------------------------------------------------
header "Listando contenedores Docker en ejecución"

# Función auxiliar: ejecuta docker ps con o sin sudo según sea necesario.
run_docker_ps() {
    docker ps --format '{{.Names}}' 2>/dev/null
}

run_docker_ps_sudo() {
    info "Intentando con sudo (se solicitará contraseña si es necesario)..."
    sudo docker ps --format '{{.Names}}' 2>/dev/null
}

# Intentar sin sudo primero; si falla por permisos, reintentar con sudo.
if ! ALL_CONTAINERS=$(run_docker_ps); then
    warn "Sin permisos para ejecutar 'docker ps'. Reintentando con sudo..."
    if ! ALL_CONTAINERS=$(run_docker_ps_sudo); then
        die "No se pudo listar los contenedores Docker incluso con sudo. \
Verifica que el usuario pertenece al grupo 'docker' o tiene permisos sudo."
    fi
    # Si llegamos aquí, sudo funciona: definir alias para futuros comandos docker.
    DOCKER_CMD="sudo docker"
else
    DOCKER_CMD="docker"
fi

info "Contenedores activos encontrados:"
echo "$ALL_CONTAINERS" | sed 's/^/         /'

# -----------------------------------------------------------------------------
# PASO 4 — FILTRAR CONTENEDORES CUYO NOMBRE CONTENGA "php"
# -----------------------------------------------------------------------------
header "Filtrando contenedores con 'php' en el nombre"

# grep -i → insensible a mayúsculas; || true → evita que set -e aborte si no hay resultados.
PHP_CONTAINERS=$(echo "$ALL_CONTAINERS" | grep -i "php" || true)

if [[ -z "$PHP_CONTAINERS" ]]; then
    die "No se encontró ningún contenedor con 'php' en el nombre. \
Asegúrate de que el contenedor esté en ejecución y vuelve a intentarlo."
fi

# Convertir la lista en un array indexado para facilitar la selección.
mapfile -t PHP_ARRAY <<< "$PHP_CONTAINERS"
PHP_COUNT=${#PHP_ARRAY[@]}

# -----------------------------------------------------------------------------
# PASO 5 — SELECCIÓN DEL CONTENEDOR OBJETIVO
#   • 1 resultado  → se selecciona automáticamente.
#   • N resultados → se presenta un menú numerado para que el usuario elija.
# -----------------------------------------------------------------------------
header "Selección del contenedor PHP"

if [[ $PHP_COUNT -eq 1 ]]; then
    SELECTED_CONTAINER="${PHP_ARRAY[0]}"
    info "Un único contenedor PHP encontrado. Seleccionando automáticamente: ${BOLD}${SELECTED_CONTAINER}${RESET}"
else
    echo -e "Se encontraron ${BOLD}${PHP_COUNT}${RESET} contenedores PHP. Selecciona uno:\n"
    for i in "${!PHP_ARRAY[@]}"; do
        echo -e "  ${BOLD}${i}${RESET}: ${PHP_ARRAY[$i]}"
    done
    echo ""

    while true; do
        read -rp "Ingresa el número del contenedor [0-$((PHP_COUNT - 1))]: " USER_CHOICE

        # Validar que la entrada es un número dentro del rango válido.
        if [[ "$USER_CHOICE" =~ ^[0-9]+$ ]] && \
           [[ "$USER_CHOICE" -ge 0 ]] && \
           [[ "$USER_CHOICE" -lt "$PHP_COUNT" ]]; then
            SELECTED_CONTAINER="${PHP_ARRAY[$USER_CHOICE]}"
            break
        else
            warn "Opción inválida. Por favor ingresa un número entre 0 y $((PHP_COUNT - 1))."
        fi
    done
fi

success "Contenedor seleccionado: ${BOLD}${SELECTED_CONTAINER}${RESET}"

# -----------------------------------------------------------------------------
# PASO 6 — CONSTRUIR EL SCRIPT INTERNO QUE SE EJECUTARÁ DENTRO DEL CONTENEDOR
#
#   En lugar de encadenar múltiples 'docker exec', generamos un único script
#   bash y lo pasamos en una sola ejecución. Esto evita problemas de TTY
#   cuando el script se usa con "curl | bash" (sin terminal interactivo).
#
#   El script interno realiza, en orden:
#     6a. Reemplazar /etc/apt/sources.list con los repositorios archivados.
#     6b. Ejecutar apt-get update (o apt update como fallback).
#     6c. Instalar libzip-dev y zlib1g-dev.
#     6d. Compilar e instalar la extensión zip con docker-php-ext-install.
#     6e. Verificar que 'php -m | grep zip' devuelve resultado.
# -----------------------------------------------------------------------------
header "Preparando script de instalación para el contenedor"

# Heredoc asignado a variable: el contenido se ejecutará dentro del contenedor.
INNER_SCRIPT=$(cat <<'INNER_EOF'
#!/bin/bash
# Script interno — se ejecuta DENTRO del contenedor Docker.
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

info()    { echo -e "${CYAN}[CONTENEDOR][INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[CONTENEDOR][OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[CONTENEDOR][WARN]${RESET}  $*"; }
die()     { echo -e "${RED}[CONTENEDOR][ERROR]${RESET} $*" >&2; exit 1; }

# ── 6a. Actualizar /etc/apt/sources.list ─────────────────────────────────────
echo ""
info "Reemplazando /etc/apt/sources.list con repositorios archivados de Debian..."

SOURCES_FILE="/etc/apt/sources.list"

# Crear el directorio si por alguna razón no existiera.
mkdir -p "$(dirname "$SOURCES_FILE")"

cat > "$SOURCES_FILE" <<'SOURCES_EOF'
deb http://archive.debian.org/debian/ buster main contrib non-free
deb http://archive.debian.org/debian-security buster/updates main contrib non-free
SOURCES_EOF

# Verificar que el fichero fue escrito correctamente.
if [[ ! -s "$SOURCES_FILE" ]]; then
    die "No se pudo escribir $SOURCES_FILE. Verifica los permisos del contenedor."
fi

success "sources.list actualizado correctamente."
echo ""
info "Contenido de $SOURCES_FILE:"
cat "$SOURCES_FILE" | sed 's/^/    /'

# ── 6b. apt-get update / apt update ──────────────────────────────────────────
echo ""
info "Ejecutando update de repositorios (ignorando fechas de expiración)..."

APT_UPDATE_FLAGS="-o Acquire::Check-Valid-Until=false"

if command -v apt-get &>/dev/null; then
    APT_BIN="apt-get"
elif command -v apt &>/dev/null; then
    APT_BIN="apt"
else
    die "No se encontró apt ni apt-get dentro del contenedor. \
¿Es realmente una imagen Debian/Ubuntu?"
fi

info "Usando: ${APT_BIN}"

# shellcheck disable=SC2086
if ! $APT_BIN update $APT_UPDATE_FLAGS -q; then
    die "Falló el update de repositorios. Revisa la conectividad del contenedor \
o el contenido de sources.list."
fi

success "Repositorios actualizados."

# ── 6c. Instalar dependencias ─────────────────────────────────────────────────
echo ""
info "Instalando dependencias: libzip-dev, zlib1g-dev..."

if ! $APT_BIN install -y libzip-dev zlib1g-dev -q; then
    die "No se pudieron instalar las dependencias. \
Revisa el output de apt para más detalles."
fi

success "Dependencias instaladas correctamente."

# ── 6d. Compilar e instalar extensión zip ────────────────────────────────────
echo ""
info "Compilando e instalando extensión PHP zip (puede tardar unos minutos)..."

if ! command -v docker-php-ext-install &>/dev/null; then
    die "'docker-php-ext-install' no está disponible. \
Este script está diseñado para imágenes oficiales Docker de PHP."
fi

if ! docker-php-ext-install zip; then
    die "Falló la instalación de la extensión zip. \
Revisa el output de compilación para identificar el error."
fi

success "Extensión zip compilada e instalada."

# ── 6e. Verificar instalación ─────────────────────────────────────────────────
echo ""
info "Verificando que la extensión zip está cargada en PHP..."

if php -m 2>/dev/null | grep -qi "^zip$"; then
    success "✔  La extensión ZIP de PHP está instalada y activa."
else
    die "La extensión zip NO aparece en 'php -m'. \
Puede ser necesario reiniciar el servidor web manualmente dentro del contenedor."
fi

# ── 6f. Recargar Apache (si está disponible) ──────────────────────────────────
echo ""
info "Intentando recargar Apache (no crítico si no está presente)..."

if command -v apache2ctl &>/dev/null; then
    apache2ctl graceful && success "Apache recargado correctamente." \
        || warn "No se pudo recargar Apache. Reinícialo manualmente si es necesario."
elif command -v service &>/dev/null && service apache2 status &>/dev/null 2>&1; then
    service apache2 reload && success "Apache recargado correctamente." \
        || warn "No se pudo recargar Apache. Reinícialo manualmente si es necesario."
else
    warn "Apache no detectado o no está corriendo. Omitiendo recarga."
fi

echo ""
echo -e "${GREEN}${BOLD}============================================================${RESET}"
echo -e "${GREEN}${BOLD}  Instalación completada con éxito en el contenedor.        ${RESET}"
echo -e "${GREEN}${BOLD}============================================================${RESET}"
echo ""
echo -e "${YELLOW}NOTA:${RESET} Estos cambios ${BOLD}no persisten${RESET} si el contenedor es destruido"
echo -e "y recreado. Para una solución permanente, incorpora los pasos"
echo -e "al Dockerfile de la imagen."
echo ""
INNER_EOF
)

# -----------------------------------------------------------------------------
# PASO 7 — EJECUTAR EL SCRIPT INTERNO DENTRO DEL CONTENEDOR
#
#   Pasamos el script generado via stdin a 'docker exec'. Esto funciona tanto
#   con terminal interactivo como en modo "curl | bash" (sin TTY).
# -----------------------------------------------------------------------------
header "Ejecutando instalación dentro del contenedor: ${BOLD}${SELECTED_CONTAINER}${RESET}"

echo ""
echo -e "${YELLOW}Los siguientes pasos se ejecutarán DENTRO del contenedor:${RESET}"
echo -e "  • Reemplazar /etc/apt/sources.list"
echo -e "  • Actualizar repositorios (archive.debian.org)"
echo -e "  • Instalar libzip-dev y zlib1g-dev"
echo -e "  • Compilar e instalar extensión PHP zip"
echo -e "  • Verificar la instalación"
echo ""

# Pasar el script interno como stdin al shell del contenedor.
# La bandera -i (sin -t) permite que funcione en pipelines sin TTY.
if echo "$INNER_SCRIPT" | $DOCKER_CMD exec -i "$SELECTED_CONTAINER" bash; then
    echo ""
    success "Script ejecutado exitosamente en '${SELECTED_CONTAINER}'."
else
    echo ""
    die "Algo salió mal durante la ejecución dentro del contenedor. \
Revisa el output anterior para más detalles."
fi

# Fin de main()
}

# -----------------------------------------------------------------------------
# PUNTO DE ENTRADA
#   Se llama a main() en lugar de tener el código suelto, lo que garantiza
#   que 'return' en die() funcione correctamente en modo source.
# -----------------------------------------------------------------------------
main "$@"
