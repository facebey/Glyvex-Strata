#!/usr/bin/env bash
# GLYVEX-BUILD-SM86.sh — compilacion PROPIA del motor Glyvex (strata + strata-vision)
# CUDA 13.0, SOLO sm_86 (RTX 3090). No toca ni usa el empaquetado de terminal/engine/:
# el resultado va a terminal/engine-own/ para comparativa A/B contra el binario upstream.
#
# Receta: la misma del preset upstream "cuda-compile" (engine/CMakePresets.json) y la
# del build de vision ya probado en esta maquina (terminal/build-vision), pero con la
# lista de arquitecturas recortada a 86. Incluye nuestro parche propio del reader de
# vision (own_reader.cpp diagnostico, rama fix/vision-diagnostico-0233).
#
# Uso:  cd /LLM/Proyectos/Strata && ./GLYVEX-BUILD-SM86.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
CUDA_HOME="/usr/local/cuda-13.0"
NVCC="$CUDA_HOME/bin/nvcc"
JOBS="$(nproc)"
OUT="$ROOT/terminal/engine-own"
ENGINE_BUILD="$ROOT/engine/build-glyvex-cuda13-sm86"
VISION_BUILD="$ROOT/terminal/build-vision-glyvex"

[ -x "$NVCC" ] || { echo "NVCC no encontrado en $NVCC"; exit 1; }
echo "== Glyvex build propio: CUDA 13.0, archs=86, jobs=$JOBS"
echo "== rama git: $(cd "$ROOT" && git branch --show-current) @ $(cd "$ROOT" && git rev-parse --short HEAD)"

# ---------- [1/3] motor strata (sm_86 exclusivo) ----------
echo "[1/3] configurando engine (build dir: $ENGINE_BUILD)"
cmake -S "$ROOT/engine" -B "$ENGINE_BUILD" \
  -DCMAKE_BUILD_TYPE=Release \
  -DSTRATA_ENABLE_CUDA=ON \
  -DSTRATA_BUILD_TESTS=OFF \
  -DSTRATA_NATIVE_EXPERTS=ON \
  -DSTRATA_Q6K_EXPERTS=ON \
  -DSTRATA_BUILD_HY4_FLASH=ON \
  -DSTRATA_EXPERIMENTAL_SM60=OFF \
  -DSTRATA_PORTABLE=ON \
  -DCMAKE_CUDA_COMPILER="$NVCC" \
  -DCMAKE_CUDA_ARCHITECTURES="86-real"
echo "[1/3] compilando target strata..."
cmake --build "$ENGINE_BUILD" --target strata -j "$JOBS"

# ---------- [2/3] strata-vision (nuestro reader con diagnostico) ----------
echo "[2/3] configurando strata-vision (build dir: $VISION_BUILD)"
GEN="Unix Makefiles"
command -v ninja >/dev/null 2>&1 && GEN="Ninja"
cmake -S "$ROOT/terminal/tools/vision" -B "$VISION_BUILD" -G "$GEN" \
  -DCMAKE_BUILD_TYPE=Release \
  -DSTRATA_PORTABLE=OFF \
  -DCMAKE_CUDA_COMPILER="$NVCC" \
  -DCMAKE_CUDA_ARCHITECTURES=86
echo "[2/3] compilando target strata-vision..."
cmake --build "$VISION_BUILD" --target strata-vision -j "$JOBS"

# ---------- [3/3] staging + checksums ----------
echo "[3/3] dejando los binarios en $OUT"
mkdir -p "$OUT"
ENGINE_BIN="$(find "$ENGINE_BUILD" -type f -name strata -executable | head -1)"
VISION_BIN="$(find "$VISION_BUILD" -type f -name strata-vision -executable | head -1)"
[ -n "$ENGINE_BIN" ] || { echo "no se encontro el binario strata en $ENGINE_BUILD"; exit 1; }
[ -n "$VISION_BIN" ] || { echo "no se encontro strata-vision en $VISION_BUILD"; exit 1; }
cp -v "$ENGINE_BIN" "$OUT/strata"
cp -v "$VISION_BIN" "$OUT/strata-vision"
echo "-- versiones --"
"$OUT/strata" --version 2>/dev/null | head -2 || true
echo "-- sha256 / tamano (comparar contra terminal/engine/engine-component.json) --"
sha256sum "$OUT/strata" "$OUT/strata-vision"
ls -la "$OUT"

cat <<'EOF'

-- para correr la comparativa A/B (siempre con GO de Fabian) --
  cp terminal/strata-iq3_xxs-vision.json terminal/strata-iq3_xxs-vision.json.bak-own-ab
  # en el JSON:   "exe":        -> "/LLM/Proyectos/Strata/terminal/engine-own/strata"
  #               "vision.exe": -> "/LLM/Proyectos/Strata/terminal/engine-own/strata-vision"
  sudo systemctl restart strata-vision.service
  # medir con el metodo de siempre (journal 'done: ... tok/s ... hit', ventana comparada)
  # volver al empaquetado: restaurar el .bak y restart.
  # Si el servicio no resuelve las librerias CUDA propias:
  #   anadir al JSON "env": {"LD_LIBRARY_PATH": "/usr/local/cuda-13.0/lib64"}
EOF
