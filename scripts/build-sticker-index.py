#!/usr/bin/env python3
"""Build the extended whiteboard sticker index (~2000 OpenMoji pictograms, CC BY-SA 4.0).

Arabic keywords come from Unicode CLDR Arabic annotations (Unicode License) for standard emoji and from a
small hand-written EN->AR dictionary (scripts/sticker_ar_dict.py) for OpenMoji extras.
Inputs (downloaded beforehand): /tmp/openmoji.json, /tmp/ar.json, /tmp/ard.json
Output: public/whiteboard/stickers/library.json = [[file, english, arabic keywords], ...] and the SVG files.
"""
import json, re, subprocess, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
from sticker_ar_dict import D, TOPIC_AR

REPO = Path(__file__).resolve().parent.parent
OUT = REPO / 'public' / 'whiteboard' / 'stickers'
RAW = 'https://raw.githubusercontent.com/hfg-gmuend/openmoji/master/color/svg'
SKIP_SUB = {'brand', 'subdivision-flag', 'regional-indicator', 'queer-symbols'}

ar = json.load(open('/tmp/ar.json'))['annotations']['annotations']
ar.update(json.load(open('/tmp/ard.json'))['annotationsDerived']['annotations'])
data = [e for e in json.load(open('/tmp/openmoji.json'))
        if not e.get('skintone_base_hexcode') and e['group'] != 'component' and e['subgroups'] not in SKIP_SUB]

def cldr(e):
    c = ''.join(chr(int(h, 16)) for h in e['hexcode'].split('-'))
    for k in (c, c + '\ufe0f', c.replace('\ufe0f', '')):
        if k in ar: return ar[k]
    return None

entries = []
for e in data:
    en = e['annotation']
    words = set()
    a = cldr(e)
    if a:
        words.update(a.get('default', [])); words.update(a.get('tts', []))
    else:
        hay = ' '.join([en, e.get('tags') or '', e.get('openmoji_tags') or '']).lower()
        for w in re.findall(r'[a-z]+', hay):
            if w in D: words.update(D[w].split())
        if not words: continue  # no Arabic way to match it: skip
        t = TOPIC_AR.get(e['subgroups'])
        if t: words.update(t.split())
    entries.append([f"{e['hexcode']}.svg", en, ' '.join(sorted(words))])

need = [(f, OUT / f) for f, _, _ in entries if not (OUT / f).exists()]
if need:
    lst = '\n'.join(f'{RAW}/{f} {d}' for f, d in need)
    subprocess.run(['xargs', '-P', '12', '-n', '2', 'sh', '-c', 'curl -sfL -m 30 "$0" -o "$1"'], input=lst, text=True, check=True)
entries = [x for x in entries if (OUT / x[0]).exists() and (OUT / x[0]).stat().st_size > 0]
json.dump(entries, open(OUT / 'library.json', 'w', encoding='utf-8'), ensure_ascii=False, separators=(',', ':'))
print(len(entries), 'stickers;', sum((OUT / x[0]).stat().st_size for x in entries) // 1024, 'KiB svg;', (OUT / 'library.json').stat().st_size // 1024, 'KiB index')
