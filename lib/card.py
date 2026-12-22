#!/usr/bin/env python3
"""card.py: rex-approve's review card, a float that shows one permission ask
in full. For Rex before 1.1. Later versions draw lib/card.lua instead.

The rex-approve palette has one line per row. This card shows the whole
request in monospace: the full command, or the diff of an edit. Anything that
could hide or disguise text (escape codes, carriage returns, bidi marks,
zero-width and non-ASCII characters) is highlighted, so what I read is what
runs.

Keys: y allow · n deny · d deny with a note · g go to the pane · esc later.

It won't take an answer I didn't mean:
  * It arms only once my typing has paused for ARM_S. Keys before that were
    typed for something else, and each one restarts the wait.
  * y works only once the whole request has been on screen while armed. If
    the float is too small or resizes, I have to see it again.
  * If the float loses the keyboard, a banner says so.

Its colours follow the pane. It asks the terminal for its background and text
colours, then shades every colour until it reads on that background at 4.5:1
or better (WCAG AA). So it reads in a light theme and in a dark one.

It writes one JSON answer to the FIFO it was given, then exits, and the float
closes with it.

  python3 -I card.py INPUT.json FIFO          (the float)
  python3 -I card.py --render INPUT.json [COLS] (plain-text preview, tests)
  python3 -I card.py --palette BG [FG]          (the colours for a background, tests)
"""
import difflib
import itertools
import json
import os
import re
import select
import signal
import sys
import termios
import time
import tty
import unicodedata

ARM_S = 0.6           # quiet time before keys count
WHY_ROWS = 2          # most rows Claude's own note about the request may take
FOCUS_IN, FOCUS_OUT = b"\x1b[I", b"\x1b[O"   # DEC 1004 focus reports
QUERY_S = 0.15        # longest wait for the terminal's colours
HOLD_S = 0.3          # longest wait for the rest of a colour report cut in two
READS = 4.5           # least contrast for text, as a ratio (WCAG AA)
STANDS_OUT = 3.0      # least contrast for the warning block against the page

# The terminal's answer to "what is your text (10) or background (11) colour?"
COLOR_REPORT = re.compile(
    rb"\x1b\]1([01]);rgb:([0-9a-fA-F]{1,4})/([0-9a-fA-F]{1,4})/([0-9a-fA-F]{1,4})(?:\x07|\x1b\\)")
COLOR_REPORT_START = re.compile(rb"\x1b\][0-9;:/a-zA-Z]*$")   # one cut off by the end of a read

RESET, BOLD, ITALIC = "\x1b[0m", "\x1b[1m", "\x1b[3m"
BLACK, WHITE = (0x1B, 0x1B, 0x1B), (0xFF, 0xFF, 0xFF)

# The hues to start from, for a dark background and for a light one.
# set_palette shades each until it reads on the real background.
ON_DARK = {"violet": "BF82FF", "lime": "AEF455", "pink": "FF8FB1", "cyan": "7FDBFF",
           "muted": "6B7A8F", "text": "E6EDF3", "warn": "FFD166"}
ON_LIGHT = {"violet": "7C3AED", "lime": "3F7D0C", "pink": "C2255C", "cyan": "0B7285",
            "muted": "6B7280", "text": "1F2328", "warn": "B45309"}


def triple(hexcode):
    return tuple(int(hexcode[i:i + 2], 16) for i in (0, 2, 4))


def sgr(color, layer=38):
    return "\x1b[%d;2;%d;%d;%dm" % ((layer,) + tuple(color))


def luminance(color):
    """Relative luminance, as WCAG defines it."""
    def channel(v):
        v /= 255.0
        return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = (channel(v) for v in color)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a, b):
    la, lb = luminance(a), luminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


def is_light(bg):
    """Does black read better than white on it?"""
    return contrast((0, 0, 0), bg) >= contrast((255, 255, 255), bg)


def fit(color, bg, ratio):
    """The nearest shade of color that reads on bg at ratio:1 or better. It
    moves toward black on a light background and toward white on a dark one.
    On a mid grey that no shade can reach, it gives the best there is."""
    end = (0, 0, 0) if is_light(bg) else (255, 255, 255)
    for step in range(0, 101, 2):
        shade = tuple(round(c + (e - c) * step / 100.0) for c, e in zip(color, end))
        if contrast(shade, bg) >= ratio:
            return shade
    return end


