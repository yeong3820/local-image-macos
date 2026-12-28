# LocalImage — macOS (`local-image-macos`)

> **인터넷 단절 및 API 가격 상승에 대비한 완전 오프라인·초경량 네이티브 로컬 이미지 생성·편집 스튜디오 (macOS / Apple Silicon MLX)**  
> Windows 대칭 프로젝트: [`local-image-windows`](docs/windows-porting-guide.md) (RTX CUDA / ComfyUI 헤드리스 · WinUI 3, 동일한 `spec/` UI·모델 규격 공유)

## 핵심 특징

- **Apple Silicon 네이티브 MLX 추론 (`mflux 0.25.0`)**: `FLUX 3 Image Klein` (8-bit MLX), `Qwen-Image-2.1 Turbo` (4-bit MLX · 한글 타이포그래피 · 투명 RGBA PNG · 최대 10장 참조 편집), `Z-Image Turbo`, `FLUX.2 Klein 4B` 단일 엔진 통합 지원.
- **순수 SwiftUI 네이티브 앱 (`LocalImage.app`, ~3.8 MB)**: Electron/WebView 없이 최소 대기 메모리로 동작하는 경량 macOS 네이티브 스튜디오 UI.
- **요청 시 로드 · 완료 즉시 100% 메모리 반환**: 대기 서버(`engine/server.py`)는 MLX를 임포트하지 않아 **~22~46 MB RAM / 0 MB GPU**만 점유하며, 실제 추론은 격리된 워커(`engine/worker.py`)가 `--low-ram` + 캐시 상한(2 GB)으로 실행 후 즉시 종료해 통합 메모리를 **0.0 GB 잔여**로 반환합니다.
- **완전 오프라인 1급 설계**: 로컬 모델(`HF_HUB_OFFLINE=1`) + 로컬 SQLite 갤러리 DB + 로컬 엔진만으로 100% 동작(외부 CDN·텔레메트리 없음).
- **선언형 모델 업그레이드 (`spec/models.catalog.json`)**: 새 모델 출시 시 카탈로그 JSON만 갱신하면 앱 내 모델 매니저(`⌘M`)에서 기기 사양에 맞는 모델을 바로 다운로드·교체 가능.
- **선택형 로컬 LLM 프롬프트 확장**: 기존 [`local-llm-macos`](../local-llm-macos) (`oMLX` `127.0.0.1:8000/v1`) 또는 Windows `llama-server`가 떠 있을 때 원클릭으로 한국어→영문 상세 묘사 프롬프트 확장 가능(미설치·미실행 시에도 앱은 100% 독립 동작).

## 타깃 하드웨어 기준 (2026.12)

| 항목 | macOS (`local-image-macos`) | Windows (`local-image-windows`) |
| :--- | :--- | :--- |
| **기준 기기** | Mac mini M6 (통합 메모리 24 GB) | Windows PC (RTX 5060 Ti 16 GB VRAM 단독) |
| **추론 엔진** | `mflux 0.25.0` 격리 워커 (Apple Silicon MLX) | ComfyUI 헤드리스 + 공통 어댑터 (CUDA NVFP4 / INT8) |
| **주력 1 (범용·상업)** | `FLUX 3 Image Klein` 8-bit MLX (9.3 GiB) | `FLUX 3 Image Klein` NVFP4 + INT8 인코더 (~10.5 GB) |
| **주력 2 (한글·투명PNG)** | `Qwen-Image-2.1 Turbo` 8-bit MLX (17.0 GiB) | `Qwen-Image-2.1 / Turbo` INT8 / FP8 (~13.6 GB) |
| **초고속 대안 (선택)** | `Z-Image Turbo` 4-bit (5.9 GB) / `FLUX.2 Klein 4B` (4.6 GB) | `Z-Image Turbo` / `FLUX.2 Klein 4B` (Apache 2.0) |
| **네이티브 UI** | SwiftUI (Swift 6) | WinUI 3 (Windows App SDK) |

## Mac mini M6 24GB 실측 결과 (`mflux 0.25.0` · `mlx 0.32.5` · 외장 APFS SSD · `--low-ram`)

| 모델 (`1024×1024`, Seed 42) | 디스크 크기 | 모델 로드 | 총 소요 시간 | 피크 MLX 메모리 | 완료 후 워커 점유 | 라이선스 |
| :--- | :---: | :---: | :---: | :---: | :---: | :--- |
| **`FLUX 3 Image Klein` (8-bit MLX, 16스텝)** | **9.2 GiB** | **7.22 s** | **87.5 s** *(~4.2 s/step)* | **5.85 GB** | **0.0 GB** *(100% 반환)* | FLUX Kommunity (연매출 \$5M 미만 상업 가능) |
| **`Qwen-Image-2.1 Turbo` (8-bit MLX, 8스텝 · 권장)** | **17.0 GiB** | **3.05 s** | **67.4 s** *(RGBA·한글 최강)* | **7.77 GB** | **0.0 GB** *(100% 반환)* | Qwen Research (비상업·연구 전용) |
| **`Qwen-Image-2.1 Turbo` (4-bit MLX, 8스텝 · 16GB용)** | **9.9 GiB** | **3.77 s** | **68.5 s** *(경량 대안)* | **7.05 GB** | **0.0 GB** *(100% 반환)* | Qwen Research (비상업·연구 전용) |

