"""Run only against a private Safari or fresh Chrome test window. No clipboard."""
from contextlib import contextmanager
import tempfile
import time

from ax import A, attr, application, close_owned, chrome_test, safari_private, wait_for


@contextmanager
def isolated(browser):
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as cache:
        pid, window = safari_private() if browser == "safari" else chrome_test(cache)
        app = A.NSRunningApplication.runningApplicationWithProcessIdentifier_(pid)
        verified = False
        try:
            wait_for(lambda: any(tag in attr(window, "Title", "").lower()
                                 for tag in ("无痕", "private", "incognito")), 10)
            verified = True
            app.activateWithOptions_(A.NSApplicationActivateIgnoringOtherApps)
            wait_for(lambda: current(pid, window))
            yield pid, window
        finally:
            if verified:
                close_owned(pid, window)
            if browser == "chrome":
                app.terminate()
                time.sleep(.8)


def current(pid, window):
    root = application(pid)
    return attr(root,"Frontmost") and attr(root,"FocusedWindow") == window
