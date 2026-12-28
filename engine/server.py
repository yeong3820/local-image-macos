#!/usr/bin/env python3
"""
LocalImage 초경량 로컬 HTTP 코디네이터 서버 (FastAPI).
이 프로세스는 MLX/PyTorch를 임포트하지 않아 대기 시 ~40 MB RAM, 0 MB Metal GPU만 점유합니다.
실제 추론은 요청 시 격리된 worker.py 서브프로세스로 실행하고 완료 즉시 종료해 메모리를 100% 반환합니다.
"""
from __future__ import annotations

import asyncio
import atexit
from contextlib import asynccontextmanager
import json
import os
import signal
import subprocess
import tempfile
import threading
import time
import uuid
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Any

import psutil
from fastapi import FastAPI, HTTPException
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field

ROOT_DIR = Path(__file__).resolve().parent.parent
ENGINE_DIR = Path(__file__).resolve().parent
VENV_PYTHON = ENGINE_DIR / ".venv" / "bin" / "python"
HF_BIN = ENGINE_DIR / ".venv" / "bin" / "hf"
WORKER_SCRIPT = ENGINE_DIR / "worker.py"

DEFAULT_MODEL_DIR = Path(os.environ.get("LOCAL_IMAGE_MODEL_DIR", "/Volumes/sub drive/models/image-mlx"))
DEFAULT_OUTPUT_DIR = Path(os.environ.get("LOCAL_IMAGE_OUTPUT_DIR", str(ROOT_DIR / "outputs")))
CATALOG_PATH = Path(os.environ.get("LOCAL_IMAGE_CATALOG_PATH", str(ROOT_DIR / "spec" / "models.catalog.json")))
DEFAULT_CACHE_LIMIT_GB = float(os.environ.get("LOCAL_IMAGE_MLX_CACHE_LIMIT_GB", "2.0"))

DEFAULT_MODEL_DIR.mkdir(parents=True, exist_ok=True)
DEFAULT_OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

@asynccontextmanager
async def lifespan(_app: FastAPI):
    yield
    runtime.shutdown_active_worker()


app = FastAPI(title="LocalImage macOS Engine", version="0.1.0", lifespan=lifespan)


class ImageRequest(BaseModel):
    model_id: str
    prompt: str
    negative_prompt: str = ""
    width: int = 1024
    height: int = 1024
    steps: int | None = None
    guidance: float | None = None
    seed: int | None = None
    transparent: bool = False
    low_ram: bool = True
    cache_limit_gb: float = DEFAULT_CACHE_LIMIT_GB
    reference_images: list[str] = Field(default_factory=list)
    strength: float = 0.85
    model_dir: str | None = None
    output_dir: str | None = None


class DownloadRequest(BaseModel):
    model_id: str
    model_dir: str | None = None


@dataclass
class JobState:
    job_id: str
    model_id: str
    prompt: str
    status: str = "queued"
    phase: str = "queued"
    step: int = 0
    total_steps: int = 16
    progress: float = 0.0
    elapsed_seconds: float = 0.0
    load_seconds: float = 0.0
    seed: int | None = None
    width: int = 1024
    height: int = 1024
    has_alpha: bool = False
    output_path: str | None = None
    peak_memory_gb: float | None = None
    message: str = "대기 중..."
    error: str | None = None
    created_at: float = field(default_factory=time.time)
    finished_at: float | None = None
    events: list[dict[str, Any]] = field(default_factory=list)
    done: bool = False

    def snapshot(self) -> dict[str, Any]:
        return {
            "job_id": self.job_id,
            "model_id": self.model_id,
            "status": self.status,
            "phase": self.phase,
            "step": self.step,
            "total_steps": self.total_steps,
            "progress": self.progress,
            "elapsed_seconds": self.elapsed_seconds,
            "load_seconds": self.load_seconds,
            "seed": self.seed,
            "width": self.width,
            "height": self.height,
            "has_alpha": self.has_alpha,
            "output_path": self.output_path,
            "peak_memory_gb": self.peak_memory_gb,
            "message": self.message,
            "error": self.error,
        }


