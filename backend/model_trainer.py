"""Generator sampel karakter sintetis dan pelatihan ensemble SVM RBF + ExtraTrees."""

from __future__ import annotations

import glob
import os
import random
from pathlib import Path
from typing import Any

import cv2
import joblib
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from sklearn.ensemble import ExtraTreesClassifier, VotingClassifier
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler
from sklearn.svm import SVC

from config import CLASSES, DEFAULT_MODEL_PATH, discover_font_paths
from features import extract_features, feature_dim


def synth_char(char: str, font: ImageFont.FreeTypeFont) -> np.ndarray:
    """Membuat gambar karakter sintetis dengan variasi rotasi, morfologi, dan resolusi."""
    img = Image.new("L", (64, 64), 0)
    draw = ImageDraw.Draw(img)
    bb = draw.textbbox((0, 0), char, font=font)
    w, h = bb[2] - bb[0], bb[3] - bb[1]
    draw.text(((64 - w) // 2 - bb[0], (64 - h) // 2 - bb[1]), char, fill=255, font=font)
    arr = np.array(img)

    matrix = cv2.getRotationMatrix2D(
        (32, 32), random.uniform(-6, 6), random.uniform(0.92, 1.06)
    )
    arr = cv2.warpAffine(arr, matrix, (64, 64))
    if random.random() < 0.5:
        arr = cv2.GaussianBlur(arr, (3, 3), 0)
    arr = cv2.threshold(arr, 127, 255, cv2.THRESH_BINARY)[1]

    morph_op = random.choice([0, 1, 2])
    if morph_op == 1:
        arr = cv2.erode(arr, np.ones((2, 2), np.uint8))
    elif morph_op == 2:
        arr = cv2.dilate(arr, np.ones((2, 2), np.uint8))

    ys, xs = np.nonzero(arr)
    if len(ys) == 0:
        return np.full((10, 10), 255, np.uint8)
    crop = arr[ys.min() : ys.max() + 1, xs.min() : xs.max() + 1]

    if char in ("0", "O") and random.random() < 0.45:
        ch_t, cw_t = crop.shape
        cv2.line(
            crop,
            (int(cw_t * 0.25), int(ch_t * 0.78)),
            (int(cw_t * 0.75), int(ch_t * 0.22)),
            255,
            2,
        )

    min_f = 0.70 if char in ("W", "M") else 0.48
    max_f = 0.98 if char in ("W", "M") else 0.85
    width_factor = random.uniform(min_f, max_f)
    ch, cw = crop.shape
    crop = cv2.resize(
        crop, (max(3, int(cw * width_factor)), ch), interpolation=cv2.INTER_AREA
    )
    crop = cv2.threshold(crop, 127, 255, cv2.THRESH_BINARY)[1]

    if random.random() < 0.55:
        sc = random.uniform(0.40, 0.70)
        small = cv2.resize(
            crop,
            (max(6, int(crop.shape[1] * sc)), max(10, int(crop.shape[0] * sc))),
            interpolation=cv2.INTER_AREA,
        )
        crop = cv2.resize(
            small, (crop.shape[1], crop.shape[0]), interpolation=cv2.INTER_NEAREST
        )
    return crop


def get_ml_model(
    model_path: str | Path | None = None,
    force_retrain: bool = False,
) -> Any:
    """Memuat model ensemble dari joblib atau melatih ulang jika diminta."""
    target_path = Path(model_path or DEFAULT_MODEL_PATH)
    dim = feature_dim()

    if target_path.exists() and not force_retrain:
        saved = joblib.load(target_path)
        if isinstance(saved, dict) and saved.get("dim") == dim:
            return saved["model"]
        if hasattr(saved, "predict_proba"):
            return saved

    font_paths = discover_font_paths()
    if not font_paths:
        raise RuntimeError(
            "Tidak ada font TTF lokal ditemukan untuk melatih model sintetis."
        )

    fonts = [ImageFont.truetype(path, 48) for path in font_paths]
    features_list: list[np.ndarray] = []
    labels_list: list[str] = []
    n_each = max(90, 360 // len(fonts))

    for char in CLASSES:
        for font in fonts:
            for _ in range(n_each):
                features_list.append(extract_features(synth_char(char, font)))
                labels_list.append(char)

    real_chars_dir = Path(__file__).resolve().parent / "real_chars"
    for char in CLASSES:
        for fp in glob.glob(str(real_chars_dir / char / "*.png")):
            im = cv2.imread(fp, cv2.IMREAD_GRAYSCALE)
            if im is not None and im.size > 0:
                for _ in range(15):
                    matrix = cv2.getRotationMatrix2D(
                        (im.shape[1] / 2, im.shape[0] / 2), random.uniform(-5, 5), 1.0
                    )
                    aug = cv2.warpAffine(im, matrix, (im.shape[1], im.shape[0]))
                    features_list.append(
                        extract_features(cv2.threshold(aug, 127, 255, cv2.THRESH_BINARY)[1])
                    )
                    labels_list.append(char)

    print(
        f"Melatih Ensemble ML (SVM RBF + ExtraTrees) pada {len(features_list)} sampel ({dim} fitur)..."
    )
    svm_clf = make_pipeline(
        StandardScaler(), SVC(kernel="rbf", C=10, gamma="scale", probability=True)
    )
    et_clf = ExtraTreesClassifier(n_estimators=220, random_state=42, n_jobs=-1)
    ensemble = VotingClassifier(
        estimators=[("svm", svm_clf), ("et", et_clf)],
        voting="soft",
        weights=[2, 1],
    )
    ensemble.fit(features_list, labels_list)

    target_path.parent.mkdir(parents=True, exist_ok=True)
    joblib.dump({"model": ensemble, "dim": dim}, target_path)
    print(f"Model disimpan ke {target_path}")
    return ensemble


if __name__ == "__main__":
    retrain = os.getenv("FORCE_RETRAIN", "0") == "1"
    get_ml_model(force_retrain=retrain)
