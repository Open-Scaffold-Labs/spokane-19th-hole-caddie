#!/usr/bin/env python3
"""Generate QR test fixtures for the Android QrEncoder from the python 'qrcode' library.

Every fixture forces byte mode, error correction level M, a version and a mask, so the Kotlin encoder must reproduce
the exact module matrix. Each fixture also records the standard four-rule penalty of the matrix (computed here
independently) so the Kotlin mask choice can be checked too.

Run: python3 scripts/generate-android-qr-fixtures.py
"""
import json
import sys
from pathlib import Path

import qrcode
from qrcode import constants, util

ROOT = Path(__file__).resolve().parent.parent
TARGET = ROOT / "android/core/src/test/resources/qr-fixtures.json"
CAPACITY = [14, 26, 42, 62, 84, 106, 122, 152, 180, 213]


def payload(version, salt):
    """Deterministic text that fills most of the version's capacity (and needs it)."""
    lo = CAPACITY[version - 2] + 1 if version > 1 else 4
    n = min(CAPACITY[version - 1], lo + 3)
    base = "https://example.org/join/ABC234?v=%d&s=%d&" % (version, salt)
    text = (base * 40)[:n]
    return text


def matrix(text, version, mask):
    qr = qrcode.QRCode(version=version, error_correction=constants.ERROR_CORRECT_M, mask_pattern=mask, border=0)
    qr.add_data(util.QRData(text.encode("utf-8"), mode=util.MODE_8BIT_BYTE), optimize=0)
    qr.make(fit=False)
    return [[bool(c) for c in row] for row in qr.get_matrix()]


def penalty(m):
    n = len(m)
    score = 0
    for grid in (m, [list(col) for col in zip(*m)]):
        for row in grid:
            run = 1
            for i in range(1, n):
                if row[i] == row[i - 1]:
                    run += 1
                else:
                    if run >= 5:
                        score += 3 + run - 5
                    run = 1
            if run >= 5:
                score += 3 + run - 5
    for r in range(n - 1):
        for c in range(n - 1):
            if m[r][c] == m[r][c + 1] == m[r + 1][c] == m[r + 1][c + 1]:
                score += 3
    pat = [1, 0, 1, 1, 1, 0, 1, 0, 0, 0, 0]
    for grid in (m, [list(col) for col in zip(*m)]):
        for row in grid:
            bits = [1 if v else 0 for v in row]
            for i in range(n - 10):
                w = bits[i:i + 11]
                if w == pat:
                    score += 40
                if w == pat[::-1]:
                    score += 40
    dark = sum(sum(1 for v in row if v) for row in m)
    score += 10 * (abs(dark * 100 // (n * n) - 50) // 5)
    return score


def rows(m):
    return ["".join("1" if v else "0" for v in row) for row in m]


def main():
    fixtures = []
    for version in range(1, 11):
        for salt in (1, 2):
            text = payload(version, salt)
            penalties = []
            for mask in range(8):
                m = matrix(text, version, mask)
                penalties.append(penalty(m))
                # Keep every mask for versions 1, 7 and 10; two masks elsewhere, to keep the file small.
                if version in (1, 7, 10) or mask in (version % 8, (version + 3) % 8):
                    fixtures.append({"text": text, "version": version, "mask": mask, "rows": rows(m)})
            best = penalties.index(min(penalties))
            fixtures.append({"text": text, "version": version, "mask": best, "rows": rows(matrix(text, version, best)), "penalties": penalties, "auto": True})
    # Short realistic link.
    text = "http://10.0.2.2:8080/join/K7M2PQ"
    penalties = [penalty(matrix(text, 3, m)) for m in range(8)]
    best = penalties.index(min(penalties))
    fixtures.append({"text": text, "version": 3, "mask": best, "rows": rows(matrix(text, 3, best)), "penalties": penalties, "auto": True})
    TARGET.parent.mkdir(parents=True, exist_ok=True)
    TARGET.write_text(json.dumps({"errorCorrection": "M", "mode": "byte", "fixtures": fixtures}, separators=(",", ":")))
    print("wrote %s (%d fixtures, %d bytes)" % (TARGET.relative_to(ROOT), len(fixtures), TARGET.stat().st_size))
    return 0


if __name__ == "__main__":
    sys.exit(main())