> **실측 핵심 포인트:**
> - 대기 서버 RSS는 **22~52 MB** 수준이며, 추론 시에도 `--low-ram` 순차 적재 + 캐시 상한(2 GB) 덕분에 **8-bit MLX 2종 모두 피크 5.85 ~ 7.77 GB**로 24 GB 통합 메모리에서 스왑 없이 동작합니다.
> - 특히 `Qwen-Image-2.1 Turbo 8-bit`는 4-bit 대비 한글 선명도와 화질이 크게 앞서면서도 오히려 **1.1초 더 빠르고** 피크 메모리 차이도 `+0.72 GB`에 불과해 24 GB Mac의 확실한 정답입니다.
> - 생성 완료 직후 격리 워커가 종료되고, 앱 종료(`⌘Q`) 시 대기 서버까지 동기 종료되어 잔여 메모리는 **0 MB**입니다.

## 설치 모델 출처 (macOS MLX · 로그인 불필요 공개 레포)

| 로컬 폴더명 | 원본 모델 (개발사) | MLX 양자화 출처 (Hugging Face) | 실측 크기 | 핵심 특징 |
| :--- | :--- | :--- | :---: | :--- |
| `flux-3-image-klein-mflux-q8` | Black Forest Labs (`FLUX 3 Image Klein`) | [`mflux-community/flux-3-image-klein-mflux-q8`](https://huggingface.co/mflux-community/flux-3-image-klein-mflux-q8) | 9.2 GiB | 8-bit 고화질(PSNR 44.5dB), 최대 10장 참조 편집, 상업 허용(조건부) |
| `Qwen-Image-2.1-Turbo-mflux-8bit` | Alibaba Qwen (`Qwen-Image-2.1-Turbo`) | [`OsaurusAI/Qwen-Image-2.1-Turbo-mflux-8bit`](https://huggingface.co/OsaurusAI/Qwen-Image-2.1-Turbo-mflux-8bit) | 17.0 GiB | Elo 1049 최상위, 8-bit 한글 타이포그래피 최강, 투명 RGBA PNG, 최대 10장 참조 편집 |

## 디렉토리 구조

```text
local-image-macos/
├── spec/                        # macOS·Windows 공통 규격 (동기화 대상)
│   ├── models.catalog.json      # 모델 레지스트리 (신모델 업그레이드 단일 소스)
│   ├── ui-spec.md               # 양 OS 통일 레이아웃·단축키·컴포넌트 규격
│   ├── design-tokens.json       # 색상·타이포·여백 토큰 (LocalLLM 패밀리 통일)
│   └── local-engine-contract.md # 로컬 HTTP + SSE 진행률 & 온디맨드 제어 계약
├── engine/                      # 초경량 로컬 엔진 (FastAPI 코디네이터 + 격리 mflux 워커)
│   ├── requirements.txt
│   ├── server.py
│   └── worker.py
├── scripts/                     # 엔진 설치·모델 다운로드·실측 벤치마크·앱 패키징
│   ├── setup-engine.sh
│   ├── download-models.sh
│   ├── start-engine.sh
│   ├── benchmark.py
│   ├── generate-icon.swift
│   └── package-app.sh
├── docs/
│   └── windows-porting-guide.md # Windows(WinUI 3 + ComfyUI) 대칭 이식 가이드
├── LocalImageMac/               # 순수 SwiftUI macOS 네이티브 앱 (Swift 6)
└── dist/
    └── LocalImage.app           # 패키징된 macOS 네이티브 앱 (~3.8 MB)
```

## 빠른 시작 (macOS)

```bash
# 1. 로컬 MLX 이미지 엔진(mflux) 가상환경 설치
./scripts/setup-engine.sh

# 2. 핵심 모델 2종 다운로드 (기본 경로: /Volumes/sub drive/models/image-mlx)
./scripts/download-models.sh core

# 3. SwiftUI 네이티브 앱(.app) 빌드 및 패키징
./scripts/package-app.sh

# 4. 앱 실행 (엔진은 생성 시 자동 기동되며, 유휴/종료 시 자동 해제됩니다)
open dist/LocalImage.app
```

> **응용 프로그램 폴더 등록 (선택):**
> ```bash
> ln -sfn "/Volumes/sub drive/local-image-macos/dist/LocalImage.app" /Applications/LocalImage.app
> ```

## 신모델 업그레이드 방법

1. `spec/models.catalog.json`에 신규 모델 항목(Hugging Face Repo ID, `mfluxFamily`, 예상 용량, 권장 최소 메모리, 지원 기능, 라이선스)을 추가합니다.
2. 앱 내 **모델 매니저(`⌘M`)** 에서 현재 기기 메모리 대비 호환성을 확인하고 원클릭으로 다운로드합니다.
3. 상단 모델 스위처에서 신규 모델로 전환한 뒤, 불필요해진 구버전 모델 폴더를 삭제합니다.