@dataclass
class DownloadState:
    download_id: str
    model_id: str
    repo_id: str
    target_dir: str
    status: str = "running"
    message: str = "다운로드 준비 중..."
    logs: list[str] = field(default_factory=list)
    done: bool = False


class EngineRuntime:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.jobs: dict[str, JobState] = {}
        self.downloads: dict[str, DownloadState] = {}
        self.active_job_id: str | None = None
        self.active_process: subprocess.Popen | None = None
        self.active_model_id: str | None = None
        self.last_activity_at: float = time.time()

    def load_catalog(self) -> list[dict[str, Any]]:
        if not CATALOG_PATH.is_file():
            return []
        try:
            data = json.loads(CATALOG_PATH.read_text(encoding="utf-8"))
            return [m for m in data.get("models", []) if m.get("platform") == "macos"]
        except Exception:
            return []

    def dir_size_gb(self, path: Path) -> float:
        if not path.is_dir():
            return 0.0
        total = 0
        for root, dirs, files in os.walk(path):
            # .cache 폴더는 제외하고 실제 모델 가중치 크기 집계
            dirs[:] = [d for d in dirs if d != ".cache"]
            for f in files:
                try:
                    total += (Path(root) / f).stat().st_size
                except OSError:
                    pass
        return round(total / (1024**3), 2)

    def is_model_installed(self, path: Path) -> bool:
        if not path.is_dir():
            return False
        # safetensors 파일이 1개 이상 존재하면 설치 완료로 간주
        for root, dirs, files in os.walk(path):
            dirs[:] = [d for d in dirs if d != ".cache"]
            for f in files:
                if f.endswith(".safetensors"):
                    return True
        return False

    def list_models(self, model_dir: Path | None = None) -> list[dict[str, Any]]:
        base_dir = model_dir or DEFAULT_MODEL_DIR
        catalog = self.load_catalog()
        result: list[dict[str, Any]] = []
        known_dirs: set[str] = set()

        for entry in catalog:
            local_dir_name = entry.get("localDirName") or entry["id"]
            known_dirs.add(local_dir_name)
            full_path = base_dir / local_dir_name
            installed = self.is_model_installed(full_path)
            size_gb = self.dir_size_gb(full_path) if installed else 0.0
            result.append(
                {
                    **entry,
                    "installed": installed,
                    "localPath": str(full_path),
                    "diskSizeGB": size_gb,
                }
            )

        # 사용자가 직접 추가한 로컬 폴더도 자동 인식
        if base_dir.is_dir():
            for child in sorted(base_dir.iterdir()):
                if not child.is_dir() or child.name.startswith(".") or child.name in known_dirs:
                    continue
                if not self.is_model_installed(child):
                    continue
                lower = child.name.lower()
                if "flux3" in lower or "flux-3" in lower:
                    family = "flux3"
                elif "qwen" in lower:
                    family = "qwen-2.1"
                elif "z-image" in lower or "zimage" in lower:
                    family = "z-image-turbo"
                elif "flux2" in lower or "flux-2" in lower:
                    family = "flux2-klein-4b"
                else:
                    family = "flux3"
                result.append(
                    {
                        "id": child.name,
                        "family": family,
                        "displayName": child.name,
                        "role": "custom",
                        "roleLabel": "사용자 모델",
                        "platform": "macos",
                        "engine": "mflux",
                        "mfluxFamily": family,
                        "quantization": "MLX",
                        "repoId": "",
                        "localDirName": child.name,
                        "estimatedDiskGB": self.dir_size_gb(child),
                        "minMemoryGB": 16,
                        "defaultWidth": 1024,
                        "defaultHeight": 1024,
                        "defaultSteps": 8 if "turbo" in lower else 16,
                        "defaultGuidance": 1.0,
                        "supportsT2I": True,
                        "supportsEdit": family in ("flux3", "qwen-2.1", "flux2-klein-4b"),
                        "maxReferenceImages": 10 if family in ("flux3", "qwen-2.1") else 0,
                        "supportsRGBA": family == "qwen-2.1",
                        "supportsKoreanText": family == "qwen-2.1",
                        "requiresHfAuth": False,
                        "license": "사용자 로컬 모델",
                        "status": "custom",
                        "notes": "로컬 폴더에서 자동 감지된 모델입니다.",
                        "installed": True,
                        "localPath": str(child),
                        "diskSizeGB": self.dir_size_gb(child),
                    }
                )
        return result

    def resolve_model(self, model_id: str, model_dir: Path | None = None) -> dict[str, Any]:
        for item in self.list_models(model_dir):
            if item["id"] == model_id or item.get("localDirName") == model_id:
                return item
        raise HTTPException(status_code=404, detail=f"모델을 찾을 수 없습니다: {model_id}")

    def start_job(self, req: ImageRequest) -> JobState:
        with self.lock:
            if self.active_job_id is not None:
                active = self.jobs.get(self.active_job_id)
                if active and not active.done:
                    raise HTTPException(status_code=409, detail="이미 다른 이미지 생성 작업이 진행 중입니다.")

            base_model_dir = Path(req.model_dir) if req.model_dir else DEFAULT_MODEL_DIR
            model_info = self.resolve_model(req.model_id, base_model_dir)
            if not model_info["installed"]:
                raise HTTPException(
                    status_code=400,
                    detail=f"모델이 설치되어 있지 않습니다: {model_info['displayName']} ({model_info['localPath']})",
                )

            steps = req.steps or int(model_info.get("defaultSteps") or 16)
            guidance = req.guidance if req.guidance is not None else float(model_info.get("defaultGuidance") or 1.0)
            out_dir = Path(req.output_dir) if req.output_dir else DEFAULT_OUTPUT_DIR
            out_dir.mkdir(parents=True, exist_ok=True)

            ts = datetime.now().strftime("%Y%m%d_%H%M%S")
            short_id = uuid.uuid4().hex[:6]
            job_id = f"job_{ts}_{short_id}"
            safe_slug = "".join(c if c.isalnum() or c in "-_" else "_" for c in model_info["id"])[:28]
            output_path = out_dir / f"{ts}_{safe_slug}_{short_id}.png"

            job = JobState(
                job_id=job_id,
                model_id=model_info["id"],
                prompt=req.prompt,
                status="loading",
                phase="loading",
                step=0,
                total_steps=steps,
                progress=0.01,
                width=req.width,
                height=req.height,
                seed=req.seed,
                message="추론 워커 시작 중...",
            )
            self.jobs[job_id] = job
            self.active_job_id = job_id
            self.active_model_id = model_info["id"]
            self.last_activity_at = time.time()

            payload = {
                "model_id": model_info["id"],
                "mflux_family": model_info.get("mfluxFamily") or "flux3",
                "model_path": model_info["localPath"],
                "prompt": req.prompt,
                "negative_prompt": req.negative_prompt,
                "width": req.width,
                "height": req.height,
                "steps": steps,
                "guidance": guidance,
                "seed": req.seed,
                "transparent": req.transparent,
                "low_ram": req.low_ram,
                "cache_limit_gb": req.cache_limit_gb,
                "reference_images": req.reference_images,
                "strength": req.strength,
                "output_path": str(output_path),
            }

            thread = threading.Thread(target=self._run_worker_thread, args=(job, payload), daemon=True)
            thread.start()
            return job

    def _run_worker_thread(self, job: JobState, payload: dict[str, Any]) -> None:
        tmp_file = None
        try:
            with tempfile.NamedTemporaryFile(mode="w", suffix=".json", delete=False, encoding="utf-8") as tf:
                json.dump(payload, tf, ensure_ascii=False)
                tmp_file = Path(tf.name)

            py_bin = str(VENV_PYTHON if VENV_PYTHON.is_file() else Path(os.sys.executable))
            env = os.environ.copy()
            env["PYTHONUNBUFFERED"] = "1"
            env["HF_HUB_OFFLINE"] = "1"

            proc = subprocess.Popen(
                [py_bin, str(WORKER_SCRIPT), str(tmp_file)],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                bufsize=1,
                env=env,
            )
            with self.lock:
                self.active_process = proc

            stderr_lines: list[str] = []

            def _drain_stderr() -> None:
                assert proc.stderr is not None
                for line in proc.stderr:
                    stderr_lines.append(line.rstrip())
                    if len(stderr_lines) > 80:
                        stderr_lines.pop(0)

            stderr_thread = threading.Thread(target=_drain_stderr, daemon=True)
            stderr_thread.start()

            assert proc.stdout is not None
            for raw_line in proc.stdout:
                line = raw_line.strip()
                if not line:
                    continue
                try:
                    ev = json.loads(line)
                except json.JSONDecodeError:
                    continue

                ev_type = ev.get("event")
                with self.lock:
                    if ev_type in ("phase", "step"):
                        job.status = "running" if ev.get("phase") != "loading" else "loading"
                        job.phase = ev.get("phase", job.phase)
                        job.step = int(ev.get("step", job.step))
                        job.total_steps = int(ev.get("total_steps", job.total_steps))
                        job.progress = float(ev.get("progress", job.progress))
                        job.elapsed_seconds = float(ev.get("elapsed_seconds", job.elapsed_seconds))
                        if ev.get("peak_memory_gb") is not None:
                            job.peak_memory_gb = float(ev["peak_memory_gb"])
                        job.message = str(ev.get("message", job.message))
                        job.events.append(job.snapshot())
                    elif ev_type == "completed":
                        job.status = "completed"
                        job.phase = "done"
                        job.step = int(ev.get("step", job.total_steps))
                        job.total_steps = int(ev.get("total_steps", job.total_steps))
                        job.progress = 1.0
                        job.elapsed_seconds = float(ev.get("elapsed_seconds", job.elapsed_seconds))
                        job.load_seconds = float(ev.get("load_seconds", 0.0))
                        job.seed = ev.get("seed", job.seed)
                        job.width = int(ev.get("width", job.width))
                        job.height = int(ev.get("height", job.height))
                        job.has_alpha = bool(ev.get("has_alpha", False))
                        job.output_path = ev.get("output_path")
                        job.peak_memory_gb = ev.get("peak_memory_gb")
                        job.message = str(ev.get("message", "완료"))
                        job.finished_at = time.time()
                        job.done = True
                        job.events.append(job.snapshot())
                        if self.active_job_id == job.job_id:
                            self.active_job_id = None
                            self.active_model_id = None
                    elif ev_type == "cancelled":
                        job.status = "cancelled"
                        job.phase = "cancelled"
                        job.message = str(ev.get("message", "생성 중단됨"))
                        job.finished_at = time.time()
                        job.done = True
                        job.events.append(job.snapshot())
                        if self.active_job_id == job.job_id:
                            self.active_job_id = None
                            self.active_model_id = None
                    elif ev_type == "error":
                        job.status = "failed"
                        job.phase = "error"
                        job.error = str(ev.get("message", "알 수 없는 오류"))
                        job.message = job.error
                        job.finished_at = time.time()
                        job.done = True
                        job.events.append(job.snapshot())
                        if self.active_job_id == job.job_id:
                            self.active_job_id = None
                            self.active_model_id = None

            rc = proc.wait()
            stderr_thread.join(timeout=2)

            with self.lock:
                if not job.done:
                    if rc in (-signal.SIGTERM, -signal.SIGKILL, 130, 143):
                        job.status = "cancelled"
                        job.phase = "cancelled"
                        job.message = "생성이 중단되었습니다."
                    else:
                        tail = "\n".join(stderr_lines[-8:])
                        job.status = "failed"
                        job.phase = "error"
                        job.error = tail or f"워커 비정상 종료 (code={rc})"
                        job.message = job.error
                    job.finished_at = time.time()
                    job.done = True
                    job.events.append(job.snapshot())
        except Exception as exc:
            with self.lock:
                job.status = "failed"
                job.phase = "error"
                job.error = str(exc)
                job.message = str(exc)
                job.finished_at = time.time()
                job.done = True
                job.events.append(job.snapshot())
        finally:
            with self.lock:
                if self.active_job_id == job.job_id:
                    self.active_job_id = None
                    self.active_process = None
                    self.active_model_id = None
                self.last_activity_at = time.time()
            if tmp_file and tmp_file.exists():
                try:
                    tmp_file.unlink()
                except OSError:
                    pass

    def cancel_job(self, job_id: str | None = None) -> dict[str, Any]:
        with self.lock:
            target_id = job_id or self.active_job_id
            proc = self.active_process
            if proc is not None and proc.poll() is None and (job_id is None or target_id == self.active_job_id):
                try:
                    proc.terminate()
                except OSError:
                    pass
                return {"cancelled": True, "job_id": target_id}
            return {"cancelled": False, "job_id": target_id}

    def shutdown_active_worker(self) -> None:
        with self.lock:
            proc = self.active_process
        if proc is not None and proc.poll() is None:
            try:
                proc.terminate()
                proc.wait(timeout=2.0)
            except Exception:
                try:
                    proc.kill()
                except OSError:
                    pass

    def start_download(self, req: DownloadRequest) -> DownloadState:
        base_dir = Path(req.model_dir) if req.model_dir else DEFAULT_MODEL_DIR
        base_dir.mkdir(parents=True, exist_ok=True)
        model_info = self.resolve_model(req.model_id, base_dir)
        repo_id = model_info.get("repoId")
        if not repo_id:
            raise HTTPException(status_code=400, detail="Hugging Face repoId가 없는 모델입니다.")
        target_dir = base_dir / (model_info.get("localDirName") or model_info["id"])

        dl_id = f"dl_{uuid.uuid4().hex[:8]}"
        dl = DownloadState(
            download_id=dl_id,
            model_id=model_info["id"],
            repo_id=repo_id,
            target_dir=str(target_dir),
            status="running",
            message=f"{repo_id} 다운로드 시작...",
        )
        with self.lock:
            self.downloads[dl_id] = dl

        def _worker() -> None:
            env = os.environ.copy()
            env["HF_XET_HIGH_PERFORMANCE"] = "1"
            cmd = [str(HF_BIN), "download", repo_id, "--local-dir", str(target_dir)]
            try:
                proc = subprocess.Popen(
                    cmd,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    env=env,
                )
                assert proc.stdout is not None
                for line in proc.stdout:
                    cleaned = line.strip()
                    if cleaned:
                        with self.lock:
                            dl.logs.append(cleaned)
                            if len(dl.logs) > 60:
                                dl.logs.pop(0)
                            dl.message = cleaned
                rc = proc.wait()
                with self.lock:
                    if rc == 0:
                        dl.status = "completed"
                        dl.message = "다운로드 완료"
                    else:
                        dl.status = "failed"
                        dl.message = f"다운로드 실패 (code={rc})"
                    dl.done = True
            except Exception as exc:
                with self.lock:
                    dl.status = "failed"
                    dl.message = str(exc)
                    dl.done = True

        threading.Thread(target=_worker, daemon=True).start()
        return dl


