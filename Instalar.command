#!/bin/bash
#
# Capa — compila la app y su widget con las herramientas de Apple y los instala.
#
#   En Terminal, dentro de esta carpeta:   bash Instalar.command
#
#   Opciones:
#     --diagnostico   reúne información para averiguar por qué algo no funciona
#     --vigilar       vuelve a compilar e instalar cada vez que cambia el código
#     --desinstalar   quita la app de este Mac
#
# No necesita Xcode: bastan las "Command Line Tools" de Apple (si faltan, el
# instalador abre la ventana de macOS para descargarlas).

set -uo pipefail
cd "$(dirname "$0")" || exit 1

PROJECT="$PWD"
LOG="$PROJECT/registro.txt"
APP_NAME="Capa"
WIDGET_EXEC="CapaWidget"
WIDGET_ID="com.capawidget.app.widget"
MIN_OS=14
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

say()  { printf '%s\n' "$*"; }
step() { printf '\n▸ %s\n' "$*"; }
fail() { printf '\n✖ %s\n' "$*"; }

# Muestra los errores de compilación y los deja listos para pegarlos en un issue.
show_compile_errors() {
    local file="$1" what="$2"
    cp "$file" "$PROJECT/errores.txt" 2>/dev/null || true
    # El compilador repite cada error varias veces; aquí se deja una sola línea por error.
    local unique
    unique="$(grep -E "^[^[:space:]|].*: error: " "$file" | sort -u)"
    if [[ -z "$unique" ]]; then
        unique="$(grep -E "error" "$file" | sort -u | head -40)"
    fi
    fail "El código de $what no compiló en este Mac ($(printf '%s\n' "$unique" | grep -c "") errores distintos)."
    say ""
    printf '%s\n' "$unique" | head -40
    if command -v pbcopy >/dev/null 2>&1; then
        {
            echo "Capa: error al compilar ($what)"
            echo "macOS $(sw_vers -productVersion) · $(xcrun swiftc --version 2>&1 | head -1)"
            echo ""
            printf '%s\n' "$unique" | head -150
        } | pbcopy
        say ""
        say "Copié la lista de errores al portapapeles (⌘V para pegarla, por ejemplo en un issue del repositorio)."
    fi
    say "El detalle completo quedó en: $PROJECT/errores.txt"
}

# Firma primero el widget (con sus permisos) y después la app que lo contiene.
sign_bundles() {
    local identity="$1" app="$2" appex="$3"
    codesign --force --sign "${identity}" --timestamp=none \
        --entitlements Resources/Widget.entitlements "${appex}" || return 1
    codesign --force --sign "${identity}" --timestamp=none "${app}" || return 1
    return 0
}

