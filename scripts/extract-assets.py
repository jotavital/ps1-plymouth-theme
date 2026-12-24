#!/usr/bin/env python3
"""Extract and optimize PlayStation 1 Plymouth theme assets from src/ps1-intro.mp4.

Requires:
  - Python 3 + Pillow (PIL)
  - gst-launch-1.0 (GStreamer) or ffmpeg
"""

from __future__ import annotations

import collections
import json
import math
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = Path(__file__).resolve().parent.parent
VIDEO_PATH = REPO_ROOT / "src" / "ps1-intro.mp4"
THEME_DIR = REPO_ROOT / "theme" / "ps1"
ASSETS_DIR = REPO_ROOT / "assets"

DECODE_FPS = 30
TARGET_DIAMOND_FRAMES = 18
MAX_UNCOMPRESSED_TOTAL_BYTES = 2048 * 1024


def decode_video_frames(video_path: Path, output_dir: Path, fps: int) -> list[Path]:
    """Decode video frames to PNG files using GStreamer or ffmpeg."""
    if not video_path.is_file():
        raise FileNotFoundError(f"Source video not found: {video_path}")

    pattern = str(output_dir / "frame-%04d.png")

    if shutil.which("gst-launch-1.0"):
        cmd = [
            "gst-launch-1.0",
            "-q",
            "filesrc",
            f"location={video_path}",
            "!",
            "decodebin",
            "!",
            "videoconvert",
            "!",
            "videorate",
            "!",
            f"video/x-raw,framerate={fps}/1",
            "!",
            "pngenc",
            "compression-level=1",
            "!",
            "multifilesink",
            f"location={pattern}",
        ]
    elif shutil.which("ffmpeg"):
        cmd = [
            "ffmpeg",
            "-hide_banner",
            "-loglevel",
            "error",
            "-i",
            str(video_path),
            "-vf",
            f"fps={fps}",
            pattern,
        ]
    else:
        raise RuntimeError("Neither gst-launch-1.0 nor ffmpeg is installed.")

    subprocess.run(cmd, check=True)
    frames = sorted(output_dir.glob("frame-*.png"))

    if not frames:
        raise RuntimeError("No frames were decoded from the source video.")

    return frames


def get_corner_brightness(img: Image.Image) -> float:
    """Compute average brightness of the four corners."""
    rgb = img.convert("RGB")
    w, h = rgb.size
    points = [(4, 4), (w - 5, 4), (4, h - 5), (w - 5, h - 5)]
    total = 0.0

    for x, y in points:
        r, g, b = rgb.getpixel((x, y))
        total += (r + g + b) / 3.0

    return total / len(points)


def find_vertical_bands(
    img: Image.Image,
    is_foreground_fn,
    min_band_height: int = 12,
) -> list[tuple[int, int]]:
    """Find vertical (y0, y1) bands containing foreground pixels."""
    rgb = img.convert("RGB")
    w, h = rgb.size
    pixels = rgb.load()
    active_rows = []

    for y in range(h):
        row_has_fg = False

        for x in range(0, w, 2):
            r, g, b = pixels[x, y]

            if is_foreground_fn(r, g, b):
                row_has_fg = True
                break

        if row_has_fg:
            active_rows.append(y)

    if not active_rows:
        return []

    bands: list[tuple[int, int]] = []
    start = active_rows[0]
    prev = active_rows[0]

    for y in active_rows[1:]:
        if y - prev > 12:
            if prev - start + 1 >= min_band_height:
                bands.append((start, prev + 1))

            start = y

        prev = y

    if prev - start + 1 >= min_band_height:
        bands.append((start, prev + 1))

    return bands