def palette(bg, fg=None):
    """The card's colours for a background, as {name: (r, g, b)}. The pane's
    own text colour is used for text when the terminal reports one."""
    base = ON_LIGHT if is_light(bg) else ON_DARK
    out = {name: fit(triple(code), bg, READS) for name, code in base.items() if name != "warn"}
    if fg is not None:
        out["text"] = fit(fg, bg, READS)
    out["warn"] = fit(triple(base["warn"]), bg, STANDS_OUT)
    out["on_warn"] = max((BLACK, WHITE), key=lambda c: contrast(c, out["warn"]))
    return out


def set_palette(bg=None, fg=None):
    """Choose the colours. Without a background to measure against, it uses
    the theme's own named colours, which the theme chose to read on itself."""
    global VIOLET, LIME, PINK, CYAN, MUTED, TEXT, WARN
    if bg is None:
        VIOLET, LIME, PINK, CYAN = "\x1b[35m", "\x1b[32m", "\x1b[31m", "\x1b[36m"
        MUTED, TEXT, WARN = "\x1b[90m", "\x1b[39m", "\x1b[43m\x1b[30m"
        return
    p = palette(bg, fg)
    VIOLET, LIME, PINK, CYAN = sgr(p["violet"]), sgr(p["lime"]), sgr(p["pink"]), sgr(p["cyan"])
    MUTED, TEXT = sgr(p["muted"]), sgr(p["text"])
    WARN = sgr(p["warn"], 48) + sgr(p["on_warn"])


set_palette()


