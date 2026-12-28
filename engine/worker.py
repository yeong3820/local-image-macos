#!/usr/bin/env python3
"""
LocalImage MLX/mflux 격리 추론 워커 (subprocess).
요청 1건당 실행 후 즉시 종료되어 Metal 통합 메모리를 100% macOS에 반환합니다.
표준 출력(stdout)으로 JSON Line 진행률 이벤트를 송출합니다.
"""
from __future__ import annotations

import gc
import json
import os
import random
import signal
import sys
import time
import traceback
from pathlib import Path

import mlx.core as mx
from PIL import Image

from mflux.callbacks.callback import AfterLoopCallback, BeforeLoopCallback, InLoopCallback
from mflux.callbacks.instances.memory_saver import MemorySaver
from mflux.models.common.config.model_config import ModelConfig
from mflux.utils.exceptions import StopImageGenerationException


def emit(event: str, **payload) -> None:
    data = {"event": event, **payload}
    sys.stdout.write(json.dumps(data, ensure_ascii=False) + "\n")
    sys.stdout.flush()


class CancelledError(StopImageGenerationException):
    pass


class ProgressReporter(BeforeLoopCallback, InLoopCallback, AfterLoopCallback):
    def __init__(self, total_steps: int, start_time: float):
        self.total_steps = max(1, int(total_steps))
        self.start_time = start_time
        self.peak_bytes = 0

    def _update_peak(self) -> float:
        try:
            self.peak_bytes = max(self.peak_bytes, int(mx.get_peak_memory()))
        except Exception:
            pass
        return round(self.peak_bytes / (1024**3), 2)

    def call_before_loop(self, seed, prompt, latents, config, **kwargs) -> None:
        emit(
            "phase",
            phase="denoising",
            step=0,
            total_steps=self.total_steps,
            progress=0.10,
            elapsed_seconds=round(time.time() - self.start_time, 2),
            peak_memory_gb=self._update_peak(),
            message=f"디노이징 시작 (0 / {self.total_steps})",
        )

    def call_in_loop(self, t, seed, prompt, latents, config, time_steps, **kwargs) -> None:
        # mflux passes 0-based step index t (0 .. total_steps-1)
        current = min(int(t) + 1, self.total_steps)
        progress = 0.10 + 0.80 * (current / self.total_steps)
        emit(
            "step",
            phase="denoising",
            step=current,
            total_steps=self.total_steps,
            progress=round(progress, 4),
            elapsed_seconds=round(time.time() - self.start_time, 2),
            peak_memory_gb=self._update_peak(),
            message=f"Step {current} / {self.total_steps}",
        )

    def call_after_loop(self, seed, prompt, latents, config, **kwargs) -> None:
        emit(
            "phase",
            phase="decoding",
            step=self.total_steps,
            total_steps=self.total_steps,
            progress=0.93,
            elapsed_seconds=round(time.time() - self.start_time, 2),
            peak_memory_gb=self._update_peak(),
            message="VAE 디코딩 및 PNG 저장 중...",
        )


