"""Tahap segmentasi karakter dari area plat hasil warp menggunakan CLAHE dan thresholding adaptif."""

from __future__ import annotations

import cv2
import numpy as np


def clean_touching_borders(th: np.ndarray) -> np.ndarray:
    """Menghapus piksel bingkai di tepi gambar biner agar tidak menyatu dengan karakter."""
    H, W = th.shape
    res = th.copy()
    res[0:3, :] = 0
    res[H - 3 : H, :] = 0
    res[:, 0:3] = 0
    res[:, W - 3 : W] = 0
    return res


def is_valid_char_region(gray_crop: np.ndarray, bin_crop: np.ndarray) -> bool:
    """Memastikan kandidat kontur memiliki kontras yang cukup antara karakter dan latar."""
    fg = gray_crop[bin_crop > 0]
    bg = gray_crop[bin_crop == 0]
    if fg.size == 0 or bg.size == 0:
        return False
    return (
        abs(float(np.mean(fg)) - float(np.mean(bg))) >= 16.0
        and float(np.std(gray_crop)) >= 18.0
    )


def segment_chars(
    plate: np.ndarray,
) -> tuple[list[np.ndarray], list[tuple[int, int, int, int]], np.ndarray, str]:
    """Mensegmentasi crop karakter individual beserta koordinat kotak pembatasnya."""
    H0, W0 = plate.shape[:2]
    target_h = 110
    sc = target_h / max(H0, 1)
    new_w = max(100, int(W0 * sc))
    plate_rs = cv2.resize(plate, (new_w, target_h), interpolation=cv2.INTER_CUBIC)
    H, W = plate_rs.shape[:2]

    gray = cv2.cvtColor(plate_rs, cv2.COLOR_BGR2GRAY)
    gray_eq = cv2.createCLAHE(clipLimit=2.5, tileGridSize=(8, 8)).apply(gray)
    blur = cv2.GaussianBlur(gray_eq, (3, 3), 0)

    roi_med = float(
        np.median(blur[int(0.10 * H) : int(0.65 * H), int(0.08 * W) : int(0.92 * W)])
    )
    if roi_med > 125.0:
        cands = [
            ("otsu-inv", cv2.threshold(blur, 0, 255, cv2.THRESH_BINARY_INV + cv2.THRESH_OTSU)[1]),
            (
                "adaptif-gelap",
                cv2.adaptiveThreshold(
                    blur, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C, cv2.THRESH_BINARY_INV, 25, 9
                ),
            ),
        ]
    elif roi_med < 105.0:
        cands = [
            (
                "adaptif-terang",
                cv2.adaptiveThreshold(
                    blur, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C, cv2.THRESH_BINARY, 25, -9
                ),
            ),
            ("otsu", cv2.threshold(blur, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)[1]),
        ]
    else:
        cands = [
            ("otsu-inv", cv2.threshold(blur, 0, 255, cv2.THRESH_BINARY_INV + cv2.THRESH_OTSU)[1]),
            (
                "adaptif-terang",
                cv2.adaptiveThreshold(
                    blur, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C, cv2.THRESH_BINARY, 25, -9
                ),
            ),
            ("otsu", cv2.threshold(blur, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)[1]),
            (
                "adaptif-gelap",
                cv2.adaptiveThreshold(
                    blur, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C, cv2.THRESH_BINARY_INV, 25, 9
                ),
            ),
        ]

    best_boxes: list[tuple[int, int, int, int]] = []
    best_th = cands[0][1]
    best_mode = ""
    best_score = -1.0

    for mode, raw_th in cands:
        th = clean_touching_borders(raw_th)
        cnts, _ = cv2.findContours(th, cv2.RETR_LIST, cv2.CHAIN_APPROX_SIMPLE)
        boxes: list[tuple[int, int, int, int]] = []
        for c in cnts:
            x, y, w, h = cv2.boundingRect(c)
            ar = w / max(h, 1)
            if (
                0.17 * H <= h <= 0.88 * H
                and 0.14 <= ar <= 1.25
                and y < 0.68 * H
                and w < 0.25 * W
            ):
                if is_valid_char_region(gray_eq[y : y + h, x : x + w], th[y : y + h, x : x + w]):
                    boxes.append((x, y, w, h))

        if len(boxes) < 4:
            continue

        best_grp: list[tuple[int, int, int, int]] = []
        for ref in boxes:
            rh, rcy = ref[3], ref[1] + ref[3] / 2.0
            grp = [
                b
                for b in boxes
                if 0.65 * rh <= b[3] <= 1.38 * rh
                and abs((b[1] + b[3] / 2.0) - rcy) < 0.28 * rh
            ]
            if len(grp) > len(best_grp):
                best_grp = grp

        if len(best_grp) < 4:
            continue

        med_h = float(np.median([b[3] for b in best_grp]))
        med_cy = float(np.median([b[1] + b[3] / 2.0 for b in best_grp]))
        filt = sorted(best_grp, key=lambda b: b[0])

        clean: list[tuple[int, int, int, int]] = []
        nested = 0
        for b in filt:
            if clean:
                px, py, pw, ph = clean[-1]
                ov = max(0, min(px + pw, b[0] + b[2]) - max(px, b[0]))
                if ov > 0.15 * min(pw, b[2]):
                    nested += 1
                    if b[2] * b[3] > pw * ph:
                        clean[-1] = b
                    continue
            clean.append(b)

        while (
            len(clean) > 4
            and (clean[1][0] - (clean[0][0] + clean[0][2])) > 2.10 * med_h
        ):
            clean.pop(0)
        while (
            len(clean) > 4
            and (clean[-1][0] - (clean[-2][0] + clean[-2][2])) > 2.10 * med_h
        ):
            clean.pop()
        while len(clean) > 9:
            w_idx = int(
                np.argmax(
                    [
                        abs(b[3] - med_h) + abs((b[1] + b[3] / 2.0) - med_cy)
                        for b in clean
                    ]
                )
            )
            clean.pop(w_idx)

        if 4 <= len(clean) <= 9:
            h_std = np.std([b[3] for b in clean]) / max(med_h, 1)
            cy_std = np.std([b[1] + b[3] / 2 for b in clean]) / max(med_h, 1)
            len_bonus = (
                6.0 if 7 <= len(clean) <= 8 else (2.5 if len(clean) == 6 else 0.0)
            )
            span_ratio = (clean[-1][0] + clean[-1][2] - clean[0][0]) / float(W)
            score = (
                len(clean) * 2.0
                + len_bonus
                + 2.5 * span_ratio
                - 3.0 * (h_std + cy_std)
                - 1.5 * nested
            )
            if score > best_score:
                best_score, best_boxes, best_th, best_mode = score, clean, th, mode

    chars: list[np.ndarray] = []
    orig_boxes: list[tuple[int, int, int, int]] = []
    sx, sy = W0 / float(new_w), H0 / float(target_h)
    for x, y, w, h in best_boxes:
        crop = best_th[y : y + h, x : x + w]
        n_lbl, lbls, stats, _ = cv2.connectedComponentsWithStats(crop)
        ccrop = np.zeros_like(crop)
        for idx_l in range(1, n_lbl):
            if stats[idx_l, cv2.CC_STAT_AREA] >= 0.05 * w * h:
                ccrop[lbls == idx_l] = 255
        chars.append(ccrop if np.count_nonzero(ccrop) > 0 else crop)
        orig_boxes.append((int(x * sx), int(y * sy), int(w * sx), int(h * sy)))

    return (
        chars,
        orig_boxes,
        cv2.resize(best_th, (W0, H0), interpolation=cv2.INTER_NEAREST),
        best_mode,
    )