runtime = EngineRuntime()
atexit.register(runtime.shutdown_active_worker)


@app.get("/v1/health")
def health(model_dir: str | None = None) -> dict[str, Any]:
    vm = psutil.virtual_memory()
    used_gb = round((vm.total - vm.available) / (1024**3), 2)
    total_gb = round(vm.total / (1024**3), 1)
    server_rss_mb = round(psutil.Process(os.getpid()).memory_info().rss / (1024**2), 1)
    worker_rss_gb = 0.0
    if runtime.active_process and runtime.active_process.poll() is None:
        try:
            worker_rss_gb = round(
                psutil.Process(runtime.active_process.pid).memory_info().rss / (1024**3), 2
            )
        except Exception:
            pass
    active_job = runtime.jobs.get(runtime.active_job_id) if runtime.active_job_id else None
    is_busy = bool(active_job is not None and not active_job.done)
    return {
        "status": "busy" if is_busy else "ready",
        "engine": "mflux-worker",
        "active_job_id": runtime.active_job_id if is_busy else None,
        "loaded_model_id": runtime.active_model_id if is_busy else None,
        "memory_used_gb": used_gb,
        "memory_total_gb": total_gb,
        "server_rss_mb": server_rss_mb,
        "worker_rss_gb": worker_rss_gb,
        "idle_seconds": round(time.time() - runtime.last_activity_at, 1),
        "model_dir": model_dir or str(DEFAULT_MODEL_DIR),
    }


