from __future__ import annotations

import logging
import time
from contextlib import asynccontextmanager
from typing import Any

import cv2
import numpy as np
from fastapi import FastAPI, File, HTTPException, Request, UploadFile, status
from fastapi.middleware.cors import CORSMiddleware

from predictor import (
    ModelNotLoadedError,
    PlateNotDetectedError,
    load_model,
    predict_plate,
    resolve_model_path,
)

logger = logging.getLogger("anpr_backend")

ALLOWED_IMAGE_CONTENT_TYPES = {
    "image/jpeg",
    "image/jpg",
    "image/png",
    "image/webp",
}


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Memuat model ML satu kali saat server startup dan membersihkannya saat shutdown."""
    model_path = resolve_model_path()
    app.state.model = None
    app.state.model_path = str(model_path)
    app.state.model_error = None

    try:
        app.state.model = load_model(model_path)
        logger.info("Model ANPR berhasil dimuat dari %s", model_path)
    except Exception as exc:  # noqa: BLE001
        app.state.model_error = str(exc)
        logger.warning("Model ANPR belum dimuat saat startup: %s", exc)

    yield

    app.state.model = None


app = FastAPI(
    title="Indonesian ANPR API",
    description="Backend FastAPI untuk deteksi dan pembacaan plat nomor kendaraan Indonesia.",
    version="1.0.0",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/health")
async def health_check(request: Request) -> dict[str, Any]:
    """Mengecek status server FastAPI dan kesiapan model ML."""
    model_loaded = request.app.state.model is not None
    return {
        "status": "ok" if model_loaded else "degraded",
        "model_loaded": model_loaded,
        "model_path": request.app.state.model_path,
        "error": request.app.state.model_error,
    }


@app.post("/predict")
async def predict_endpoint(
    request: Request,
    file: UploadFile = File(...),
) -> dict[str, Any]:
    """Menerima file gambar multipart, menjalankan inferensi ANPR, dan mengembalikan JSON."""
    content_type = (file.content_type or "").lower().split(";")[0].strip()
    if content_type not in ALLOWED_IMAGE_CONTENT_TYPES:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Tipe file tidak valid ({content_type or 'unknown'}). "
                "Gunakan gambar JPEG, PNG, atau WEBP."
            ),
        )

    contents = await file.read()
    if not contents:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="File gambar kosong.",
        )

    np_buffer = np.frombuffer(contents, np.uint8)
    img_bgr = cv2.imdecode(np_buffer, cv2.IMREAD_COLOR)
    if img_bgr is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Gambar tidak valid atau gagal didecode dengan OpenCV.",
        )

    start_time = time.perf_counter()
    try:
        prediction = predict_plate(img_bgr, request.app.state.model)
    except PlateNotDetectedError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=str(exc),
        ) from exc
    except ModelNotLoadedError as exc:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(exc),
        ) from exc
    except Exception as exc:  # noqa: BLE001
        logger.exception("Terjadi error internal saat inferensi plat.")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Gagal memproses inferensi: {exc}",
        ) from exc

    processing_time_ms = round((time.perf_counter() - start_time) * 1000)

    return {
        "success": True,
        "plate_number": prediction.plate_number,
        "confidence": round(prediction.confidence, 4),
        "bbox": prediction.bbox,
        "processing_time_ms": processing_time_ms,
    }
