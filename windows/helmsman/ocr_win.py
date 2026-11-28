"""Reads the area banner and name tags with Windows' built-in text recognition (Windows.Media.Ocr).

EXPERIMENTAL: the release build's self-test checks this on a rendered "<Prehistoric Island>" banner,
but it has never read a real Blox Fruits screen.
"""
import asyncio
import numpy as np

from . import vision

_engine = None
_error = None


def _get_engine():
    global _engine, _error
    if _engine is not None or _error is not None:
        return _engine
    try:
        from winrt.windows.media.ocr import OcrEngine
        from winrt.windows.globalization import Language
        eng = OcrEngine.try_create_from_user_profile_languages()
        if eng is None:
            eng = OcrEngine.try_create_from_language(Language("en-US"))
        if eng is None:
            raise RuntimeError("no OCR language installed (Settings → Time & language → Language: add English)")
        _engine = eng
    except Exception as e:  # noqa: BLE001
        _error = "Windows text recognition unavailable: %s" % e
    return _engine


def error():
    _get_engine()
    return _error


async def _recognize(rgb):
    from winrt.windows.graphics.imaging import SoftwareBitmap, BitmapPixelFormat, BitmapAlphaMode
    from winrt.windows.storage.streams import DataWriter
    h, w = rgb.shape[:2]
    bgra = np.empty((h, w, 4), np.uint8)
    bgra[..., 0] = rgb[..., 2]; bgra[..., 1] = rgb[..., 1]; bgra[..., 2] = rgb[..., 0]; bgra[..., 3] = 255
    dw = DataWriter()
    dw.write_bytes(bgra.tobytes())
    bmp = SoftwareBitmap.create_copy_from_buffer(dw.detach_buffer(), BitmapPixelFormat.BGRA8, w, h, BitmapAlphaMode.PREMULTIPLIED)
    res = await _get_engine().recognize_async(bmp)
    out = []
    for line in res.lines:
        words = list(line.words)
        if not words:
            continue
        x0 = min(wd.bounding_rect.x for wd in words)
        x1 = max(wd.bounding_rect.x + wd.bounding_rect.width for wd in words)
        y0 = min(wd.bounding_rect.y for wd in words)
        y1 = max(wd.bounding_rect.y + wd.bounding_rect.height for wd in words)
        out.append((line.text, (x0 + x1) / 2 / w, (y0 + y1) / 2 / h))
    return out


def recognize(rgb):
    """[(text, centre x 0..1, centre y 0..1)] or [] when OCR isn't available."""
    if _get_engine() is None:
        return []
    try:
        return asyncio.run(_recognize(np.ascontiguousarray(rgb)))
    except Exception:  # noqa: BLE001
        return []


def read_banner(frame):
    """Centred text in the banner area at the top (area names like <Prehistoric Island>, boss bars)."""
    h, w = frame.shape[:2]
    x0, y0, x1, y1 = vision.BANNER
    crop = frame[int(y0 * h):int(y1 * h), int(x0 * w):int(x1 * w)]
    if crop.shape[1] > 1400:   # keep it fast; banner text is large
        step = int(np.ceil(crop.shape[1] / 1400))
        crop = crop[::step, ::step]
    return [t for t, cx, _ in recognize(crop) if abs(cx - 0.5) < 0.16]


def read_world(frame):
    """Name tags anywhere on the picture, skipping the HUD and chat areas."""
    h, w = frame.shape[:2]
    step = max(1, int(np.ceil(w / 1280)))
    small = frame[::step, ::step]
    skip = vision.HUD + [vision.CHAT]
    out = []
    for t, cx, cy in recognize(small):
        if any(r[0] <= cx <= r[2] and r[1] <= cy <= r[3] for r in skip):
            continue
        out.append(t)
    return out