def find_band_bbox(
    img: Image.Image,
    y_start: int,
    y_end: int,
    is_foreground_fn,
    pad: int = 4,
) -> tuple[int, int, int, int] | None:
    """Compute tight (x0, y0, x1, y1) bbox inside a vertical band."""
    rgb = img.convert("RGB")
    w, h = rgb.size
    pixels = rgb.load()
    min_x, min_y = w, h
    max_x, max_y = -1, -1

    for y in range(max(0, y_start), min(h, y_end)):
        for x in range(w):
            r, g, b = pixels[x, y]

            if is_foreground_fn(r, g, b):
                if x < min_x:
                    min_x = x
                if x > max_x:
                    max_x = x
                if y < min_y:
                    min_y = y
                if y > max_y:
                    max_y = y

    if max_x < min_x or max_y < min_y:
        return None

    return (
        max(0, min_x - pad),
        max(0, min_y - pad),
        min(w, max_x + 1 + pad),
        min(h, max_y + 1 + pad),
    )


def remove_white_bg_floodfill(img: Image.Image) -> Image.Image:
    """Remove exterior white background via border flood-fill with soft anti-alias edge."""
    rgba = img.convert("RGBA")
    w, h = rgba.size
    px = rgba.load()

    def is_bg_candidate(x: int, y: int) -> bool:
        r, g, b, _ = px[x, y]
        return min(r, g, b) >= 240 and (max(r, g, b) - min(r, g, b)) <= 22

    visited = bytearray(w * h)
    queue: collections.deque[tuple[int, int]] = collections.deque()

    for x in range(w):
        for y in (0, h - 1):
            idx = y * w + x

            if not visited[idx] and is_bg_candidate(x, y):
                visited[idx] = 1
                queue.append((x, y))

    for y in range(h):
        for x in (0, w - 1):
            idx = y * w + x

            if not visited[idx] and is_bg_candidate(x, y):
                visited[idx] = 1
                queue.append((x, y))

    while queue:
        cx, cy = queue.popleft()
        px[cx, cy] = (255, 255, 255, 0)

        for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
            if 0 <= nx < w and 0 <= ny < h:
                idx = ny * w + nx

                if not visited[idx] and is_bg_candidate(nx, ny):
                    visited[idx] = 1
                    queue.append((nx, ny))

    # Feather only immediate boundary pixels touching transparent exterior
    for y in range(1, h - 1):
        for x in range(1, w - 1):
            if visited[y * w + x]:
                continue

            touches_bg = (
                visited[(y - 1) * w + x]
                or visited[(y + 1) * w + x]
                or visited[y * w + (x - 1)]
                or visited[y * w + (x + 1)]
            )

            if touches_bg:
                r, g, b, _ = px[x, y]
                dist_from_white = 255 - min(r, g, b)

                if dist_from_white < 40:
                    alpha = max(0, min(255, int(dist_from_white / 40.0 * 255)))
                    px[x, y] = (r, g, b, alpha)

    return rgba


def unmix_white_text(img: Image.Image) -> Image.Image:
    """Convert crisp blue/dark text on white background to transparent RGBA cleanly."""
    rgba = img.convert("RGBA")
    w, h = rgba.size
    px = rgba.load()

    for y in range(h):
        for x in range(w):
            r, g, b, _ = px[x, y]
            # How far the pixel is from pure white determines opacity
            alpha_f = max(255 - r, 255 - g, 255 - b) / 255.0

            if alpha_f <= 0.04:
                px[x, y] = (0, 0, 0, 0)
            elif alpha_f >= 0.96:
                px[x, y] = (r, g, b, 255)
            else:
                # Un-premultiply against white (255, 255, 255)
                ur = max(0, min(255, int((r - 255.0 * (1.0 - alpha_f)) / alpha_f)))
                ug = max(0, min(255, int((g - 255.0 * (1.0 - alpha_f)) / alpha_f)))
                ub = max(0, min(255, int((b - 255.0 * (1.0 - alpha_f)) / alpha_f)))
                ua = max(0, min(255, int(alpha_f * 255.0)))
                px[x, y] = (ur, ug, ub, ua)

    return rgba