@app.get("/v1/models")
def list_models(model_dir: str | None = None) -> dict[str, Any]:
    base = Path(model_dir) if model_dir else DEFAULT_MODEL_DIR
    return {"data": runtime.list_models(base), "model_dir": str(base)}


@app.post("/v1/images/generations", status_code=202)
def create_generation(req: ImageRequest) -> dict[str, Any]:
    job = runtime.start_job(req)
    return {"job_id": job.job_id, "status": job.status}


@app.post("/v1/images/edits", status_code=202)
def create_edit(req: ImageRequest) -> dict[str, Any]:
    job = runtime.start_job(req)
    return {"job_id": job.job_id, "status": job.status}


@app.get("/v1/jobs/{job_id}")
def get_job(job_id: str) -> dict[str, Any]:
    job = runtime.jobs.get(job_id)
    if not job:
        raise HTTPException(status_code=404, detail="작업을 찾을 수 없습니다.")
    return job.snapshot()


@app.get("/v1/jobs/{job_id}/events")
async def stream_job_events(job_id: str) -> StreamingResponse:
    job = runtime.jobs.get(job_id)
    if not job:
        raise HTTPException(status_code=404, detail="작업을 찾을 수 없습니다.")

    async def event_generator():
        idx = 0
        yield f"data: {json.dumps(job.snapshot(), ensure_ascii=False)}\n\n"
        while True:
            with runtime.lock:
                pending = job.events[idx:]
                idx = len(job.events)
                is_done = job.done
            for ev in pending:
                yield f"data: {json.dumps(ev, ensure_ascii=False)}\n\n"
            if is_done:
                yield "data: [DONE]\n\n"
                break
            await asyncio.sleep(0.25)

    return StreamingResponse(event_generator(), media_type="text/event-stream")


@app.post("/v1/jobs/{job_id}/cancel")
def cancel_job(job_id: str) -> dict[str, Any]:
    return runtime.cancel_job(job_id)


@app.post("/v1/models/unload")
def unload_models() -> dict[str, Any]:
    res = runtime.cancel_job(None)
    return {"unloaded": True, "active_worker_stopped": res["cancelled"]}


@app.post("/v1/models/download", status_code=202)
def start_download(req: DownloadRequest) -> dict[str, Any]:
    dl = runtime.start_download(req)
    return {
        "download_id": dl.download_id,
        "model_id": dl.model_id,
        "status": dl.status,
        "message": dl.message,
    }


@app.get("/v1/models/download/{download_id}")
def get_download(download_id: str) -> dict[str, Any]:
    dl = runtime.downloads.get(download_id)
    if not dl:
        raise HTTPException(status_code=404, detail="다운로드 작업을 찾을 수 없습니다.")
    return {
        "download_id": dl.download_id,
        "model_id": dl.model_id,
        "repo_id": dl.repo_id,
        "target_dir": dl.target_dir,
        "status": dl.status,
        "message": dl.message,
        "done": dl.done,
        "logs": dl.logs[-10:],
    }
