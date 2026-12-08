"""Tahap lokalisasi kandidat plat nomor menggunakan Haar Cascade, morfologi, dan perspektif warp."""

from __future__ import annotations

import cv2
import numpy as np

PLATE_CASCADE = (
    cv2.CascadeClassifier(
        cv2.data.haarcascades + "haarcascade_russian_plate_number.xml"
    )
    if hasattr(cv2, "CascadeClassifier") and hasattr(cv2, "data")
    else None
)


def order_pts(pts: np.ndarray) -> np.ndarray:
    """Mengurutkan 4 titik sudut menjadi [kiri-atas, kanan-atas, kanan-bawah, kiri-bawah]."""
    pts = pts.reshape(4, 2).astype(np.float32)
    s = pts.sum(1)
    d = np.diff(pts, axis=1).ravel()
    return np.array(
        [pts[np.argmin(s)], pts[np.argmin(d)], pts[np.argmax(s)], pts[np.argmax(d)]],
        np.float32,
    )


def warp_quad(img: np.ndarray, pts: np.ndarray) -> np.ndarray:
    """Meluruskan area plat miring ke bidang datar dengan transformasi perspektif."""
    rect = order_pts(pts)
    w = int(max(np.linalg.norm(rect[1] - rect[0]), np.linalg.norm(rect[2] - rect[3])))
    h = int(max(np.linalg.norm(rect[3] - rect[0]), np.linalg.norm(rect[2] - rect[1])))
    w, h = max(w, 280), max(h, 80)
    dst = np.array([[0, 0], [w - 1, 0], [w - 1, h - 1], [0, h - 1]], np.float32)
    return cv2.warpPerspective(img, cv2.getPerspectiveTransform(rect, dst), (w, h))


def is_clean_plate_bg(bgr_crop: np.ndarray) -> bool:
    """Menyaring area kandidat agar bukan latar belakang berwarna jenuh/vegetasi."""
    if bgr_crop.size == 0:
        return False
    hsv = cv2.cvtColor(bgr_crop, cv2.COLOR_BGR2HSV)
    if float(np.mean(hsv[:, :, 1])) > 55.0:
        return False
    h_ch, s_ch = hsv[:, :, 0], hsv[:, :, 1]
    return float(np.mean((h_ch >= 32) & (h_ch <= 90) & (s_ch > 35))) <= 0.18


def find_plate_candidates(
    img: np.ndarray, top_k: int = 22
) -> list[tuple[np.ndarray, np.ndarray, float, str]]:
    """Menemukan hingga top_k kandidat area plat nomor beserta hasil warp-nya."""
    H, W = img.shape[:2]
    scale = 1280.0 / max(H, W)
    small = (
        cv2.resize(img, (int(W * scale), int(H * scale))) if scale < 1 else img.copy()
    )
    sh, sw = small.shape[:2]
    gray = cv2.cvtColor(small, cv2.COLOR_BGR2GRAY)
    inv_sc = 1.0 / (scale if scale < 1 else 1.0)
    raw_boxes: list[tuple[float, np.ndarray, str]] = []

    if PLATE_CASCADE is not None and not PLATE_CASCADE.empty():
        rects = PLATE_CASCADE.detectMultiScale(
            gray, scaleFactor=1.06, minNeighbors=3, minSize=(36, 12)
        )
        for x, y, w, h in rects:
            px, py = int(w * 0.12), int(h * 0.12)
            x1, y1 = max(0, x - px), max(0, y - py)
            x2, y2 = min(sw, x + w + px), min(sh, y + h + py)
            if is_clean_plate_bg(small[y1:y2, x1:x2]):
                pts = (
                    np.array([[x1, y1], [x2, y1], [x2, y2], [x1, y2]], np.float32)
                    * inv_sc
                )
                raw_boxes.append((195.0, pts, "haar"))

    for k_w in (max(17, int(sw * 0.045)), max(25, int(sw * 0.085))):
        rect_k = cv2.getStructuringElement(cv2.MORPH_RECT, (k_w, 5))
        sq_k = cv2.getStructuringElement(cv2.MORPH_RECT, (3, 3))
        for morph_op, m_name in (
            (cv2.MORPH_BLACKHAT, "blackhat"),
            (cv2.MORPH_TOPHAT, "tophat"),
        ):
            m_img = cv2.morphologyEx(gray, morph_op, rect_k)
            gx = cv2.convertScaleAbs(cv2.Sobel(m_img, cv2.CV_32F, 1, 0, ksize=3))
            gx = cv2.morphologyEx(
                cv2.GaussianBlur(gx, (3, 3), 0), cv2.MORPH_CLOSE, rect_k
            )
            _, th = cv2.threshold(gx, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)
            th = cv2.dilate(cv2.erode(th, sq_k, iterations=1), sq_k, iterations=2)

            cnts, _ = cv2.findContours(th, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
            for contour in sorted(cnts, key=cv2.contourArea, reverse=True)[:35]:
                (rcx, rcy), (rw, rh), angle = cv2.minAreaRect(contour)
                if rw < rh:
                    rw, rh = rh, rw
                    angle += 90.0
                if abs(angle) > 28.0:
                    continue
                if abs(angle) <= 8.0:
                    angle = 0.0
                ar = rw / max(rh, 1.0)
                if not (45 <= rw <= sw * 0.98 and 14 <= rh <= sh * 0.78 and 1.8 <= ar <= 6.2):
                    continue
                x, y, w, h = cv2.boundingRect(contour)
                if not is_clean_plate_bg(
                    small[max(0, y) : min(sh, y + h), max(0, x) : min(sw, x + w)]
                ):
                    continue
                for w_mult, sc_add, tag in (
                    (1.22, 182.0, f"{m_name}-1.2x"),
                    (1.75, 186.0, f"{m_name}-1.75x"),
                ):
                    if rw * w_mult > sw * 0.99:
                        continue
                    bp = cv2.boxPoints(((rcx, rcy), (rw * w_mult, rh * 1.45), angle))
                    bp[:, 0] = np.clip(bp[:, 0], 0, sw - 1)
                    bp[:, 1] = np.clip(bp[:, 1], 0, sh - 1)
                    raw_boxes.append((sc_add, order_pts(bp) * inv_sc, tag))

    full_pts = np.array(
        [[0, 0], [W - 1, 0], [W - 1, H - 1], [0, H - 1]], np.float32
    )
    raw_boxes.append(
        (193.0 if (1.4 <= (W / max(H, 1.0)) <= 6.5) else 60.0, full_pts, "full-img")
    )

    raw_boxes.sort(key=lambda t: t[0], reverse=True)
    unique: list[tuple[float, np.ndarray, str]] = []
    for sc, pts, tag in raw_boxes:
        cx, cy = pts[:, 0].mean(), pts[:, 1].mean()
        wb = np.linalg.norm(pts[1] - pts[0])
        if any(
            abs(cx - u[1][:, 0].mean()) < W * 0.025
            and abs(cy - u[1][:, 1].mean()) < H * 0.025
            and abs(wb - np.linalg.norm(u[1][1] - u[1][0])) < W * 0.04
            for u in unique
        ):
            continue
        unique.append((sc, pts, tag))
        if len(unique) >= top_k:
            break

    return [(warp_quad(img, pts), pts.astype(int), sc, tag) for sc, pts, tag in unique]
