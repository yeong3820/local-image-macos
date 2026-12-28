#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VENV_PY="${ROOT_DIR}/engine/.venv/bin/python"
MODEL_DIR="${LOCAL_IMAGE_MODEL_DIR:-/Volumes/sub drive/models/image-mlx}"
OUTPUT_DIR="${LOCAL_IMAGE_OUTPUT_DIR:-${ROOT_DIR}/outputs}"
HOST="${LOCAL_IMAGE_HOST:-127.0.0.1}"
PORT="${LOCAL_IMAGE_PORT:-8120}"
IDLE_TTL="${LOCAL_IMAGE_IDLE_TTL:-300}"
CACHE_LIMIT_GB="${LOCAL_IMAGE_MLX_CACHE_LIMIT_GB:-2}"

if [[ ! -x "$VENV_PY" ]]; then
  echo "[오류] 엔진 가상환경이 없습니다. 먼저 ./scripts/setup-engine.sh 를 실행하세요." >&2
  exit 1
fi

mkdir -p "$MODEL_DIR" "$OUTPUT_DIR"

export LOCAL_IMAGE_MODEL_DIR="$MODEL_DIR"
export LOCAL_IMAGE_OUTPUT_DIR="$OUTPUT_DIR"
export LOCAL_IMAGE_CATALOG_PATH="${ROOT_DIR}/spec/models.catalog.json"
export LOCAL_IMAGE_IDLE_TTL="$IDLE_TTL"
export LOCAL_IMAGE_MLX_CACHE_LIMIT_GB="$CACHE_LIMIT_GB"

exec "$VENV_PY" -m uvicorn server:app \
  --app-dir "${ROOT_DIR}/engine" \
  --host "$HOST" \
  --port "$PORT" \
  --log-level info