build_and_install() {
    say "Capa · instalación · $(date '+%Y-%m-%d %H:%M:%S')"

    local os_version os_major arch
    os_version="$(sw_vers -productVersion)"
    os_major="${os_version%%.*}"
    arch="$(uname -m)"
    say "macOS $os_version ($arch)"
    if (( os_major < MIN_OS )); then
        fail "Capa necesita macOS 14 (Sonoma) o posterior: los widgets de escritorio llegaron con esa versión."
        return 10
    fi

    step "Buscando las herramientas de desarrollo de Apple"
    if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1; then
        fail "Faltan las herramientas de línea de comandos de Apple."
        say "  Se abre una ventana de macOS para instalarlas: son gratis y tardan unos minutos."
        say "  Cuando termine, vuelve a ejecutar este instalador."
        xcode-select --install >/dev/null 2>&1 || true
        return 11
    fi
    say "  $(xcode-select -p)"
    say "  $(xcrun swiftc --version 2>&1 | head -1)"

    local sdk sdk_version sdk_major
    sdk="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null)"
    sdk_version="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null)"
    if [[ -z "$sdk" || ! -d "$sdk" ]]; then
        fail "No encuentro el SDK de macOS. Reinstala las herramientas con: xcode-select --install"
        return 12
    fi
    sdk_major="${sdk_version%%.*}"
    [[ "$sdk_major" =~ ^[0-9]+$ ]] || sdk_major=0

    # Un widget compilado con un SDK más nuevo que el sistema puede cerrarse al
    # arrancar; si hay un SDK de la misma versión que este macOS, se usa ese.
    if (( sdk_major > os_major )); then
        local candidate
        candidate="$(ls -d "$(dirname "$sdk")"/MacOSX"${os_major}"*.sdk 2>/dev/null | sort -V | tail -1)"
        if [[ -n "$candidate" && -d "$candidate" ]]; then
            sdk="$candidate"
            sdk_version="$(/usr/bin/plutil -extract Version raw -o - "$sdk/SDKSettings.json" 2>/dev/null || echo "${os_major}.0")"
            sdk_major="${sdk_version%%.*}"
            [[ "$sdk_major" =~ ^[0-9]+$ ]] || sdk_major="$os_major"
        fi
    fi
    say "  SDK de macOS $sdk_version"
    if (( sdk_major < 14 )); then
        fail "Las herramientas instaladas son antiguas (SDK $sdk_version)."
        say "  Actualízalas en Ajustes del Sistema › General › Actualización de software y vuelve a intentar."
        return 13
    fi

    # Se compila fuera de la carpeta del proyecto: las carpetas sincronizadas con
    # iCloud añaden atributos que la firma de código rechaza.
    local build="${TMPDIR:-/tmp}"
    build="${build%/}/capa-build"
    local app="$build/$APP_NAME.app"
    local appex="$app/Contents/PlugIns/$WIDGET_EXEC.appex"
    rm -rf "$build"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$appex/Contents/MacOS"

    local -a flags
    flags=(-sdk "$sdk" -target "${arch}-apple-macos${MIN_OS}.0" -swift-version 5 -O -parse-as-library)
    if (( sdk_major >= 15 )); then
        flags+=(-D SDK15)
    fi

    step "Compilando la app (tarda alrededor de un minuto)"
    if ! xcrun swiftc "${flags[@]}" -module-name Capa \
            Sources/Shared/*.swift Sources/App/*.swift \
            -o "$app/Contents/MacOS/$APP_NAME" 2> "$build/app.log"; then
        show_compile_errors "$build/app.log" "la app"
        return 20
    fi
    say "  Lista ($(grep -c 'warning:' "$build/app.log" 2>/dev/null || true) avisos del compilador)"

    step "Compilando el widget"
    if ! xcrun swiftc "${flags[@]}" -module-name CapaWidget \
            -application-extension -Xlinker -e -Xlinker _NSExtensionMain \
            Sources/Shared/*.swift Sources/Widget/*.swift \
            -o "$appex/Contents/MacOS/$WIDGET_EXEC" 2> "$build/widget.log"; then
        show_compile_errors "$build/widget.log" "el widget"
        return 21
    fi
    say "  Listo ($(grep -c 'warning:' "$build/widget.log" 2>/dev/null || true) avisos del compilador)"
    cat "$build/app.log" "$build/widget.log" > "$PROJECT/avisos.txt" 2>/dev/null || true
    rm -f "$PROJECT/errores.txt"

    local stamp
    stamp="$(date +%Y%m%d%H%M)"
    cp Resources/App-Info.plist "$app/Contents/Info.plist"
    cp Resources/Widget-Info.plist "$appex/Contents/Info.plist"
    cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
    /usr/bin/plutil -replace CFBundleVersion -string "$stamp" "$app/Contents/Info.plist"
    /usr/bin/plutil -replace CFBundleVersion -string "$stamp" "$appex/Contents/Info.plist"
    printf 'APPL????' > "$app/Contents/PkgInfo"
    xattr -cr "$app" 2>/dev/null || true

    step "Firmando"
    # Se usa el certificado de Apple de este Mac si hay uno (se elige por su huella,
    # para que no haya confusión entre certificados con el mismo nombre). Con
    # CAPA_FIRMA se puede forzar otro; CAPA_FIRMA=- pide la firma local.
    local identity="${CAPA_FIRMA:-}"
    local identity_name="${CAPA_FIRMA:-}"
    if [[ -z "${identity}" ]]; then
        local identity_line
        identity_line="$(security find-identity -v -p codesigning 2>/dev/null \
            | grep -E 'Apple Development|Mac Developer|Developer ID Application' | head -1)"
        identity="$(printf '%s\n' "${identity_line}" | awk '{print $2}')"
        identity_name="$(printf '%s\n' "${identity_line}" | awk -F'"' '{print $2}')"
    fi
    local adhoc=0
    if [[ -z "${identity}" || "${identity}" == "-" ]]; then
        identity="-"
        adhoc=1
        say "  Firma local: este Mac no tiene un certificado de Apple (o se pidió no usarlo)."
    else
        say "  Con el certificado: ${identity_name}"
        say "  Si macOS pide permiso para usar la llave, elige Permitir siempre."
    fi
    if ! sign_bundles "${identity}" "$app" "$appex"; then
        if (( adhoc == 1 )); then
            fail "No pude firmar la app."
            return 30
        fi
        say "  No pude firmar con ese certificado; sigo con la firma local."
        identity="-"
        adhoc=1
        if ! sign_bundles "-" "$app" "$appex"; then
            fail "No pude firmar la app."
            return 31
        fi
    fi
    if ! codesign --verify --deep --strict "$app"; then
        fail "La firma no pasó la verificación."
        return 32
    fi
    local granted
    granted="$(codesign -d --entitlements - "$appex" 2>/dev/null)"
    if [[ "$granted" != *"app-sandbox"* ]]; then
        fail "El widget quedó sin su permiso de aislamiento; macOS no lo cargaría."
        return 33
    fi

    step "Instalando"
    local destination="/Applications"
    if [[ ! -w "$destination" ]]; then
        destination="$HOME/Applications"
        mkdir -p "$destination"
    fi
    local installed="$destination/$APP_NAME.app"
    pkill -x "$APP_NAME" 2>/dev/null || true
    pkill -x "$WIDGET_EXEC" 2>/dev/null || true
    sleep 1
    rm -rf "/Applications/$APP_NAME.app" "$HOME/Applications/$APP_NAME.app" 2>/dev/null || true
    if ! ditto "$app" "$installed"; then
        fail "No pude copiar la app a $destination."
        return 40
    fi
    "$LSREGISTER" -f "$installed" >/dev/null 2>&1 || true
    pluginkit -a "$installed/Contents/PlugIns/$WIDGET_EXEC.appex" >/dev/null 2>&1 || true
    open "$installed"
    sleep 3

    local plugin_line
    plugin_line="$(pluginkit -m -v -i "$WIDGET_ID" 2>/dev/null | head -1)"
    say "  App: $installed"
    if [[ -n "$plugin_line" ]]; then
        say "  Widget registrado en el sistema: $plugin_line"
    else
        say "  El sistema todavía no lista el widget (a veces tarda unos segundos)."
    fi

    say ""
    say "✔ Capa quedó instalada y abierta: busca el ícono de capas en la barra de menús."
    say ""
    say "Qué sigue:"
    say "  1. En la ventana de Capa escribe la dirección IP y el código de acceso de tu"
    say "     impresora (en su pantalla: la IP en Ajustes › Red, el código en Ajustes › Solo LAN) y pulsa Conectar."
    say "     Si macOS pregunta si Capa puede buscar dispositivos en tu red local, elige Permitir."
    say "  2. Clic derecho en el escritorio › Editar widgets › busca «Capa» y arrastra"
    say "     el tamaño que quieras."
    if (( adhoc == 1 )); then
        say ""
        say "Nota: la app quedó con firma local, sin un certificado de Apple."
        say "Algunas versiones de macOS no muestran widgets firmados así. Si «Capa» no aparece"
        say "en la galería, o el widget queda en blanco, mira «Si el widget no aparece» en LEEME.md."
        say "Mientras tanto funciona la tarjeta del escritorio: menú de Capa › Tarjeta en el escritorio."
    fi
    return 0
}

run_once() {
    build_and_install 2>&1 | tee "$LOG"
    return "${PIPESTATUS[0]}"
}

# Quita datos personales del diagnóstico para que se pueda pegar en un sitio
# público: los nombres de los certificados (suelen llevar el correo del Apple ID),
# el identificador de equipo, el nombre de usuario en las rutas y los nombres de
# la impresora y del archivo que se imprime. LC_ALL=C hace que sed trate el texto
# como bytes y no se detenga si algún mensaje del sistema trae caracteres raros.
redact() {
    LC_ALL=C sed -E \
        -e 's/[0-9A-F]{40} "(Apple Development|Apple Distribution|Mac Developer|Developer ID Application|Developer ID Installer)[^"]*"/"\1"/' \
        -e 's/[0-9A-F]{40} "[^"]*"/"(otro certificado)"/' \
        -e 's/(Authority=[^:]+):.*/\1/' \
        -e 's/(TeamIdentifier=)[A-Z0-9]{10}$/\1(oculto)/' \
        -e 's/[A-Z0-9]{10}\.(com\.capawidget)/(oculto).\1/g' \
        -e 's#/Users/[^/ ]+#~#g' \
        -e 's/"(printerName|jobName)":"([^"\\]|\\.)*"/"\1":"(oculto)"/g'
}

