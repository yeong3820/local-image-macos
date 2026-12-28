# Windows 대칭 프로젝트 가이드 (`local-image-windows`)

이 문서는 `local-image-macos`와 동일한 UX·규격(`spec/`)을 공유하는 Windows 네이티브 프로젝트(`local-image-windows`, RTX 5060 Ti 16GB VRAM 단독 기준)를 구축할 때 참고하는 설계서입니다.

## 1. 플랫폼 대칭 구조

| 구성 요소 | `local-image-macos` (현재 레포) | `local-image-windows` (대칭 레포) |
| :--- | :--- | :--- |
| **네이티브 UI** | SwiftUI (Swift 6 · `.app` ~3.8 MB) | WinUI 3 (Windows App SDK · C#) |
| **공통 규격** | `spec/models.catalog.json`, `ui-spec.md`, `design-tokens.json`, `local-engine-contract.md` | 동일 `spec/` 폴더 그대로 동기화 |
| **로컬 엔진** | `mflux` 격리 워커 (`127.0.0.1:8120`) | ComfyUI 헤드리스 (`127.0.0.1:8188`) + 얇은 어댑터 (`127.0.0.1:8120`) |
| **주력 모델 1 (범용·상업)** | `FLUX 3 Image Klein` 8-bit MLX (9.3 GiB) | `FLUX 3 Image Klein` NVFP4 DiT + INT8 Qwen3-VL-4B (~10.48 GB VRAM) |
| **주력 모델 2 (한글·투명)** | `Qwen-Image-2.1 Turbo` 4-bit MLX (9.9 GiB) | `Qwen-Image-2.1 / Turbo` INT8 / FP8 (~13.57 GB VRAM) |
| **메모리 100% 반환** | 추론 워커 프로세스 즉시 종료 | ComfyUI `POST /free` (`unload_models: true, free_memory: true`) |
| **로컬 LLM 확장 연동** | `oMLX` (`http://127.0.0.1:8000/v1`) | `llama-server` / `llama-swap` (`http://127.0.0.1:9931/v1`) |

## 2. Windows ComfyUI 어댑터 구현 포인트

1. **ComfyUI 헤드리스 기동**:
   ```powershell
   python main.py --listen 127.0.0.1 --port 8188 --disable-auto-launch
   ```
2. **RTX 5060 Ti 16GB VRAM 단독 원칙**:
   - 시스템 RAM 오프로딩 없이 VRAM 단독 적재(안전 한도 ~14.5–15 GB).
   - `FLUX 3 Image Klein`: NVFP4 트랜스포머(5.28 GB) + INT8 Qwen3-VL-4B 인코더(4.86 GB) + FLUX.2 VAE(0.34 GB) ≈ **10.48 GB**.
   - `Qwen-Image-2.1 / Turbo`: INT8 DiT(7.26 GB) + 양자화 인코더(6.31 GB) ≈ **13.57 GB**.
   - 공식 프롬프트 업샘플러(9B)는 동시 적재 시 16GB를 초과하므로, 앱 내 **"✨ 로컬 LLM 확장"** 버튼(`llama-server` `127.0.0.1:9931/v1`)으로 순차 확장(확장 전 `POST /free`로 VRAM 비우기)하는 방식을 사용합니다.
3. **공통 HTTP 계약 (`127.0.0.1:8120`) 매핑**:
   - `POST /v1/images/generations` → ComfyUI `POST /prompt` (모델별 워크플로우 JSON 템플릿에 prompt/width/height/steps/seed 주입)
   - `GET /v1/jobs/{id}/events` → ComfyUI WebSocket(`/ws`)의 `progress` 이벤트를 SSE JSON으로 변환 송출
   - `POST /v1/jobs/{id}/cancel` → ComfyUI `POST /interrupt`
   - `POST /v1/models/unload` → ComfyUI `POST /free` (`{"unload_models": true, "free_memory": true}`)
