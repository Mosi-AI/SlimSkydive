"""macOS test helpers. Only interact with newly created, verified test windows."""
import time
import AppKit as A
import ApplicationServices as AX


def attr(obj, key, default=None):
    if obj is None:
        return default
    error, value = AX.AXUIElementCopyAttributeValue(obj, "AX"+key, None)
    return value if error == 0 else default


def wait_for(fn, timeout=5):
    deadline = time.monotonic()+timeout
    while time.monotonic()<deadline:
        value = fn()
        if value:
            return value
        time.sleep(.05)
    raise TimeoutError(fn)


def children(obj):
    return attr(obj, "Children", []) or []


def application(pid):
    return AX.AXUIElementCreateApplication(pid)


def press(el):
    if AX.AXUIElementPerformAction(el, "AXPress"):
        raise RuntimeError("AXPress failed")


def private_menu(pid):
    for top in children(attr(application(pid), "MenuBar")):
        if attr(top, "Title") not in ("File","文件"):
            continue
        for menu in children(top):
            for el in children(menu):
                title = attr(el,"Title","")
                if title in ("New Private Window", "新建无痕浏览窗口", "新建私人浏览窗口"):
                    return el
    return None


def safari_private():
    apps = A.NSRunningApplication.runningApplicationsWithBundleIdentifier_("com.apple.Safari")
    if not apps:
        raise RuntimeError("Safari not running")
    pid = apps[0].processIdentifier()
    root = application(pid)
    existing = list(attr(root, "Windows", []))
    menu = private_menu(pid)
    assert menu and attr(menu,"Enabled")
    press(menu)
    win = wait_for(lambda: next((w for w in attr(root,"Windows",[]) if w not in existing), None))
    return pid, win


def close_owned(pid, win):
    if win in attr(application(pid),"Windows", []):
        press(attr(win,"CloseButton"))


def chrome_test(profile, url="about:blank", *, force_ax=True):
    import subprocess
    binary = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    proc = subprocess.Popen([binary,"--user-data-dir="+profile,"--no-first-run",
        "--no-default-browser-check","--disable-sync","--disable-background-networking",
        *(["--force-renderer-accessibility"] if force_ax else []),"--incognito","--new-window", url],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        win = wait_for(lambda: next(iter(attr(application(proc.pid),"Windows",[])), None), 20)
        return proc.pid, win
    except Exception:
        proc.terminate()
        raise