# Reúne lo necesario para averiguar por qué el widget o la conexión no funcionan.
# No incluye el código de acceso de la impresora.
diagnose() {
    say "Capa · diagnóstico · $(date '+%Y-%m-%d %H:%M:%S')"
    say "macOS $(sw_vers -productVersion) ($(uname -m))"
    say "Herramientas: $(xcode-select -p 2>&1) · $(xcrun swiftc --version 2>&1 | head -1)"

    local installed="" candidate
    for candidate in "/Applications/$APP_NAME.app" "$HOME/Applications/$APP_NAME.app"; do
        if [[ -d "$candidate" ]]; then
            installed="$candidate"
        fi
    done
    step "Instalación"
    if [[ -z "$installed" ]]; then
        say "  Capa no está instalada."
    else
        say "  $installed"
        codesign -dvv "$installed" 2>&1 | grep -E "^(Identifier|Authority|TeamIdentifier|Signature|CodeDirectory)" | sed 's/^/  /'
        say "  Permisos del widget:"
        codesign -d --entitlements - "$installed/Contents/PlugIns/$WIDGET_EXEC.appex" 2>/dev/null | sed 's/^/    /'
    fi

    step "Certificados de firma en este Mac"
    security find-identity -v -p codesigning 2>&1 | sed 's/^/  /'

    step "Procesos"
    pgrep -lx "$APP_NAME" | sed 's/^/  /' || true
    pgrep -lx "$WIDGET_EXEC" | sed 's/^/  /' || true

    step "Registro del widget en el sistema"
    pluginkit -m -v -i "$WIDGET_ID" 2>&1 | sed 's/^/  /'

    step "Datos compartidos con el widget"
    ls -lan "$HOME/Library/Application Support/Capa/Shared" 2>&1 | sed 's/^/  /'
    if [[ -f "$HOME/Library/Application Support/Capa/Shared/estado.json" ]]; then
        say "  estado.json: $(cat "$HOME/Library/Application Support/Capa/Shared/estado.json")"
    fi

    step "Mensajes recientes del sistema (últimos 10 minutos)"
    log show --last 10m --style compact \
        --predicate '(process == "chronod" OR process == "pkd" OR process == "CapaWidget" OR process == "Capa") AND eventMessage CONTAINS[c] "capa"' \
        2>/dev/null | tail -70 | sed 's/^/  /'
}

