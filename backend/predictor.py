"""Adaptor service antara FastAPI dan pipeline inferensi ANPR."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import joblib
import numpy as np

from config import DEFAULT_MODEL_PATH
from features import feature_dim
from plate_decoder import read_plate


class ModelNotLoadedError(RuntimeError):
    """Dilempar saat model ML belum tersedia atau gagal dimuat."""


class PlateNotDetectedError(ValueError):
    """Dilempar saat tidak ada plat nomor yang berhasil dideteksi pada gambar."""


@dataclass(frozen=True)
class PlatePrediction:
    """Hasil terstandar inferensi plat nomor kendaraan."""

    plate_number: str
    confidence: float
    bbox: list[int] | None = None


def resolve_model_path(model_path: str | Path | None = None) -> Path:
    """Menentukan path absolut file model .joblib."""
    raw_path = model_path or os.getenv("MODEL_PATH") or DEFAULT_MODEL_PATH
    return Path(raw_path).expanduser().resolve()


def load_model(model_path: str | Path | None = None) -> Any:
    """Memuat model ML (.joblib) satu kali saat startup aplikasi."""
    resolved_path = resolve_model_path(model_path)
    if not resolved_path.is_file():
        raise FileNotFoundError(
            f"File model tidak ditemukan di: {resolved_path}. "
            "Jalankan 'python model_trainer.py' atau atur env MODEL_PATH."
        )
    saved = joblib.load(resolved_path)
    if isinstance(saved, dict) and "model" in saved:
        expected_dim = feature_dim()
        saved_dim = saved.get("dim")
        if saved_dim is not None and saved_dim != expected_dim:
            raise ValueError(
                f"Dimensi fitur model ({saved_dim}) tidak cocok dengan pipeline ({expected_dim})."
            )
        return saved["model"]
    return saved


def _normalize_bbox(raw_bbox: Any) -> list[int] | None:
    if raw_bbox is None:
        return None
    if isinstance(raw_bbox, np.ndarray):
        raw_bbox = raw_bbox.tolist()
    if isinstance(raw_bbox, (list, tuple)) and len(raw_bbox) == 4:
        return [int(round(float(coord))) for coord in raw_bbox]
    return None


def _normalize_confidence(raw_confidence: Any) -> float:
    score = float(raw_confidence)
    if score > 1.0:
        score = score / 100.0
    return max(0.0, min(1.0, score))


def predict_plate(img_bgr: np.ndarray, model: Any) -> PlatePrediction:
    """Menjalankan pipeline read_plate pada gambar OpenCV BGR dan menormalisasi hasil."""
    if model is None:
        raise ModelNotLoadedError(
            "Model ML belum dimuat. Periksa endpoint /health untuk detail error model."
        )
    if img_bgr is None or img_bgr.size == 0:
        raise ValueError("Gambar OpenCV BGR kosong atau tidak valid.")

    raw_result = read_plate(img_bgr, model)
    plate_number = str(raw_result.get("plate_number") or "").strip()
    if not plate_number:
        raise PlateNotDetectedError("Plat nomor tidak terdeteksi pada gambar.")

    return PlatePrediction(
        plate_number=plate_number.upper(),
        confidence=_normalize_confidence(raw_result.get("confidence", 0.0)),
        bbox=_normalize_bbox(raw_result.get("bbox")),
    )
