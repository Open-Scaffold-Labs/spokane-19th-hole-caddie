#!/usr/bin/env python3
"""Writes server/tests/fixtures/qr-vectors.json: reference QR matrices from the python 'qrcode' library (pip install qrcode)
for web/qr.js to match. Byte mode and error correction level M, with the version and mask forced (versions 1..10 times all
8 masks), plus automatic-version cases. Rows are hex strings, most significant bit first, one bit per module, dark = 1.

Run: python3 scripts/generate-qr-fixtures.py
"""
import json
import pathlib
import qrcode
from qrcode.util import QRData, MODE_8BIT_BYTE

OUT = pathlib.Path(__file__).resolve().parent.parent / "server/tests/fixtures/qr-vectors.json"
# Byte capacity at level M for versions 1..10 (the table in the QR Code standard).
CAPACITY = [14, 26, 42, 62, 84, 106, 122, 152, 180, 213]
ALPHABET = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_/:.?=&#%"


def text_of(length, seed):
    """Deterministic mixed-case text, so the symbol is really byte mode."""
    return "".join(ALPHABET[(i * 7 + seed * 13 + i * i) % len(ALPHABET)] for i in range(length))


def rows_hex(modules):
    out = []
    for row in modules:
        bits = "".join("1" if m else "0" for m in row)
        bits += "0" * (-len(bits) % 4)
        out.append(format(int(bits, 2), "0%dx" % (len(bits) // 4)))
    return out


def build(text, version, mask):
    qr = qrcode.QRCode(version=version, error_correction=qrcode.constants.ERROR_CORRECT_M, mask_pattern=mask, border=0)
    qr.add_data(QRData(text.encode("utf-8"), mode=MODE_8BIT_BYTE))
    qr.make(fit=version is None)
    return qr


cases = []
for v in range(1, 11):
    for mask in range(8):
        length = CAPACITY[v - 1] if mask % 2 == 0 else max(1, CAPACITY[v - 1] * (mask + 1) // 9)
        text = text_of(length, v * 8 + mask)
        qr = build(text, v, mask)
        assert qr.version == v and qr.mask_pattern == mask
        cases.append({"text": text, "version": v, "mask": mask, "size": len(qr.modules), "rows": rows_hex(qr.modules)})

auto = []
for text in [
    "https://spokane.example/join/K7M2PQ",
    "http://localhost:8787/join/ABC234",
    "K7M2PQ",
    "Spokane 19th Hole: Indian Canyon, Ana pays Ben $4.00",
    text_of(60, 3),
    text_of(100, 5),
    text_of(150, 7),
    text_of(213, 9),
    "café über – Downriver",
]:
    qr = build(text, None, None)
    rows = rows_hex(qr.modules)  # before best_mask_pattern(), which redraws qr.modules while it scores each mask
    auto.append({"text": text, "version": qr.version, "mask": qr.best_mask_pattern(), "size": len(qr.modules), "rows": rows})

OUT.write_text(json.dumps({"generator": "scripts/generate-qr-fixtures.py (python qrcode %s)" % getattr(qrcode, "__version__", "?"), "forced": cases, "auto": auto}, indent=0) + "\n")
print("wrote %s: %d forced, %d auto" % (OUT, len(cases), len(auto)))
