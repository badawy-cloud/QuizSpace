#!/usr/bin/env python3
"""Find a node in a uiautomator dump.

Usage:
  ui_node.py PATH NEEDLE                 -> "x y" of the first node whose text or
                                            content-desc contains NEEDLE, or MISSING
  ui_node.py --class CLASS --index N PATH -> "x y" of the Nth node of that class
  ui_node.py --exists PATH NEEDLE         -> FOUND or MISSING

Prints a tap target on stdout and nothing else, so a shell can use it directly.
"""
import re
import sys
from xml.etree import ElementTree as ET

BOUNDS = re.compile(r'\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]')


def nodes(path):
    try:
        root = ET.parse(path).getroot()
    except Exception:
        return []
    out = []
    for node in root.iter():
        m = BOUNDS.match(node.get('bounds') or '')
        if not m:
            continue
        x1, y1, x2, y2 = (int(v) for v in m.groups())
        if x2 <= x1 or y2 <= y1:
            continue
        out.append({
            'text': (node.get('text') or '') + ' ' + (node.get('content-desc') or ''),
            'class': node.get('class') or '',
            'x': (x1 + x2) // 2,
            'y': (y1 + y2) // 2,
        })
    return out


def main(argv):
    if not argv:
        print('MISSING')
        return 0
    if argv[0] == '--bottom':
        # A Flutter card merges its rows into one node, so the centre of the
        # match is not the row: take the bottom edge of the smallest matching
        # node instead, where the last row of that card sits.
        path, needle = argv[1], argv[2]
        hits = []
        for node in ET.parse(path).getroot().iter():
            m = BOUNDS.match(node.get('bounds') or '')
            if not m:
                continue
            blob = (node.get('text') or '') + ' ' + (node.get('content-desc') or '')
            if needle in blob:
                x1, y1, x2, y2 = (int(v) for v in m.groups())
                hits.append((y2 - y1, x1, y1, x2, y2))
        if not hits:
            print('MISSING')
            return 0
        _, x1, y1, x2, y2 = min(hits)
        print(f'{(x1 + x2) // 2} {max(y1 + 20, y2 - 40)}')
        return 0
    if argv[0] == '--exists':
        path, needle = argv[1], argv[2]
        hit = any(needle in n['text'] for n in nodes(path))
        print('FOUND' if hit else 'MISSING')
        return 0
    if argv[0] == '--button':
        # A label can appear as a heading as well as on the control, and the
        # first match is not always the tappable one. Prefer a real Button whose
        # label matches; fall back to the last match, furthest down the form.
        path, needle = argv[1], argv[2]
        candidates = [n for n in nodes(path) if needle in n['text']]
        if not candidates:
            print('MISSING')
            return 0
        buttons = [n for n in candidates if 'Button' in n['class']]
        # The submit is the last one: the same words also label the tab that
        # switches the form between sign-in and sign-up, and that tab sits at
        # the top. Tapping it is a no-op that looks like a dead submit button.
        chosen = buttons[-1] if buttons else candidates[-1]
        print(f"{chosen['x']} {chosen['y']}")
        return 0
    if argv[0] == '--class':
        cls, index, path = argv[1], int(argv[3]), argv[4]
        found = [n for n in nodes(path) if cls in n['class']]
        if len(found) <= index:
            print('MISSING')
            return 0
        print(f"{found[index]['x']} {found[index]['y']}")
        return 0
    path, needle = argv[0], argv[1]
    for n in nodes(path):
        if needle in n['text']:
            print(f"{n['x']} {n['y']}")
            return 0
    print('MISSING')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