sources_signature() {
    find Sources Resources -type f -exec stat -f '%m %z %N' {} + 2>/dev/null | sort | shasum | cut -d' ' -f1
}

case "${1:-}" in
    --diagnostico)
        diagnose 2>&1 | redact | tee "$PROJECT/diagnostico.txt"
        if command -v pbcopy >/dev/null 2>&1; then
            pbcopy < "$PROJECT/diagnostico.txt"
            say ""
            say "Copié el diagnóstico al portapapeles (⌘V para pegarlo, por ejemplo en un issue del repositorio)."
        fi
        say "Oculté los nombres de tus certificados, tu usuario y los nombres de la impresora y del archivo."
        say "Aun así, léelo antes de publicarlo."
        ;;
    --desinstalar)
        pkill -x "$APP_NAME" 2>/dev/null || true
        pkill -x "$WIDGET_EXEC" 2>/dev/null || true
        for candidate in "/Applications/$APP_NAME.app" "$HOME/Applications/$APP_NAME.app"; do
            if [[ -d "$candidate" ]]; then
                pluginkit -r "$candidate/Contents/PlugIns/$WIDGET_EXEC.appex" >/dev/null 2>&1 || true
                rm -rf "$candidate"
                say "Quité $candidate"
            fi
        done
        say "Los ajustes y las fotos siguen en ~/Library/Application Support/Capa; bórralos si no los quieres."
        ;;
    --vigilar)
        say "Modo ajustes: compilo e instalo cada vez que cambia el código."
        say "Deja esta ventana abierta; ciérrala (o pulsa Control-C) para terminar."
        last=""
        while true; do
            current="$(sources_signature)"
            if [[ "$current" != "$last" ]]; then
                # Espera a que los archivos terminen de copiarse antes de compilar.
                sleep 3
                settled="$(sources_signature)"
                if [[ "$settled" == "$current" ]]; then
                    run_once
                    say ""
                    say "— Esperando cambios… —"
                    last="$settled"
                fi
            fi
            sleep 4
        done
        ;;
    *)
        run_once
        exit $?
        ;;
esac