def remove_black_bg_floodfill(img: Image.Image, soft_edge: bool = True) -> Image.Image:
    """Remove exterior pure-black background while preserving dark interior shadows."""
    rgba = img.convert("RGBA")
    w, h = rgba.size
    px = rgba.load()

    def is_bg_candidate(x: int, y: int) -> bool:
        r, g, b, _ = px[x, y]
        return max(r, g, b) <= 14

    visited = bytearray(w * h)
    queue: collections.deque[tuple[int, int]] = collections.deque()

    for x in range(w):
        for y in (0, h - 1):
            idx = y * w + x

            if not visited[idx] and is_bg_candidate(x, y):
                visited[idx] = 1
                queue.append((x, y))

    for y in range(h):
        for x in (0, w - 1):
            idx = y * w + x

            if not visited[idx] and is_bg_candidate(x, y):
                visited[idx] = 1
                queue.append((x, y))

    while queue:
        cx, cy = queue.popleft()
        px[cx, cy] = (0, 0, 0, 0)

        for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
            if 0 <= nx < w and 0 <= ny < h:
                idx = ny * w + nx

                if not visited[idx] and is_bg_candidate(nx, ny):
                    visited[idx] = 1
                    queue.append((nx, ny))

    if soft_edge:
        for y in range(1, h - 1):
            for x in range(1, w - 1):
                if visited[y * w + x]:
                    continue

                touches_bg = (
                    visited[(y - 1) * w + x]
                    or visited[(y + 1) * w + x]
                    or visited[y * w + (x - 1)]
                    or visited[y * w + (x + 1)]
                )

                if touches_bg:
                    r, g, b, _ = px[x, y]
                    peak = max(r, g, b)

                    if peak < 26:
                        alpha = max(0, min(255, int((peak - 14) / 12.0 * 255)))
                        px[x, y] = (r, g, b, alpha)

    return rgba


def unmix_black_text(img: Image.Image) -> Image.Image:
    """Convert crisp white/light text on black background to transparent RGBA."""
    rgba = img.convert("RGBA")
    w, h = rgba.size
    px = rgba.load()

    for y in range(h):
        for x in range(w):
            r, g, b, _ = px[x, y]
            lum = max(r, g, b)

            if lum <= 10:
                px[x, y] = (0, 0, 0, 0)
            elif lum >= 245:
                px[x, y] = (r, g, b, 255)
            else:
                alpha_f = lum / 255.0
                ur = max(0, min(255, int(r / alpha_f)))
                ug = max(0, min(255, int(g / alpha_f)))
                ub = max(0, min(255, int(b / alpha_f)))
                px[x, y] = (ur, ug, ub, int(alpha_f * 255.0))

    return rgba


def images_differ(img_a: Image.Image, img_b: Image.Image, threshold: float = 0.8) -> bool:
    """Check whether two images differ meaningfully on a downsampled thumbnail."""
    small_a = img_a.resize((96, 96)).convert("RGB")
    small_b = img_b.resize((96, 96)).convert("RGB")
    pa = list(small_a.getdata())
    pb = list(small_b.getdata())
    diff = sum(abs(a[0] - b[0]) + abs(a[1] - b[1]) + abs(a[2] - b[2]) for a, b in zip(pa, pb))
    mean_diff = diff / (len(pa) * 3.0)
    return mean_diff >= threshold


def save_png(img: Image.Image, path: Path, quantize: bool = False) -> None:
    """Save an RGBA PNG with strong lossless optimization (and optional quantization)."""
    out = img

    if quantize:
        out = img.quantize(colors=256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.FLOYDSTEINBERG)

    out.save(path, format="PNG", optimize=True, compress_level=9)


def create_bullet_png(path: Path, size: int = 12) -> None:
    """Create a crisp anti-aliased white circle PNG for LUKS password prompt bullets."""
    hi = size * 4
    canvas = Image.new("RGBA", (hi, hi), (0, 0, 0, 0))
    draw = ImageDraw.Draw(canvas)
    margin = hi // 8
    draw.ellipse((margin, margin, hi - margin, hi - margin), fill=(255, 255, 255, 255))
    bullet = canvas.resize((size, size), Image.Resampling.LANCZOS)
    bullet.save(path, format="PNG", optimize=True, compress_level=9)


