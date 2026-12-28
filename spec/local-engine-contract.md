# 로컬 이미지 추론 엔진 공통 계약 (`local-engine-contract`)

macOS(`mflux` 경량 Python 워커)와 Windows(`ComfyUI` 헤드리스 어댑터)가 **동일한 로컬 HTTP 인터페이스**로 네이티브 앱(`LocalImage`)과 통신하기 위한 계약입니다.

## 1. 엔드포인트 규격 (`http://127.0.0.1:8120`)

| 용도 | 메서드 & 경로 | 비고 |
| :--- | :--- | :--- |
| 헬스·메모리·상태 조회 | `GET /v1/health` | 엔진 상태, 현재 로드된 모델 ID, 사용/전체 메모리, 유휴 TTL 잔여 초, 활성 작업 여부 |
| 설치된 모델 목록 | `GET /v1/models` | 로컬 모델 디렉토리 스캔 + `models.catalog.json` 매칭 결과 반환 |
| 이미지 생성 (T2I) | `POST /v1/images/generations` | JSON 요청 → 즉시 `job_id` 반환 (비동기 실행) |
| 이미지 편집 (Edit / 다중 참조) | `POST /v1/images/edits` | JSON 요청(로컬 참조 이미지 경로 배열 `reference_images` 또는 Base64) → `job_id` 반환 |
| 작업 상태 폴링 | `GET /v1/jobs/{job_id}` | 현재 상태(`queued`/`loading`/`running`/`decoding`/`completed`/`failed`/`cancelled`), 스텝, 경과 시간, 결과 파일 경로 |
| 작업 실시간 진행률 스트림 | `GET /v1/jobs/{job_id}/events` | SSE (`data: {...}\n\n`): `loading`, `step`, `decoding`, `completed`, `error`, `cancelled` 이벤트 |
| 작업 취소 | `POST /v1/jobs/{job_id}/cancel` | 진행 중인 생성·편집 작업 즉시 중단 |
| 즉시 모델 언로드 | `POST /v1/models/unload` | 메모리 상의 모델·캐시 즉시 해제 (macOS: MLX 캐시 clear + GC / 워커 리셋, Windows: ComfyUI `/free`) |
| 로컬 모델 다운로드 (선택) | `POST /v1/models/download` | 카탈로그 모델 ID 기준 백그라운드 다운로드 시작 및 진행률 조회 |

## 2. 요청 / 응답 스키마

### `POST /v1/images/generations` 및 `POST /v1/images/edits`
```json
{
  "model_id": "flux3-klein-mlx-8bit",
  "prompt": "A wooden sailboat on a calm alpine lake at dawn, warm mist, photorealistic",
  "negative_prompt": "",
  "width": 1024,
  "height": 1024,
  "steps": 16,
  "guidance": 1.0,
  "seed": null,
  "transparent": false,
  "low_ram": true,
  "reference_images": [],
  "strength": 0.75,
  "output_dir": "/Volumes/sub drive/local-image-macos/outputs"
}
```

### 응답 (`202 Accepted`)
```json
{
  "job_id": "job_20261226_113000_a1b2c3",
  "status": "queued"
}
```

### SSE 이벤트 (`GET /v1/jobs/{job_id}/events`)
```json
{
  "job_id": "job_20261226_113000_a1b2c3",
  "status": "running",
  "phase": "denoising",
  "step": 6,
  "total_steps": 16,
  "progress": 0.375,
  "elapsed_seconds": 19.4,
  "message": "Step 6 / 16"
}
```

### 완료 이벤트 (`status: "completed"`)
```json
{
  "job_id": "job_20261226_113000_a1b2c3",
  "status": "completed",
  "phase": "done",
  "step": 16,
  "total_steps": 16,
  "progress": 1.0,
  "elapsed_seconds": 54.2,
  "seed": 421908312,
  "width": 1024,
  "height": 1024,
  "output_path": "/Volumes/sub drive/local-image-macos/outputs/20261226_113054_flux3_421908312.png",
  "peak_memory_gb": 11.4,
  "model_id": "flux3-klein-mlx-8bit"
}
```

## 3. 플랫폼별 메모리 반환 전략

### macOS (`mflux` 로컬 워커 · Mac mini M6 24GB)
- 기본 포트: `127.0.0.1:8120`
- 실행 시 `--low-ram`과 `mx.set_cache_limit(2 * 1024**3)`를 기본 적용해 Metal 기본 한도(~17.8 GB) 이내로 유지.
- **메모리 100% 반환 전략:**
  1. 유휴 TTL(기본 300초) 경과 시 워커 내부 모델 참조 해제 + `mx.clear_cache()` + 필요 시 추론 서브프로세스 종료로 통합 메모리 100% 반환.
  2. 상단 바 `언로드` 클릭 또는 앱 종료 시 `POST /v1/models/unload` 호출 후 프로세스 `SIGTERM` → 대기 중 메모리 점유 0 GB.

### Windows (`ComfyUI` 헤드리스 어댑터 · RTX 5060 Ti 16GB VRAM 단독)
- ComfyUI 헤드리스(`127.0.0.1:8188`) 앞단에 얇은 로컬 어댑터(`127.0.0.1:8120`)를 두어 macOS와 100% 동일한 API 제공.
- `FLUX 3 Image Klein` (NVFP4 트랜스포머 + INT8 인코더 ≈ 10.48 GB), `Qwen-Image-2.1` (INT8 ≈ 13.57 GB)를 워크플로우 템플릿 JSON으로 실행.
- **메모리 100% 반환 전략:** 유휴 TTL 경과 또는 `POST /v1/models/unload` 수신 시 ComfyUI `POST /free` (`{"unload_models": true, "free_memory": true}`) 호출 → VRAM 100% 반환.
