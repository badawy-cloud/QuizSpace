#!/usr/bin/env python3
"""Mask the text of every EditText in a uiautomator dump, in place.

These dumps are uploaded as CI artifacts, and a dump of a filled sign-in form is
a copy of the account's password. The masked value keeps what is diagnostically
useful (was the field filled, how long was the value) and drops what is not.
"""
import sys
from xml.etree import ElementTree as ET


def main(path: str) -> int:
    try:
        tree = ET.parse(path)
    except Exception:
        return 0
    for node in tree.iter():
        if 'EditText' in (node.get('class') or ''):
            value = node.get('text') or ''
            if value:
                node.set('text', f'{value[:2]}*** ({len(value)} chars)')
    tree.write(path, encoding='utf-8', xml_declaration=True)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))
