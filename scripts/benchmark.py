#!/usr/bin/env python3
"""
LocalImage Mac mini M6 24GB 실측 벤치마크 스크립트.
엔진(127.0.0.1:8120)에 T2I 요청을 보내고 로드 시간, 총 소요 시간, 피크 메모리, 종료 후 메모리 반환을 출력합니다.
"""
from __future__ import annotations

import json
import sys
import time
import urllib.request

BASE = "http://127.0.0.1:8120"


def post_json(path: str, payload: dict) -> dict:
    req = urllib.request.Request(
        BASE + path,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))


def get_json(path: str) -> dict:
    with urllib.request.urlopen(BASE + path, timeout=10) as resp:
        return json.loads(resp.read().decode("utf-8"))


def run_benchmark(model_id: str, prompt: str, steps: int, width: int = 1024, height: int = 1024) -> None:
    print(f"\n=== 벤치마크 시작: {model_id} ({width}x{height}, {steps} steps) ===")
    before = get_json("/v1/health")
    print(f"시작 전 메모리: {before['memory_used_gb']} / {before['memory_total_gb']} GB (서버 RSS {before['server_rss_mb']} MB)")

    res = post_json(
        "/v1/images/generations",
        {
            "model_id": model_id,
            "prompt": prompt,
            "width": width,
            "height": height,
            "steps": steps,
            "seed": 42,
            "low_ram": True,
        },
    )
    job_id = res["job_id"]
    print(f"Job ID: {job_id}")

    last_msg = ""
    while True:
        snap = get_json(f"/v1/jobs/{job_id}")
        msg = f"[{snap['phase']}] {snap['message']} ({snap['elapsed_seconds']}s)"
        if msg != last_msg:
            print(" ", msg)
            last_msg = msg
        if snap["status"] in ("completed", "failed", "cancelled"):
            print("최종 결과:", json.dumps(snap, ensure_ascii=False, indent=2))
            break
        time.sleep(1.5)

    time.sleep(1.0)
    after = get_json("/v1/health")
    print(f"완료 후 메모리: {after['memory_used_gb']} / {after['memory_total_gb']} GB (워커 RSS {after['worker_rss_gb']} GB)")


if __name__ == "__main__":
    target = sys.argv[1] if len(sys.argv) > 1 else "all"
    if target in ("all", "flux3"):
        run_benchmark(
            "flux3-klein-mlx-8bit",
            "A cozy wooden bakery storefront at dawn on a wet cobblestone street, warm amber glow inside, fresh bread in the window, photorealistic, sharp focus",
            steps=16,
        )
    if target in ("all", "qwen21"):
        run_benchmark(
            "qwen-image-2.1-turbo-mlx-4bit",
            "서울 남산타워가 보이는 카페 창가, 나무 간판에 깔끔하게 '로컬 이미지'라고 적힌 한글 네온 사인, 따뜻한 석양빛, 사실적인 사진",
            steps=8,
        )
    if target in ("qwen21-8bit",):
        run_benchmark(
            "qwen-image-2.1-turbo-mlx-8bit",
            "서울 남산타워가 보이는 카페 창가, 나무 간판에 깔끔하게 '로컬 이미지'라고 적힌 한글 네온 사인, 따뜻한 석양빛, 사실적인 사진",
            steps=8,
        )
