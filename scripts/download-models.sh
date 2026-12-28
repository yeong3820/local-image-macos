#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MODEL_DIR="${LOCAL_IMAGE_MODEL_DIR:-/Volumes/sub drive/models/image-mlx}"
HF_BIN="${ROOT_DIR}/engine/.venv/bin/hf"

mkdir -p "$MODEL_DIR"

if [[ ! -x "$HF_BIN" ]]; then
  echo "[오류] hf CLI를 찾을 수 없습니다: $HF_BIN" >&2
  echo "먼저 ./scripts/setup-engine.sh 를 실행하세요." >&2
  exit 1
fi

export HF_XET_HIGH_PERFORMANCE=1

download_repo() {
  local repo_id="$1"
  local folder_name="$2"
  local target_dir="${MODEL_DIR}/${folder_name}"
  echo ""
  echo "=========================================="
  echo "[다운로드] ${repo_id}"
  echo "  -> ${target_dir}"
  echo "=========================================="
  "$HF_BIN" download "$repo_id" --local-dir "$target_dir"
}

TARGET="${1:-core}"
case "$TARGET" in
  flux3)
    download_repo "mflux-community/flux-3-image-klein-mflux-q8" "flux-3-image-klein-mflux-q8"
    ;;
  qwen21|qwen)
    download_repo "OsaurusAI/Qwen-Image-2.1-Turbo-mflux-4bit" "Qwen-Image-2.1-Turbo-mflux-4bit"
    ;;
  qwen21-8bit)
    download_repo "OsaurusAI/Qwen-Image-2.1-Turbo-mflux-8bit" "Qwen-Image-2.1-Turbo-mflux-8bit"
    ;;
  zimage)
    download_repo "mflux-community/z-image-turbo-mflux-q4" "z-image-turbo-mflux-q4"
    ;;
  flux2)
    download_repo "mflux-community/flux2-klein-4b-mflux-q4" "flux2-klein-4b-mflux-q4"
    ;;
  core|all)
    download_repo "mflux-community/flux-3-image-klein-mflux-q8" "flux-3-image-klein-mflux-q8"
    download_repo "OsaurusAI/Qwen-Image-2.1-Turbo-mflux-8bit" "Qwen-Image-2.1-Turbo-mflux-8bit"
    ;;
  *)
    echo "사용법: $0 [core|flux3|qwen21|zimage|flux2]" >&2
    exit 1
    ;;
esac

echo ""
echo "[완료] 모델 다운로드가 끝났습니다: $MODEL_DIR"
du -sh "$MODEL_DIR"/* 2>/dev/null || true
