"""Tahap klasifikasi karakter, decoding tata bahasa plat Indonesia, dan pemilihan kandidat terbaik."""

from __future__ import annotations

from typing import Any

import numpy as np

from char_segmenter import segment_chars
from config import CLASSES, DIGITS, FIRST_OK, LETTERS, PRIOR_D
from features import extract_features
from plate_detector import find_plate_candidates


def decode_plate(
    chars: list[np.ndarray],
    clf_model: Any,
    boxes: list[tuple[int, int, int, int]] | None = None,
) -> tuple[str, list[tuple[str, float, list[tuple[str, float]]]]]:
    """Mendekode urutan karakter menjadi string plat sesuai pola [1-2 Huruf] [1-4 Angka] [0-3 Huruf]."""
    if not chars:
        return "", []

    probs = clf_model.predict_proba([extract_features(c) for c in chars])
    n = len(chars)
    best_sc, best_seq, best_split = -1e18, None, (1, max(1, n - 2))

    gaps: list[int] = []
    med_w = 1.0
    if boxes is not None and len(boxes) == n and n > 1:
        gaps = [boxes[i + 1][0] - (boxes[i][0] + boxes[i][2]) for i in range(n - 1)]
        med_w = max(float(np.median([b[2] for b in boxes])), 1.0)

    for p in (1, 2):
        for d in range(1, 5):
            s = n - p - d
            if not (0 <= s <= 3) or (p == 2 and s == 0):
                continue
            seq: list[str] = []
            sc = PRIOR_D[d]
            if gaps:
                split_idxs = {p - 1} | ({p + d - 1} if s > 0 else set())
                for gi, gap in enumerate(gaps):
                    rel_g = gap / med_w
                    sc += (
                        (1.6 if rel_g > 0.35 else -0.8)
                        if gi in split_idxs
                        else (-1.4 if rel_g > 0.45 else 0.25)
                    )

            for i in range(n):
                allowed = (
                    (FIRST_OK if i == 0 else LETTERS)
                    if i < p
                    else (DIGITS if i < p + d else LETTERS)
                )
                best_c, best_p = "A", -1.0
                for idx, ch in enumerate(CLASSES):
                    if ch in allowed and probs[i][idx] > best_p:
                        best_p, best_c = float(probs[i][idx]), ch
                seq.append(best_c)
                sc += float(np.log(max(best_p, 1e-6)))

            if sc > best_sc:
                best_sc, best_seq, best_split = sc, seq, (p, d)

    if best_seq is None:
        best_seq = [CLASSES[int(np.argmax(p))] for p in probs]

    p_best, d_best = best_split
    res: list[str] = []
    info: list[tuple[str, float, list[tuple[str, float]]]] = []
    for i, c in enumerate(best_seq):
        if i in (p_best, p_best + d_best):
            res.append(" ")
        res.append(c)
        top2 = np.argsort(probs[i])[::-1][:2]
        info.append(
            (
                c,
                float(probs[i][CLASSES.index(c)]),
                [(CLASSES[j], float(probs[i][j])) for j in top2],
            )
        )
    return "".join(res).strip(), info


def score_plate_candidate(
    chars: list[np.ndarray],
    boxes: list[tuple[int, int, int, int]],
    info: list[tuple[str, float, list[tuple[str, float]]]],
    det_prior: float = 0.0,
    text: str = "",
) -> float:
    """Memberi skor kelayakan kandidat plat berdasarkan confidence, spasi grup, dan kelurusan."""
    n = len(chars)
    if not (5 <= n <= 9) or len(info) != n:
        return -1e9
    mean_conf = float(np.mean([it[1] for it in info]))
    min_conf = float(np.min([it[1] for it in info]))
    gaps = [boxes[i + 1][0] - (boxes[i][0] + boxes[i][2]) for i in range(n - 1)]
    med_w = float(np.median([b[2] for b in boxes]))
    wide_gaps = sum(1 for g in gaps if g > 0.40 * med_w)
    spacing_bonus = 0.50 if wide_gaps == 2 else (0.15 if wide_gaps == 1 else -0.35)
    complete_bonus = 0.85 if len(text.split()) == 3 else -0.50

    hs = np.array([b[3] for b in boxes], dtype=np.float32)
    xs = np.array([b[0] + b[2] / 2.0 for b in boxes], dtype=np.float32)
    cys = np.array([b[1] + b[3] / 2.0 for b in boxes], dtype=np.float32)
    mean_h = max(float(np.mean(hs)), 1.0)
    slope, intercept = np.polyfit(xs, cys, 1)
    curved_penalty = 3.5 * (
        float(np.mean(np.abs(cys - (slope * xs + intercept)))) / mean_h
    ) + float(np.std(hs) / mean_h)

    len_bonus = 1.35 if 7 <= n <= 8 else (0.30 if n == 6 else 0.0)
    prior_bonus = 0.25 if det_prior >= 180.0 else 0.0
    return (
        mean_conf
        + 0.3 * min_conf
        + spacing_bonus
        + complete_bonus
        + len_bonus
        + prior_bonus
        - curved_penalty
    )


def read_plate(img_bgr: np.ndarray, clf_model: Any) -> dict[str, Any]:
    """Menjalankan pipeline ANPR penuh pada gambar OpenCV BGR dan mengembalikan hasil terstruktur."""
    cands = find_plate_candidates(img_bgr, top_k=22)
    evaluated: list[tuple[float, str, np.ndarray, list[Any]]] = []

    for plate, pts, det_prior, _ in cands:
        chars, boxes, _, _ = segment_chars(plate)
        if not (4 <= len(chars) <= 9):
            continue
        text, info = decode_plate(chars, clf_model, boxes)
        sc = score_plate_candidate(chars, boxes, info, det_prior, text)
        evaluated.append((sc, text, pts, info))

    evaluated.sort(key=lambda t: t[0], reverse=True)
    if evaluated:
        _, text, pts, info = evaluated[0]
    else:
        plate, pts, _, _ = cands[0]
        chars, boxes, _, _ = segment_chars(plate)
        text, info = decode_plate(chars, clf_model, boxes)

    confidence = float(np.mean([it[1] for it in info])) if info else 0.0
    bbox = [
        int(pts[:, 0].min()),
        int(pts[:, 1].min()),
        int(pts[:, 0].max()),
        int(pts[:, 1].max()),
    ]
    return {
        "plate_number": text,
        "confidence": confidence,
        "bbox": bbox,
    }