def round_multiple(value: int, base: int) -> int:
    return max(base, (int(value) // base) * base)


def load_and_run(job: dict) -> None:
    start_time = time.time()

    family = str(job.get("mflux_family") or "flux3").lower()
    model_id = str(job.get("model_id") or "")
    model_path = str(job.get("model_path") or "")
    prompt = str(job.get("prompt") or "").strip()
    negative_prompt = str(job.get("negative_prompt") or "").strip()
    width = int(job.get("width") or 1024)
    height = int(job.get("height") or 1024)
    steps = int(job.get("steps") or 16)
    guidance = float(job.get("guidance") if job.get("guidance") is not None else 1.0)
    seed = job.get("seed")
    if seed is None:
        seed = random.randint(1, 2_147_483_647)
    else:
        seed = int(seed)

    transparent = bool(job.get("transparent", False))
    low_ram = bool(job.get("low_ram", True))
    cache_limit_gb = float(job.get("cache_limit_gb", 2.0))
    reference_images = [str(p) for p in (job.get("reference_images") or []) if p]
    strength = float(job.get("strength") if job.get("strength") is not None else 1.0)
    output_path = Path(str(job["output_path"]))
    output_path.parent.mkdir(parents=True, exist_ok=True)

    # Metal 캐시 상한 설정 (24GB 통합 메모리 스왑 방지)
    cache_limit_bytes = max(512 * 1024**2, int(cache_limit_gb * (1000**3)))
    mx.set_cache_limit(cache_limit_bytes)
    mx.clear_cache()
    mx.reset_peak_memory()

    emit(
        "phase",
        phase="loading",
        step=0,
        total_steps=steps,
        progress=0.03,
        elapsed_seconds=round(time.time() - start_time, 2),
        message=f"모델 로딩 중... ({Path(model_path).name if model_path else model_id})",
    )

    is_edit = len(reference_images) > 0
    model = None
    reporter = ProgressReporter(total_steps=steps, start_time=start_time)

    # 1. 모델 패밀리별 로더 구성
    if family == "flux3":
        width = round_multiple(width, 16)
        height = round_multiple(height, 16)
        is_base = "base" in model_id.lower() or "base" in model_path.lower()
        model_config = ModelConfig.flux3_image_klein_base() if is_base else ModelConfig.flux3_image_klein()

        if is_edit:
            from mflux.models.flux3.variants import Flux3KleinEdit

            model = Flux3KleinEdit(
                model_config=model_config,
                quantize=None,
                model_path=model_path or None,
            )
        else:
            from mflux.models.flux3.variants import Flux3Klein

            model = Flux3Klein(
                model_config=model_config,
                quantize=None,
                model_path=model_path or None,
            )

    elif family in ("qwen-2.1", "qwen21", "qwen-image-2.1"):
        width = round_multiple(width, 32)
        height = round_multiple(height, 32)
        is_turbo = "turbo" in model_id.lower() or "turbo" in model_path.lower()
        model_config = ModelConfig.qwen_image_21_turbo() if is_turbo else ModelConfig.qwen_image_21()
        if is_turbo:
            guidance = 1.0

        root = Path(model_path) if model_path else None
        has_edit_components = bool(
            root
            and (root / "processor").is_dir()
            and (root / "text_encoder" / "config.json").is_file()
        )

        if has_edit_components or is_edit or transparent:
            from mflux.models.qwen21.variants.edit.qwen_image_21_edit import QwenImage21Edit

            model = QwenImage21Edit(
                quantize=None,
                model_path=model_path or None,
                model_config=model_config,
            )
            family = "qwen-2.1-edit"
        else:
            from mflux.models.qwen21.variants.txt2img.qwen_image_21 import QwenImage21

            model = QwenImage21(
                quantize=None,
                model_path=model_path or None,
                model_config=model_config,
            )
            family = "qwen-2.1-t2i"

    elif family in ("z-image-turbo", "z-image"):
        width = round_multiple(width, 16)
        height = round_multiple(height, 16)
        from mflux.models.z_image.variants.z_image import ZImage

        model_config = ModelConfig.z_image_turbo() if "turbo" in family else ModelConfig.z_image()
        model = ZImage(
            model_config=model_config,
            quantize=None,
            model_path=model_path or None,
        )

    elif family.startswith("flux2"):
        width = round_multiple(width, 16)
        height = round_multiple(height, 16)
        model_config = (
            ModelConfig.flux2_klein_9b()
            if "9b" in family or "9b" in model_id.lower()
            else ModelConfig.flux2_klein_4b()
        )
        if is_edit:
            from mflux.models.flux2.variants import Flux2KleinEdit

            model = Flux2KleinEdit(
                model_config=model_config,
                quantize=None,
                model_path=model_path or None,
            )
        else:
            from mflux.models.flux2.variants import Flux2Klein

            model = Flux2Klein(
                model_config=model_config,
                quantize=None,
                model_path=model_path or None,
            )
    else:
        raise ValueError(f"지원하지 않는 mflux 패밀리입니다: {family}")

    # 2. 콜백 등록 (MemorySaver + 실시간 진행률)
    memory_saver = MemorySaver(
        model=model,
        keep_transformer=not low_ram,
        cache_limit_bytes=cache_limit_bytes if low_ram else None,
        num_seeds=1,
        keep_text_encoder=False,
    )
    model.callbacks.register(memory_saver)
    model.callbacks.register(reporter)

    load_seconds = round(time.time() - start_time, 2)
    emit(
        "phase",
        phase="encoding",
        step=0,
        total_steps=steps,
        progress=0.08,
        elapsed_seconds=load_seconds,
        message="프롬프트 인코딩 중...",
    )

    # 3. 생성 실행
    effective_prompt = prompt
    if transparent and family.startswith("qwen-2.1"):
        lower_p = effective_prompt.lower()
        if "transparent" not in lower_p and "투명" not in effective_prompt:
            effective_prompt = f"{effective_prompt}, isolated subject on a transparent background"

    if family == "flux3":
        if is_edit:
            generated = model.generate_image(
                seed=seed,
                prompt=effective_prompt,
                image_paths=[Path(p) for p in reference_images],
                width=width,
                height=height,
                num_inference_steps=steps,
                guidance=guidance if model.model_config.supports_guidance else 1.0,
            )
        else:
            generated = model.generate_image(
                seed=seed,
                prompt=effective_prompt,
                width=width,
                height=height,
                num_inference_steps=steps,
                guidance=guidance if model.model_config.supports_guidance else 1.0,
            )

    elif family == "qwen-2.1-edit":
        generated = model.generate_image(
            seed=seed,
            prompt=effective_prompt,
            negative_prompt=negative_prompt if (negative_prompt and guidance > 1.0) else None,
            width=width,
            height=height,
            num_inference_steps=steps,
            guidance=guidance,
            image_paths=reference_images,
            output_resolution=max(width, height),
            use_kv_cache=True,
            strength=max(0.05, min(1.0, strength)) if is_edit else 1.0,
        )

    elif family == "qwen-2.1-t2i":
        generated = model.generate_image(
            seed=seed,
            prompt=effective_prompt,
            negative_prompt=negative_prompt if (negative_prompt and guidance > 1.0) else None,
            width=width,
            height=height,
            guidance=guidance,
            num_inference_steps=steps,
            image_path=reference_images[0] if is_edit else None,
            image_strength=max(0.05, min(1.0, strength)) if is_edit else None,
        )

    elif family in ("z-image-turbo", "z-image"):
        generated = model.generate_image(
            seed=seed,
            prompt=effective_prompt,
            width=width,
            height=height,
            num_inference_steps=steps,
            image_path=reference_images[0] if is_edit else None,
            image_strength=max(0.05, min(1.0, strength)) if is_edit else None,
        )

    elif family.startswith("flux2"):
        if is_edit:
            generated = model.generate_image(
                seed=seed,
                prompt=effective_prompt,
                image_paths=[Path(p) for p in reference_images],
                width=width,
                height=height,
                num_inference_steps=steps,
                guidance=1.0,
            )
        else:
            generated = model.generate_image(
                seed=seed,
                prompt=effective_prompt,
                width=width,
                height=height,
                num_inference_steps=steps,
                guidance=1.0,
                image_path=None,
                scheduler="flow_match_euler_discrete",
            )
    else:
        raise RuntimeError(f"알 수 없는 실행 경로: {family}")

    # 4. PNG 저장 (투명 RGBA 유지 또는 RGB 저장)
    pil_img = generated.image
    if transparent and pil_img.mode != "RGBA":
        pil_img = pil_img.convert("RGBA")
    elif not transparent and pil_img.mode == "RGBA":
        # Qwen-Image-2.1 기본 RGBA 출력 시 투명 모드 미선택이면 흰 배경 없이 그대로 PNG 저장하되 알파 유효성 유지
        pass

    generated.save(path=str(output_path), export_json_metadata=False)

    peak_gb = round(max(reporter.peak_bytes, int(mx.get_peak_memory())) / (1024**3), 2)
    elapsed = round(time.time() - start_time, 2)
    actual_w, actual_h = pil_img.size

    # 메모리 즉시 정리
    del generated
    del model
    gc.collect()
    mx.clear_cache()

    emit(
        "completed",
        phase="done",
        step=steps,
        total_steps=steps,
        progress=1.0,
        elapsed_seconds=elapsed,
        load_seconds=load_seconds,
        seed=seed,
        width=actual_w,
        height=actual_h,
        has_alpha=(pil_img.mode == "RGBA"),
        output_path=str(output_path),
        peak_memory_gb=peak_gb,
        model_id=model_id,
        message=f"완료 ({elapsed:.1f}초 · 피크 {peak_gb:.2f} GB)",
    )


def main() -> None:
    def _handle_sigterm(signum, frame):
        emit("cancelled", message="사용자에 의해 생성이 중단되었습니다.")
        sys.exit(130)

    signal.signal(signal.SIGTERM, _handle_sigterm)
    signal.signal(signal.SIGINT, _handle_sigterm)

    if len(sys.argv) < 2:
        emit("error", message="작업 JSON 파일 경로가 필요합니다.")
        sys.exit(2)

    job_path = Path(sys.argv[1])
    try:
        job = json.loads(job_path.read_text(encoding="utf-8"))
        load_and_run(job)
    except StopImageGenerationException as exc:
        emit("cancelled", message=str(exc))
        sys.exit(130)
    except Exception as exc:
        emit(
            "error",
            message=f"{type(exc).__name__}: {exc}",
            traceback=traceback.format_exc()[-1500:],
        )
        sys.exit(1)


if __name__ == "__main__":
    main()