def paste_centered(canvas: Image.Image, sprite: Image.Image, y_offset: int, opacity: float = 1.0) -> None:
    """Paste sprite centered horizontally with a vertical center-relative offset."""
    if opacity <= 0.0:
        return

    w, h = canvas.size
    sw, sh = sprite.size
    x = (w - sw) // 2
    y = (h // 2) + y_offset - (sh // 2)

    if opacity < 0.999:
        layer = sprite.copy()
        alpha = layer.getchannel("A").point(lambda a: int(a * opacity))
        layer.putalpha(alpha)
    else:
        layer = sprite

    canvas.alpha_composite(layer, (x, y))


def build_previews(layout: dict, diamond_paths: list[Path]) -> None:
    """Generate assets/preview.png (1280x720 split) and assets/preview.gif (800x450 animated)."""
    ASSETS_DIR.mkdir(parents=True, exist_ok=True)

    sony = Image.open(THEME_DIR / "sony-wordmark.png").convert("RGBA")
    sce_sub = Image.open(THEME_DIR / "sce-subtitle.png").convert("RGBA")
    diamond_last = Image.open(diamond_paths[-1]).convert("RGBA")
    diamonds = [Image.open(p).convert("RGBA") for p in diamond_paths]
    ps_logo = Image.open(THEME_DIR / "ps-logo.png").convert("RGBA")
    ps_word = Image.open(THEME_DIR / "ps-wordmark.png").convert("RGBA")
    ps_lic = Image.open(THEME_DIR / "ps-license.png").convert("RGBA")

    # 1. Static showcase PNG (1280x720 split left=SCE white, right=PS1 black)
    pw, ph = 1280, 720
    half_scale = 0.56

    def scale_img(img: Image.Image, s: float) -> Image.Image:
        return img.resize(
            (max(1, round(img.width * s)), max(1, round(img.height * s))),
            Image.Resampling.LANCZOS,
        )

    left_panel = Image.new("RGBA", (pw // 2, ph), (255, 255, 255, 255))
    paste_centered(left_panel, scale_img(diamond_last, half_scale), round(layout["diamond_y_offset"] * half_scale))
    paste_centered(left_panel, scale_img(sony, half_scale), round(layout["sony_y_offset"] * half_scale))
    paste_centered(left_panel, scale_img(sce_sub, half_scale), round(layout["sce_sub_y_offset"] * half_scale))

    right_panel = Image.new("RGBA", (pw // 2, ph), (0, 0, 0, 255))
    paste_centered(right_panel, scale_img(ps_logo, half_scale), round(layout["ps_logo_y_offset"] * half_scale))
    paste_centered(right_panel, scale_img(ps_word, half_scale), round(layout["ps_word_y_offset"] * half_scale))
    paste_centered(right_panel, scale_img(ps_lic, half_scale), round(layout["ps_lic_y_offset"] * half_scale))

    preview = Image.new("RGBA", (pw, ph), (0, 0, 0, 255))
    preview.paste(left_panel, (0, 0))
    preview.paste(right_panel, (pw // 2, 0))
    draw = ImageDraw.Draw(preview)
    draw.line([(pw // 2, 0), (pw // 2, ph)], fill=(60, 60, 60, 255), width=2)
    preview.convert("RGB").save(ASSETS_DIR / "preview.png", format="PNG", optimize=True)

    # 2. Animated GIF preview (800x450, 20fps, fast showcase)
    gw, gh = 800, 450
    gs = gw / 1920.0
    s_sony = scale_img(sony, gs)
    s_sce_sub = scale_img(sce_sub, gs)
    s_diamonds = [scale_img(d, gs) for d in diamonds]
    s_ps_logo = scale_img(ps_logo, gs)
    s_ps_word = scale_img(ps_word, gs)
    s_ps_lic = scale_img(ps_lic, gs)

    off_d = round(layout["diamond_y_offset"] * gs)
    off_sony = round(layout["sony_y_offset"] * gs)
    off_sub = round(layout["sce_sub_y_offset"] * gs)
    off_logo = round(layout["ps_logo_y_offset"] * gs)
    off_word = round(layout["ps_word_y_offset"] * gs)
    off_lic = round(layout["ps_lic_y_offset"] * gs)

    gif_frames: list[Image.Image] = []

    def add_frame(bg_val: int, items: list[tuple[Image.Image, int, float]]) -> None:
        frame = Image.new("RGBA", (gw, gh), (bg_val, bg_val, bg_val, 255))

        for spr, off, op in items:
            paste_centered(frame, spr, off, op)

        gif_frames.append(frame.convert("RGB"))

    # Fade black -> white (10 frames)
    for i in range(10):
        v = int(255 * (i / 9.0))
        add_frame(v, [])

    # Diamond morph (16 frames)
    for i in range(16):
        idx = min(len(s_diamonds) - 1, round(i / 15.0 * (len(s_diamonds) - 1)))
        add_frame(255, [(s_diamonds[idx], off_d, 1.0)])

    # SONY + SCE text fade-in (8 frames)
    for i in range(8):
        op = (i + 1) / 8.0
        add_frame(255, [(s_diamonds[-1], off_d, 1.0), (s_sony, off_sony, op), (s_sce_sub, off_sub, op)])

    # Hold white SCE screen (24 frames)
    for _ in range(24):
        add_frame(255, [(s_diamonds[-1], off_d, 1.0), (s_sony, off_sony, 1.0), (s_sce_sub, off_sub, 1.0)])

    # Fade white -> black (8 frames)
    for i in range(8):
        t = (i + 1) / 8.0
        bg = int(255 * (1.0 - t))
        op = max(0.0, 1.0 - t * 1.4)
        add_frame(bg, [(s_diamonds[-1], off_d, op), (s_sony, off_sony, op), (s_sce_sub, off_sub, op)])

    # Fade-in PS logo (10 frames)
    for i in range(10):
        op = (i + 1) / 10.0
        add_frame(0, [(s_ps_logo, off_logo, op)])

    # Fade-in wordmark + license (10 frames)
    for i in range(10):
        op = (i + 1) / 10.0
        add_frame(0, [(s_ps_logo, off_logo, 1.0), (s_ps_word, off_word, op), (s_ps_lic, off_lic, op)])

    # Hold final black PS1 screen (28 frames)
    for _ in range(28):
        add_frame(0, [(s_ps_logo, off_logo, 1.0), (s_ps_word, off_word, 1.0), (s_ps_lic, off_lic, 1.0)])

    # Quantize with adaptive palette per GIF
    palette_frames = [
        f.quantize(colors=64, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
        for f in gif_frames
    ]

    palette_frames[0].save(
        ASSETS_DIR / "preview.gif",
        save_all=True,
        append_images=palette_frames[1:],
        duration=50,
        loop=0,
        optimize=True,
    )


def main() -> int:
    THEME_DIR.mkdir(parents=True, exist_ok=True)
    ASSETS_DIR.mkdir(parents=True, exist_ok=True)

    # Clean previously extracted PNGs in theme/ps1
    for old_png in THEME_DIR.glob("*.png"):
        old_png.unlink()

    with tempfile.TemporaryDirectory(prefix="ps1-extract-") as tmp:
        tmp_dir = Path(tmp)
        print(f"==> Decoding {VIDEO_PATH.name} at {DECODE_FPS} FPS...")
        frames = decode_video_frames(VIDEO_PATH, tmp_dir, DECODE_FPS)
        print(f"    Decoded {len(frames)} frames.")

        # 1. Pick reference static white SCE frame (~3.0s)
        white_ref_idx = min(len(frames) - 1, int(3.0 * DECODE_FPS))
        white_ref = Image.open(frames[white_ref_idx]).convert("RGB")
        ref_w, ref_h = white_ref.size
        center_y = ref_h / 2.0

        is_white_fg = lambda r, g, b: r < 235 or g < 235 or b < 235
        white_bands = find_vertical_bands(white_ref, is_white_fg)

        if len(white_bands) < 3:
            raise RuntimeError(f"Expected 3 vertical bands on white SCE frame, found {white_bands}")

        sony_band, diamond_band, sce_sub_band = white_bands[0], white_bands[1], white_bands[2]
        print(f"==> White screen bands: SONY={sony_band}, DIAMOND={diamond_band}, SUB={sce_sub_band}")

        sony_bbox = find_band_bbox(white_ref, sony_band[0], sony_band[1], is_white_fg, pad=4)
        sce_sub_bbox = find_band_bbox(white_ref, sce_sub_band[0], sce_sub_band[1], is_white_fg, pad=4)

        if sony_bbox is None or sce_sub_bbox is None:
            raise RuntimeError("Failed to compute bounding boxes for SONY / SCE text.")

        sony_img = unmix_white_text(white_ref.crop(sony_bbox))
        sce_sub_img = unmix_white_text(white_ref.crop(sce_sub_bbox))

        # 2. Extract diamond morph sequence (~0.80s .. 2.20s)
        scan_start = max(0, int(0.80 * DECODE_FPS))
        scan_end = min(len(frames), int(2.20 * DECODE_FPS))
        candidate_frames: list[tuple[int, Image.Image]] = []
        last_kept: Image.Image | None = None

        for idx in range(scan_start, scan_end):
            im = Image.open(frames[idx]).convert("RGB")

            if get_corner_brightness(im) < 248:
                continue

            band_crop = im.crop((0, max(0, diamond_band[0] - 12), ref_w, min(ref_h, diamond_band[1] + 12)))
            bbox = find_band_bbox(band_crop, 0, band_crop.height, is_white_fg, pad=0)

            if bbox is None:
                continue

            if last_kept is None or images_differ(last_kept, band_crop, threshold=0.12):
                candidate_frames.append((idx, band_crop))
                last_kept = band_crop

        if not candidate_frames:
            raise RuntimeError("No diamond morph frames detected in the white SCE window.")

        # Also include the final clean static diamond from white_ref
        ref_band = white_ref.crop((0, max(0, diamond_band[0] - 12), ref_w, min(ref_h, diamond_band[1] + 12)))
        candidate_frames.append((white_ref_idx, ref_band))

        # Sample evenly up to TARGET_DIAMOND_FRAMES
        if len(candidate_frames) > TARGET_DIAMOND_FRAMES:
            step = (len(candidate_frames) - 1) / (TARGET_DIAMOND_FRAMES - 1)
            sampled = [candidate_frames[round(i * step)] for i in range(TARGET_DIAMOND_FRAMES)]
        else:
            sampled = candidate_frames

        # Compute unified diamond bounding box across all sampled frames
        band_y_offset = max(0, diamond_band[0] - 12)
        ux0, uy0, ux1, uy1 = ref_w, ref_h, 0, 0

        for _, band_im in sampled:
            bbox = find_band_bbox(band_im, 0, band_im.height, is_white_fg, pad=4)

            if bbox is None:
                continue

            ux0 = min(ux0, bbox[0])
            uy0 = min(uy0, bbox[1])
            ux1 = max(ux1, bbox[2])
            uy1 = max(uy1, bbox[3])

        unified_diamond_bbox = (ux0, uy0, ux1, uy1)
        diamond_center_y = band_y_offset + (uy0 + uy1) / 2.0
        print(f"==> Unified diamond bbox: {unified_diamond_bbox} ({ux1 - ux0}x{uy1 - uy0}), frames={len(sampled)}")

        diamond_rgba_list: list[Image.Image] = []

        for _, band_im in sampled:
            cropped = band_im.crop(unified_diamond_bbox)
            diamond_rgba_list.append(remove_white_bg_floodfill(cropped))

        # 3. Pick reference static black PlayStation frame (~9.0s)
        black_ref_idx = min(len(frames) - 1, int(9.0 * DECODE_FPS))
        black_ref = Image.open(frames[black_ref_idx]).convert("RGB")
        is_black_fg = lambda r, g, b: max(r, g, b) > 20
        black_bands = find_vertical_bands(black_ref, is_black_fg)

        if len(black_bands) < 3:
            raise RuntimeError(f"Expected 3 vertical bands on black PS1 frame, found {black_bands}")

        ps_logo_band, ps_word_band = black_bands[0], black_bands[1]
        # Merge every remaining band below the wordmark so "SCEA™" is always included
        ps_lic_band = (black_bands[2][0], black_bands[-1][1])
        print(f"==> Black screen bands: LOGO={ps_logo_band}, WORD={ps_word_band}, LIC={ps_lic_band} (merged {len(black_bands) - 2} bands)")

        ps_logo_bbox = find_band_bbox(black_ref, ps_logo_band[0], ps_logo_band[1], is_black_fg, pad=4)
        ps_word_bbox = find_band_bbox(black_ref, ps_word_band[0], ps_word_band[1], is_black_fg, pad=4)
        ps_lic_bbox = find_band_bbox(black_ref, ps_lic_band[0], ps_lic_band[1], is_black_fg, pad=4)

        if ps_logo_bbox is None or ps_word_bbox is None or ps_lic_bbox is None:
            raise RuntimeError("Failed to compute bounding boxes for PlayStation screen elements.")

        ps_logo_img = remove_black_bg_floodfill(black_ref.crop(ps_logo_bbox))
        ps_word_img = unmix_black_text(black_ref.crop(ps_word_bbox))
        ps_lic_img = unmix_black_text(black_ref.crop(ps_lic_bbox))

        # 4. Save PNGs flat inside theme/ps1/
        diamond_paths: list[Path] = []

        for i, d_img in enumerate(diamond_rgba_list):
            p = THEME_DIR / f"diamond-{i:02d}.png"
            save_png(d_img, p, quantize=False)
            diamond_paths.append(p)

        save_png(sony_img, THEME_DIR / "sony-wordmark.png", quantize=False)
        save_png(sce_sub_img, THEME_DIR / "sce-subtitle.png", quantize=False)
        save_png(ps_logo_img, THEME_DIR / "ps-logo.png", quantize=False)
        save_png(ps_word_img, THEME_DIR / "ps-wordmark.png", quantize=False)
        save_png(ps_lic_img, THEME_DIR / "ps-license.png", quantize=False)
        create_bullet_png(THEME_DIR / "bullet.png", size=12)

        # Quantize diamond PNGs only if total size exceeds target budget
        total_bytes = sum(p.stat().st_size for p in THEME_DIR.glob("*.png"))

        if total_bytes > MAX_UNCOMPRESSED_TOTAL_BYTES:
            print(f"==> Total size {total_bytes / 1024:.1f} KB exceeds budget; quantizing diamond frames...")

            for d_img, p in zip(diamond_rgba_list, diamond_paths):
                save_png(d_img, p, quantize=True)

            total_bytes = sum(p.stat().st_size for p in THEME_DIR.glob("*.png"))

        layout = {
            "ref_width": ref_w,
            "ref_height": ref_h,
            "diamond_frames": len(diamond_paths),
            "diamond_y_offset": round((diamond_center_y) - center_y),
            "sony_y_offset": round(((sony_bbox[1] + sony_bbox[3]) / 2.0) - center_y),
            "sce_sub_y_offset": round(((sce_sub_bbox[1] + sce_sub_bbox[3]) / 2.0) - center_y),
            "ps_logo_y_offset": round(((ps_logo_bbox[1] + ps_logo_bbox[3]) / 2.0) - center_y),
            "ps_word_y_offset": round(((ps_word_bbox[1] + ps_word_bbox[3]) / 2.0) - center_y),
            "ps_lic_y_offset": round(((ps_lic_bbox[1] + ps_lic_bbox[3]) / 2.0) - center_y),
            "total_png_count": len(list(THEME_DIR.glob("*.png"))),
            "total_png_bytes": total_bytes,
        }

        print("==> Generating showcase previews...")
        build_previews(layout, diamond_paths)

        print("==> Layout summary (1080p center-relative Y offsets):")
        print(json.dumps(layout, indent=2))
        print(f"==> Done! Total PNG size: {total_bytes / 1024:.1f} KB")

    return 0


if __name__ == "__main__":
    sys.exit(main())
