"""Visual confirmation of viewport displacement and stable board transitions."""
import asyncio
from PIL import Image, ImageChops

from .metrics import clock


def sample(image, box):
    left, top, right, bottom = box
    width, height = right-left, bottom-top
    if width < 100 or height < 100:
        raise ValueError("target_outside_window")
    crop = (left+width//10, top+height//5, right-width//10, bottom-height//20)
    return image.crop(crop).resize((96, 144), Image.Resampling.BILINEAR).convert("L")


def _difference(a, b):
    # Mean absolute error, measured on the overlap only.
    counts = ImageChops.difference(a, b).histogram()
    return sum(i*n for i, n in enumerate(counts))/(a.width*a.height)


def visually_changed(before, after):
    """A changed viewport is evidence to re-observe, never proof of task completion."""
    hist = ImageChops.difference(before, after).histogram()
    return sum(hist[14:]) >= 36


def moved(before, after, direction):
    """Require vertical translation in the expected direction, not just a repaint."""
    if direction == "up":
        before, after = after, before
    baseline = _difference(before, after)
    if baseline < 1:
        return False
    w, h = before.size
    for dy in range(2, h//2):
        error = _difference(before.crop((0, dy, w, h)), after.crop((0, 0, w, h-dy)))
        if error < baseline*.58:
            return True
    return False


async def verify(device, turn, kind, expected, sent):
    previous = stable = None
    translated = False
    # A spoken direction already specifies the next move. Unlike autoplay,
    # it does not need a settled board for a new model decision.
    manual = kind == "arrow" and getattr(turn, "streaming_board", False)
    while clock()-sent < (.36 if manual else 1.15):
        await asyncio.sleep(.025)
        if turn.interrupted or device.quit():
            return "interrupted"
        if device.focus() != turn.window:
            return "lost_focus"
        frame = device.screen.read()
        if frame.window != turn.window:
            return "lost_focus"
        if frame.at <= sent or frame.at == previous:
            continue
        previous = frame.at
        if kind in ("arrow", "change"):
            if kind == "arrow" and "2048" not in device.win.title(turn.window):
                return "lost_focus"
            if frame.at-sent < (.09 if manual else .22):
                continue
            box, original = expected[:2]
            if box != device.region(turn.window):
                return "lost_focus"
            now = sample(frame.pixels, box)
            if manual and visually_changed(original, now):
                return "verified"
            if kind == "change" and expected[2] and stable is None and not visually_changed(original, now):
                # Focusing an edit often only paints a blinking caret.
                from .browser import focused_field
                if await asyncio.to_thread(focused_field, turn.window, expected[2]):
                    return "verified" if device.focus() == turn.window else "lost_focus"
            if (stable is not None and visually_changed(original, now)
                    and not visually_changed(stable, now)):
                return "verified"
            stable = now
        else:
            box, first, last, direction = expected
            if box != device.region(turn.window):
                return "lost_focus"
            now = sample(frame.pixels, box)
            translated = translated or moved(last, now, direction) or (
                last is not first and moved(first, now, direction))
            if translated and stable is not None and _difference(stable, now) < 2:
                return "verified"
            stable = now
    if manual and (previous is None or previous-sent < .09):
        return "unverified_step"
    return {"arrow": "board_stalled", "change": "unverified_step"}.get(kind, "scroll_unchanged")