def split_colors(b):
    """Take the terminal's colour reports out of a read. Returns the rest and
    what was reported, as {"bg": (r, g, b), "fg": (r, g, b)}."""
    found = {}
    for m in COLOR_REPORT.finditer(b):
        found["fg" if m.group(1) == b"0" else "bg"] = tuple(
            int(h, 16) * 255 // (16 ** len(h) - 1) for h in m.groups()[1:])
    return COLOR_REPORT.sub(b"", b), found

NAMES = {0x00: "NUL", 0x07: "BEL", 0x08: "BS", 0x09: "TAB", 0x0D: "CR", 0x1B: "ESC", 0x7F: "DEL"}
HIDING = ("Cc", "Cf", "Cs", "Co", "Cn", "Zl", "Zp", "Mn", "Me")


# --------------------------------------------------------------------------
# Text -> cells -> rows. A cell is (glyph, style, width) and never splits.
# --------------------------------------------------------------------------

def cells(text, style):
    """One logical line as cells, plus whether anything had to be highlighted."""
    out, odd = [], False
    for ch in text:
        o = ord(ch)
        if 0x20 <= o < 0x7F:
            out.append((ch, style, 1))
            continue
        odd = True
        if unicodedata.category(ch) in HIDING or ch.isspace():
            tok = "⟨%s⟩" % NAMES.get(o, "U+%04X" % o)
            out.append((tok, WARN, len(tok)))
        else:
            wide = unicodedata.east_asian_width(ch) in ("W", "F")
            out.append((ch, WARN, 2 if wide else 1))
    return out, odd


def wrap(cs, width):
    """Cells -> rows of at most width columns. Continuation rows lose two
    columns to a "↪ " marker. Breaks after a space when one sits in the last
    40% of the row, so words stay whole; otherwise breaks hard."""
    rows, cur, used = [], [], 0
    for c in cs:
        avail = width if not rows else width - 2
        if used + c[2] > avail and cur:
            cut = None
            for i in range(len(cur) - 1, -1, -1):
                if cur[i][0] == " ":
                    if sum(x[2] for x in cur[:i + 1]) >= avail * 0.6:
                        cut = i + 1
                    break
            if cut is None:
                rows.append(cur)
                cur = []
            else:
                rows.append(cur[:cut])
                cur = cur[cut:]
            used = sum(x[2] for x in cur)
        cur.append(c)
        used += c[2]
    rows.append(cur)
    return rows


def paint(row, soft_before, soft_after):
    """Row -> string. A space at a soft break shows as ␣, so the rows read
    back as exactly the text."""
    s = (MUTED + "↪ " + RESET) if soft_before else ""
    for i, (g, st, _) in enumerate(row):
        if g == " " and soft_after and i == len(row) - 1:
            s += MUTED + "␣" + RESET
        else:
            s += st + g + RESET
    return s


def joined(parts, style, width):
    """Parts as one logical line, with a dot between them -> painted rows. The
    dots are the card's own, so they aren't highlighted as odd text."""
    cs = []
    for part in parts:
        if cs:
            cs += [(" ", style, 1), ("·", style, 1), (" ", style, 1)]
        cs += cells(part, style)[0]
    rows = wrap(cs, width) if cs else []
    return [paint(r, i > 0, i < len(rows) - 1) for i, r in enumerate(rows)]


def block(pieces, width):
    """Logical lines [(text, style)] -> painted rows, and whether any were odd."""
    out, odd = [], False
    for text, style in pieces:
        cs, o = cells(text, style)
        odd = odd or o
        rows = wrap(cs, width)
        for i, r in enumerate(rows):
            out.append(paint(r, i > 0, i < len(rows) - 1))
    return out, odd


# --------------------------------------------------------------------------
# What the ask is about.
# --------------------------------------------------------------------------

def tool_input(d):
    ti = d.get("tool_input")
    return ti if isinstance(ti, dict) else {"input": ti}


def diff_pieces(old, new):
    """An edit as a unified diff. The two header lines are skipped by
    position: a changed line can itself start with "--" or "++"."""
    diff = difflib.unified_diff(str(old).split("\n"), str(new).split("\n"),
                                lineterm="", n=2)
    out = []
    for ln in itertools.islice(diff, 2, None):
        st = LIME if ln.startswith("+") else PINK if ln.startswith("-") \
            else VIOLET if ln.startswith("@@") else TEXT
        out.append((ln, st))
    return out


def body_pieces(d):
    tool, ti = d.get("tool_name", ""), tool_input(d)
    out = []
    if tool == "Bash":
        out += [(ln, TEXT + BOLD) for ln in str(ti.get("command", "")).split("\n")]
    elif tool == "Edit":
        out.append((str(ti.get("file_path", "")), CYAN))
        if ti.get("replace_all"):
            out.append(("(every match in the file)", MUTED))
        out += diff_pieces(ti.get("old_string", ""), ti.get("new_string", ""))
    elif tool == "Write":
        out.append((str(ti.get("file_path", "")), CYAN))
        out += [("+" + ln, LIME) for ln in str(ti.get("content", "")).split("\n")]
    elif tool == "WebFetch":
        out.append((str(ti.get("url", "")), CYAN))
        out += [(ln, TEXT) for ln in str(ti.get("prompt", "")).split("\n") if ln]
    elif ti.get("notebook_path"):
        out.append((str(ti.get("notebook_path", "")), CYAN))
        out += [(ln, TEXT) for ln in json.dumps(ti, indent=2, ensure_ascii=False).split("\n")]
    elif not ti:
        out.append(("(no arguments)", MUTED))
    else:
        out += [(ln, TEXT) for ln in json.dumps(ti, indent=2, ensure_ascii=False).split("\n")]
    return out


def flags(d):
    """Things about a Bash call that change what it means to allow it."""
    ti = tool_input(d)
    out = []
    if ti.get("dangerouslyDisableSandbox") is True:
        out.append("runs outside the sandbox")
    if ti.get("run_in_background") is True:
        out.append("runs in the background")
    return out


def tilde(path):
    home = os.environ.get("HOME", "")
    return "~" + path[len(home):] if home and path.startswith(home) else path


# --------------------------------------------------------------------------
# The screen.
# --------------------------------------------------------------------------

class Card:
    def __init__(self, d):
        self.d = d
        self.top = 0
        self.armed = False
        self.seen_end = False   # the whole request has been on screen while armed
        self.focused = True     # until the terminal reports otherwise
        self.too_small = False
        self.room = 1           # body rows on screen, for paging
        self.mode = "keys"      # or "note"
        self.note = b""
        self.hint = False       # "scroll to the end" after a refused y, until the next key

    def head(self, W):
        label = str(self.d.get("label") or self.d.get("tool_name") or "?")
        rows = [VIOLET + "● " + RESET + TEXT + "Claude asks: " + RESET]
        rows[0] += block([(label, VIOLET + BOLD)], W - 14)[0][0]   # Claude's own name for it
        if not self.focused:
            rows.append(WARN + " ⚠ This window doesn't have your keyboard. Click it, then answer. "
                        + RESET)
        where = [x for x in (str(self.d.get("session", "")), str(self.d.get("pane", "")),
                             tilde(str(self.d.get("cwd", "")))) if x]
        rows += joined(where, MUTED, W)
        why = str(tool_input(self.d).get("description", "") or "")
        if why:   # Claude's own words, so labelled, and kept short
            r = block([("Claude says: " + why, MUTED + ITALIC)], W)[0]
            if len(r) > WHY_ROWS:
                r = r[:WHY_ROWS]
                r[-1] += MUTED + " …" + RESET
            rows += r
        for f in flags(self.d):
            rows.append(WARN + " ⚠ " + f + " " + RESET)
        return rows

    def lines(self, cols, rows):
        """The screen as rows. rows=0 means no height limit (preview)."""
        W = max(24, cols - 4)
        head = self.head(W)
        body, odd = block(body_pieces(self.d), W)
        if odd:
            head.append(WARN + " ⚠ hidden or non-ASCII characters below are highlighted " + RESET)

        # Fixed rows: a blank top line, the head, two rules, two footer rows.
        fixed = 1 + len(head) + 2 + 2
        room = rows - fixed if rows else len(body)
        self.too_small = room < 1
        if self.too_small:
            return [""] + head[:max(0, rows - 2)] + [
                PINK + "This window is too small to show the request." + RESET]
        self.room = room
        self.top = max(0, min(self.top, max(0, len(body) - room)))
        view = body[self.top:self.top + room]
        if self.armed and self.top + room >= len(body):
            self.seen_end = True

        below = len(body) - (self.top + len(view))
        if below > 0:
            tag = " ↓ %d more · j/k or space " % below
            bottom = MUTED + "─" * 2 + tag + "─" * max(0, W - 2 - len(tag)) + RESET
        else:
            bottom = MUTED + "─" * W + RESET
        return [""] + head + [MUTED + "─" * W + RESET] + view + [bottom] + self.footer(W)

    def footer(self, W):
        if self.mode == "note":
            typed = self.note.decode("utf-8", "replace")
            line, _ = block([("Tell Claude why › " + typed, PINK)], W - 1)
            return line[:-1] + [line[-1] + TEXT + "▌" + RESET,
                                MUTED + "enter  deny with this note    esc  back" + RESET]

        def key(k, label, color, off=False):
            c = MUTED if (off or not self.armed) else color
            return c + BOLD + k + RESET + (MUTED if not self.armed else TEXT) + " " + label + RESET

        y_off = not self.seen_end
        labels = [("y", "allow", LIME, y_off), ("n", "deny", PINK, False),
                  ("d", "deny with a note", PINK, False), ("g", "go to the pane", CYAN, False),
                  ("esc", "later", MUTED, False)]
        if sum(len(k) + len(l) + 4 for k, l, _, _ in labels) > W:     # a narrow float
            short = {"deny with a note": "note", "go to the pane": "pane"}
            labels = [(k, short.get(l, l), c, o) for k, l, c, o in labels]
        hint = ""
        if self.armed and y_off:
            hint = (PINK if self.hint else MUTED) + "scroll to the end to allow" + RESET
        return ["   ".join(key(k, l, c, o) for k, l, c, o in labels), hint]


def strip(s):
    return re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", s)


def show_palette(args):
    """Each colour for a background, with its contrast: against the page, or
    for on_warn against the warning block."""
    bg = triple(args[0])
    p = palette(bg, triple(args[1]) if len(args) > 1 else None)
    for name in sorted(p):
        against = p["warn"] if name == "on_warn" else bg
        print("%s %02X%02X%02X %.2f" % ((name,) + p[name] + (contrast(p[name], against),)))


def render_preview(args):
    path = args[0]
    cols = int(args[1]) if len(args) > 1 and args[1].isdigit() else 72
    with open(path) as f:
        card = Card(json.load(f))
    card.armed = True
    for ln in card.lines(cols, 0):
        print(("  " + strip(ln)).rstrip())


# --------------------------------------------------------------------------
# Running in the float.
# --------------------------------------------------------------------------

def split_focus(b):
    """Take the terminal's focus reports out of a read. Returns the rest and
    the latest report: True for in, False for out, None for neither."""
    i, o = b.rfind(FOCUS_IN), b.rfind(FOCUS_OUT)
    focus = None if i == o == -1 else i > o
    return b.replace(FOCUS_IN, b"").replace(FOCUS_OUT, b""), focus


def main():
    if sys.argv[1:2] == ["--render"]:
        render_preview(sys.argv[2:])
        return
    if sys.argv[1:2] == ["--palette"]:
        show_palette(sys.argv[2:])
        return
    inp, fifo = sys.argv[1], sys.argv[2]
    with open(inp) as f:
        card = Card(json.load(f))

    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    out = sys.stdout
    answered = [False]

    def answer(obj):
        if answered[0]:
            return
        answered[0] = True
        try:   # non-blocking: if the hook stopped listening, just go
            w = os.open(fifo, os.O_WRONLY | os.O_NONBLOCK)
            os.write(w, (json.dumps(obj) + "\n").encode())
            os.close(w)
        except OSError:
            pass

    def restore():
        out.write("\x1b[?1004l\x1b[?25h\x1b[?1049l")
        out.flush()
        termios.tcsetattr(fd, termios.TCSADRAIN, saved)

    def leave(*_):
        answer({"choice": "later"})
        restore()
        os._exit(0)

    for s in (signal.SIGHUP, signal.SIGTERM):
        signal.signal(s, leave)

    def draw():
        size = os.get_terminal_size(fd)
        rows = card.lines(size.columns, size.lines)
        out.write("\x1b[H\x1b[2J" + "\r\n".join("  " + r + "\x1b[K" for r in rows[:size.lines]))
        out.flush()

    tty.setraw(fd)

    # Ask the terminal for its background and text colours, and wait a moment
    # for both. Anything else that arrives now was typed for something else.
    seen = {}
    out.write("\x1b]11;?\x1b\\\x1b]10;?\x1b\\")
    out.flush()
    asked, early = time.monotonic(), b""
    while len(seen) < 2 and time.monotonic() - asked < QUERY_S:
        if select.select([fd], [], [], 0.02)[0]:
            early, found = split_colors(early + os.read(fd, 256))
            seen.update(found)
    set_palette(seen.get("bg"), seen.get("fg"))

    out.write("\x1b[?1049h\x1b[?25l\x1b[?1004h")
    held, held_since = b"", 0.0   # the start of a colour report that a read cut off
    t_arm = time.monotonic() + ARM_S
    last_size = os.get_terminal_size(fd)
    draw()
    try:
        while True:
            ready, _, _ = select.select([fd], [], [], 0.15)
            size = os.get_terminal_size(fd)
            if size != last_size:          # the float resizes just after it opens
                last_size = size
                card.seen_end = False      # what I saw was a different frame
                draw()
            if not card.armed and time.monotonic() >= t_arm:
                card.armed = True
                draw()
            if held and time.monotonic() - held_since > HOLD_S:
                held = b""                 # the rest never came: drop it, it was never keys
            if not ready:
                continue
            b, focus = split_focus(held + os.read(fd, 64))
            if focus is not None and focus != card.focused:
                card.focused = focus
                draw()
            # A colour report that comes late is never keys, and neither is a
            # piece of one: its letters include d and g. A piece waits here
            # for the rest.
            b, found = split_colors(b)
            cut = COLOR_REPORT_START.search(b)
            if cut and len(b) - cut.start() <= 64:
                if not held:
                    held_since = time.monotonic()
                held, b = b[cut.start():], b[:cut.start()]
            else:
                held = b""
            if found:
                seen.update(found)
                set_palette(seen.get("bg"), seen.get("fg"))
                draw()
            if not b:
                continue
            if not card.armed:
                t_arm = time.monotonic() + ARM_S   # still typing: wait for a pause
                continue
            card.hint = False

            if card.mode == "note":
                if b in (b"\r", b"\n"):
                    answer({"choice": "deny", "message": card.note.decode("utf-8", "replace").strip()})
                    break
                if b == b"\x1b":
                    card.mode, card.note = "keys", b""
                elif b in (b"\x7f", b"\x08"):   # one character, however many bytes
                    while card.note and (card.note[-1] & 0xC0) == 0x80:
                        card.note = card.note[:-1]
                    card.note = card.note[:-1]
                elif b[:1] >= b" ":
                    card.note += b
                draw()
                continue

            if b in (b"y", b"Y"):
                if card.seen_end and not card.too_small:
                    answer({"choice": "allow"})
                    break
                card.hint = True
            elif b in (b"n", b"N"):
                answer({"choice": "deny"})
                break
            elif b in (b"d", b"D"):
                card.mode = "note"
            elif b in (b"g", b"G"):
                answer({"choice": "goto"})
                break
            elif b in (b"\x1b", b"q", b"\x03"):
                answer({"choice": "later"})
                break
            elif b in (b"j", b"\x1b[B", b"\x0e"):
                card.top += 1
            elif b in (b"k", b"\x1b[A", b"\x10"):
                card.top = max(0, card.top - 1)
            elif b in (b" ", b"\x1b[6~"):        # a page, keeping one row for context
                card.top += max(1, card.room - 1)
            elif b in (b"b", b"\x1b[5~"):
                card.top = max(0, card.top - max(1, card.room - 1))
            draw()
    finally:
        answer({"choice": "later"})
        restore()


if __name__ == "__main__":
    main()
