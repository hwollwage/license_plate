"""Tahap preprocessing karakter dan ekstraksi fitur HOG + zoning + proyeksi."""

from __future__ import annotations

import cv2
import numpy as np
from skimage.feature import hog

from config import SIZE


def norm_char(crop: np.ndarray) -> np.ndarray:
    """Menormalisasi crop karakter biner ke ukuran persegi 32x32 piksel dengan padding."""
    h, w = crop.shape
    side = max(h, w)
    square = np.zeros((side, side), np.uint8)
    square[(side - h) // 2 : (side - h) // 2 + h, (side - w) // 2 : (side - w) // 2 + w] = crop
    square = cv2.copyMakeBorder(
        square, side // 8, side // 8, side // 8, side // 8, cv2.BORDER_CONSTANT, value=0
    )
    return cv2.resize(square, (SIZE, SIZE), interpolation=cv2.INTER_AREA)


def extract_features(crop: np.ndarray) -> np.ndarray:
    """Mengekstrak vektor fitur gabungan HOG, rasio aspek, kepadatan, zoning, dan proyeksi."""
    nc = norm_char(crop)
    h_feat = hog(nc, orientations=9, pixels_per_cell=(4, 4), cells_per_block=(2, 2))
    h, w = crop.shape
    aspect = min(w / max(h, 1.0), 1.5)
    fill = np.count_nonzero(crop) / max(w * h, 1.0)
    zones = cv2.resize(nc, (8, 8), interpolation=cv2.INTER_AREA).flatten() / 255.0
    col_p = cv2.resize(nc, (12, 1), interpolation=cv2.INTER_AREA).flatten() / 255.0
    row_p = cv2.resize(nc, (1, 12), interpolation=cv2.INTER_AREA).flatten() / 255.0
    return np.concatenate([h_feat, [aspect, fill], zones, col_p, row_p])


def feature_dim() -> int:
    """Mengembalikan panjang vektor fitur yang dihasilkan oleh extract_features."""
    return len(extract_features(np.zeros((16, 16), np.uint8)))
