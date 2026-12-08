"""Konfigurasi global dan aturan format plat nomor Indonesia untuk pipeline ANPR."""

from __future__ import annotations

import glob
import os
import string
from pathlib import Path

CLASSES = list(string.digits + string.ascii_uppercase)
DIGITS = set(string.digits)
LETTERS = set(string.ascii_uppercase)
FIRST_OK = set("ABDEFGHKLMNPRSTWZ")
PRIOR_D = {1: -1.5, 2: -0.7, 3: -0.2, 4: 0.0}
SIZE = 32

DEFAULT_MODEL_PATH = (
    Path(__file__).resolve().parent / "models" / "ml_plat_indo_ensemble.joblib"
)


def discover_font_paths(limit: int = 5) -> list[str]:
    """Mengumpulkan font sans-serif/bold lokal untuk generator data latih sintetis."""
    preferred = [
        "/usr/share/fonts/noto/NotoSans-Bold.ttf",
        "/usr/share/fonts/liberation/LiberationSans-Bold.ttf",
        "/usr/share/fonts/TTF/OpenSans-Bold.ttf",
        "/usr/share/fonts/TTF/OpenSans-CondensedBold.ttf",
        "/usr/share/fonts/Adwaita/AdwaitaMono-Bold.ttf",
        "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    ]
    candidates: list[str] = list(preferred)

    try:
        import matplotlib

        mpl_dir = os.path.join(matplotlib.get_data_path(), "fonts", "ttf")
        candidates.extend(
            os.path.join(mpl_dir, name)
            for name in (
                "DejaVuSans-Bold.ttf",
                "DejaVuSans.ttf",
                "DejaVuSansMono-Bold.ttf",
                "cmss10.ttf",
            )
        )
    except Exception:
        pass

    sys_fonts = sorted(glob.glob("/usr/share/fonts/**/*.ttf", recursive=True))
    excluded = ("italic", "emoji", "nerdfont", "music", "fangsong", "serif")
    bold_sys = [
        path
        for path in sys_fonts
        if "bold" in os.path.basename(path).lower()
        and any(k in os.path.basename(path).lower() for k in ("sans", "liberation", "dejavu", "mono"))
        and not any(bad in os.path.basename(path).lower() for bad in excluded)
    ]
    candidates.extend(bold_sys)

    selected: list[str] = []
    seen: set[str] = set()
    for path in candidates:
        name = os.path.basename(path)
        if os.path.exists(path) and os.path.getsize(path) > 10000 and name not in seen:
            selected.append(path)
            seen.add(name)
            if len(selected) >= limit:
                break
    return selected
