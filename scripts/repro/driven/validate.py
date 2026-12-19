"""Checks one driving action and prints it as a plain command line for runner.sh. Nothing else is ever run.

usage: validate.py <action.json> [<tree.json>]   (no tree: shape check only)
prints one of:  tap X Y | swipe SX SY EX EY | wait S | done
exit 1 with a message on stderr when the action is not on the fixed list.
"""
import json
import re
import sys

SWIPES = {
    "up": (220, 750, 220, 300),     # finger moves up
    "down": (220, 300, 220, 750),   # finger moves down
    "left": (380, 500, 60, 500),
    "right": (60, 500, 380, 500),
}
BACK = (42, 84)  # the round back button at the top left of a thread
ALLOWED = {
    "tap": ({"do", "x", "y"}, {"do", "label"}),
    "swipe": ({"do", "dir"},),
    "wait": ({"do", "seconds"},),
    "back": ({"do"},),
    "done": ({"do"},),
}


def fail(msg):
    print("invalid action: " + msg, file=sys.stderr)
    sys.exit(1)


def is_int(v, lo, hi):
    return type(v) is int and lo <= v <= hi


def find_label(tree, text):
    hits = []

    def walk(n):
        if isinstance(n, list):
            for x in n:
                walk(x)
        elif isinstance(n, dict):
            label, f = n.get("AXLabel") or "", n.get("frame")
            if f and f.get("width") and label:
                hits.append((label, int(f["x"] + f["width"] / 2), int(f["y"] + f["height"] / 2)))
            for v in n.values():
                if isinstance(v, (list, dict)):
                    walk(v)

    walk(tree)
    for label, x, y in hits:
        if label == text:
            return x, y
    for label, x, y in hits:
        if text in label:
            return x, y
    return None


def main():
    if len(sys.argv) < 2:
        fail("no file")
    try:
        with open(sys.argv[1], encoding="utf-8") as fh:
            raw = fh.read(4096)
        a = json.loads(raw)
    except Exception:
        fail("not JSON")
    if not isinstance(a, dict) or not isinstance(a.get("do"), str) or a["do"] not in ALLOWED:
        fail("'do' must be one of tap, swipe, wait, back, done")
    if set(a) not in ALLOWED[a["do"]]:
        fail("wrong keys for " + a["do"])
    do = a["do"]
    if do == "tap" and "x" in a:
        if not (is_int(a["x"], 0, 1000) and is_int(a["y"], 0, 1000)):
            fail("x and y must be whole numbers 0..1000")
        print("tap %d %d" % (a["x"], a["y"]))
    elif do == "tap":
        t = a["label"]
        if not isinstance(t, str) or not 1 <= len(t) <= 80 or any(ord(c) < 32 for c in t):
            fail("label must be 1..80 plain characters")
        if len(sys.argv) < 3:
            print("tap-label-ok")
            return
        with open(sys.argv[2], encoding="utf-8") as fh:
            tree = json.load(fh)
        pt = find_label(tree, t)
        if pt is None:
            fail("no element with that label on this screen")
        print("tap %d %d" % pt)
    elif do == "swipe":
        if a["dir"] not in SWIPES:
            fail("dir must be up, down, left or right")
        print("swipe %d %d %d %d" % SWIPES[a["dir"]])
    elif do == "wait":
        if not is_int(a["seconds"], 1, 30):
            fail("seconds must be a whole number 1..30")
        print("wait %d" % a["seconds"])
    elif do == "back":
        print("tap %d %d" % BACK)
    else:
        print("done")


main()
