#!/usr/bin/env bash
# Ejecuta una prueba de integración en un iPhone físico y se recupera sola del
# atasco de arranque del tooling (Flutter + Xcode con un iOS más nuevo que el
# Xcode): tras instalar, a veces el servicio Dart nunca aparece y un relanzamiento
# con el mismo binario sí funciona. Aquí ese relanzamiento es automático.
#
# Uso:
#   YEGAMO_DEVICE_ID=<id> YEGAMO_API_BASE_URL=<https://…> tool/device_test.sh [target.dart]
# Capturas/informe: $YEGAMO_SHOTS_DIR (por defecto build/device_shots).
# La app queda instalada entre rondas (se conservan permisos y confianza).
set -u

DEVICE="${YEGAMO_DEVICE_ID:?define YEGAMO_DEVICE_ID (flutter devices)}"
# Usa el SDK fijado por fvm cuando existe; así no depende del PATH del shell.
if [ -z "${FLUTTER_BIN:-}" ]; then
  if [ -x "$(dirname "$0")/../.fvm/flutter_sdk/bin/flutter" ]; then
    FLUTTER_BIN="$(cd "$(dirname "$0")/.." && pwd)/.fvm/flutter_sdk/bin/flutter"
  else
    FLUTTER_BIN="flutter"
  fi
fi
API="${YEGAMO_API_BASE_URL:?define YEGAMO_API_BASE_URL (túnel o IP local)}"
TARGET="${1:-integration_test/device_real_flow_test.dart}"
BUNDLE_ID="${YEGAMO_BUNDLE_ID:-com.example.yegamoApp}"
MAX_ATTEMPTS="${YEGAMO_MAX_ATTEMPTS:-4}"
CONNECT_TIMEOUT="${YEGAMO_CONNECT_TIMEOUT:-90}"   # s tras "Installing and launching"
LOG_DIR="${YEGAMO_LOG_DIR:-build/device_logs}"
export YEGAMO_SHOTS_DIR="${YEGAMO_SHOTS_DIR:-build/device_shots}"

cd "$(dirname "$0")/.." || exit 2
mkdir -p "$LOG_DIR" "$YEGAMO_SHOTS_DIR"

# 1) Comprobaciones previas: fallar rápido en lugar de esperar minutos.
if ! curl -fsS -m 20 -o /dev/null "$API/v1/health"; then
  echo "ERROR: la API no responde en $API/v1/health (¿túnel caído?)." >&2
  exit 3
fi
# Comprueba este dispositivo concreto (no «cualquiera conectado»).
if ! xcrun devicectl device info details --device "$DEVICE" >/dev/null 2>&1; then
  echo "ERROR: el dispositivo $DEVICE no está conectado/desbloqueado." >&2
  exit 4
fi

terminate_app() {
  local pid
  pid=$(xcrun devicectl device info processes --device "$DEVICE" 2>/dev/null \
        | grep "Runner.app/Runner" | awk '{print $1}' | head -1)
  [ -n "$pid" ] && xcrun devicectl device process terminate --device "$DEVICE" --pid "$pid" >/dev/null 2>&1
}

kill_tree() {
  local pid="$1"
  pkill -P "$pid" 2>/dev/null
  kill "$pid" 2>/dev/null
}

attempt=1
while [ "$attempt" -le "$MAX_ATTEMPTS" ]; do
  LOG="$LOG_DIR/drive_attempt${attempt}.log"
  : > "$LOG"
  terminate_app
  echo "== intento $attempt/$MAX_ATTEMPTS ($(date +%H:%M:%S))"
  # --keep-app-running: por defecto `flutter drive` DESINSTALA la app al terminar,
  # lo que borra permisos y la confianza del desarrollador y convierte cada ronda
  # en una instalación nueva (primer arranque lento/atascado). Así se conserva.
  "$FLUTTER_BIN" drive --profile --keep-app-running \
    --driver=test_driver/integration_driver.dart --target="$TARGET" -d "$DEVICE" \
    --dart-define=YEGAMO_ENV=development --dart-define=YEGAMO_DEMO_DATA=false \
    --dart-define=YEGAMO_REAL_MAP=true --dart-define=YEGAMO_API_BASE_URL="$API" \
    >"$LOG" 2>&1 &
  PID=$!

  launch_started=0
  waited=0
  status=running
  while kill -0 "$PID" 2>/dev/null; do
    if grep -q "Connected to Flutter application" "$LOG"; then status=connected; break; fi
    if [ "$launch_started" -eq 0 ] && grep -q "Installing and launching" "$LOG"; then
      launch_started=1; waited=0
    fi
    if [ "$launch_started" -eq 1 ] && [ "$waited" -ge "$CONNECT_TIMEOUT" ]; then
      status=stalled; break
    fi
    sleep 3
    [ "$launch_started" -eq 1 ] && waited=$((waited + 3))
  done

  if [ "$status" = "stalled" ]; then
    echo "   atasco de arranque (sin conexión tras ${CONNECT_TIMEOUT}s): relanzando"
    kill_tree "$PID"; wait "$PID" 2>/dev/null
    attempt=$((attempt + 1)); continue
  fi
  if [ "$status" = "connected" ]; then
    echo "   conectado (intento $attempt); ejecutando la prueba…"
    wait "$PID"; code=$?
    echo "   flutter drive terminó con código $code"
    cp "$LOG" "$LOG_DIR/last_drive.log"
    terminate_app   # se cierra, NO se desinstala
    exit "$code"
  fi
  # El proceso terminó solo sin conectar (p. ej. fallo de compilación o instalación).
  wait "$PID"; code=$?
  if grep -qE "Waiting for .* to connect|Could not run build|No valid code signing" "$LOG"; then
    echo "   fallo no recuperable por relanzamiento (ver $LOG)" >&2
    exit "$code"
  fi
  attempt=$((attempt + 1))
done

echo "ERROR: no se logró conectar tras $MAX_ATTEMPTS intentos (ver $LOG_DIR)." >&2
exit 5
