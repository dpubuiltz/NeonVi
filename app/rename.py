#!/usr/bin/python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""rename.py FOLDER NAME: gives a copy of the source our app's name, in every spelling, in texts and in file names.
The new name has as many letters as the old one, so nothing moves inside the ready-built programs either (Engine/repack.py).
What the licence asks to keep is kept: copyright lines, credits, links to the projects this is built on, NOTICE and LICENSE."""
import os, re, sys
root, name = sys.argv[1], sys.argv[2]
assert len(name) == 6
WHOLE = re.compile(r'(?i)copyright|sahib453|credit required|\bbuilt on silvex|grew out of|silvex contributors|by @?zidhuship')
KEEP = re.compile(r'(?:https?://)?(?:www\.)?(?:github\.com/|api\.github\.com/repos/)?zidhuship/silvex[\w./#-]*|silvex-metal-prebuilt-v2|silvex-pipelines(?:-screen)?|github\.com/dpubuiltz/silvex-m1[\w./#-]*|dpubuiltz/silvex-m1')
FILES = {'NOTICE', 'LICENSE', 'rename.py'}
def new(t):
    return t.replace('io.github.zidhuship.', 'io.github.dpubuiltz.').replace('silvex', name.lower()).replace('SILVEX', name.upper()).replace('Silvex', name)
def line(l):
    if WHOLE.search(l): return l
    out, at = [], 0
    for m in KEEP.finditer(l): out += [new(l[at:m.start()]), m[0]]; at = m.end()
    return ''.join(out) + new(l[at:])
count = 0
for folder, folders, files in os.walk(root, topdown=False):
    if '/build/ModuleCache' in folder or '/.git/' in folder + '/': continue
    for f in files:
        p = os.path.join(folder, f)
        if f not in FILES and not os.path.islink(p):
            data = open(p, 'rb').read()
            if b'\0' not in data[:4096] and b'ilvex' in data.lower():
                try: t = data.decode()
                except UnicodeDecodeError: continue
                n = ''.join(map(line, t.splitlines(True)))
                if n != t: open(p, 'wb').write(n.encode()); count += 1
        if new(f) != f: os.rename(p, os.path.join(folder, new(f)))
    b = os.path.basename(folder)
    if folder != root and new(b) != b: os.rename(folder, os.path.join(os.path.dirname(folder), new(b)))
print('renamed in', count, 'files')
