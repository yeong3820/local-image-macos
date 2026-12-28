#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE_DIR="${ROOT_DIR}/engine"
VENV_DIR="${ENGINE_DIR}/.venv"

PYTHON_BIN=""
for candidate in \
  "/opt/homebrew/bin/python3.12" \
  "/opt/homebrew/bin/python3.11" \
  "/opt/homebrew/bin/python3" \
  "$(command -v python3.12 2>/dev/null || true)" \
  "$(command -v python3.11 2>/dev/null || true)" \
  "$(command -v python3 2>/dev/null || true)"; do
  if [[ -n "$candidate" && -x "$candidate" ]]; then
    PYTHON_BIN="$candidate"
    break
  fi
done

if [[ -z "$PYTHON_BIN" ]]; then
  echo "[오류] Python 3.11+ 를 찾을 수 없습니다. (brew install python@3.11)" >&2
  exit 1
fi

echo "[1/2] Python 가상환경 확인: $VENV_DIR ($PYTHON_BIN)"
if [[ ! -d "$VENV_DIR" ]]; then
  "$PYTHON_BIN" -m venv "$VENV_DIR"
fi

echo "[2/2] mflux 및 로컬 엔진 패키지 설치 중..."
"${VENV_DIR}/bin/pip" install --upgrade pip
"${VENV_DIR}/bin/pip" install -r "${ENGINE_DIR}/requirements.txt"

echo "[완료] 설치된 버전:"
"${VENV_DIR}/bin/python" -c "import mflux, mlx; print('mflux:', getattr(mflux, '__version__', 'installed'), '| mlx:', mlx.__version__)"
