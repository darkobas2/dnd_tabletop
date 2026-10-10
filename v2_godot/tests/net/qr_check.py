"""Decodes QR code PNGs with OpenCV and prints {"path": text|null} as JSON (a "" means undecodable)."""
import json, sys
try:
    import cv2
except ImportError:
    print(json.dumps({"error": "cv2 missing"}))
    sys.exit(0)
out = {}
det = cv2.QRCodeDetector()
for p in sys.argv[1:]:
    img = cv2.imread(p)
    text = ""
    if img is not None:
        text, _pts, _straight = det.detectAndDecode(img)
    out[p] = text
print(json.dumps(out))
