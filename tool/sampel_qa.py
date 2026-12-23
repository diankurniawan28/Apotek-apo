import base64
import hashlib
import io
from PIL import Image, ImageDraw, ImageFont

font = ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf', 38)
print('const sampel = <String, String>{')
for kategori, label, g, awalan in [
    ('harga', 'Harga Rp12.500', None, '55cff5245f605ec7'),
    ('faktur', 'Faktur INV-2026-001', None, '6bc6128d1ead1aab'),
    ('aman', 'Tablet ABC', None, '44f2d098ee842872'),
    ('jelas', 'Tablet ABC', 0, 'fff2b90e428b7ab4'),
    ('samar210', 'Tablet ABC', 210, '65e79c4eed48f317'),
    ('samar235', 'Tablet ABC', 235, 'fc9ab7dd7b34c1a0'),
]:
    im = Image.new('RGB', (640, 200), 'white')
    d = ImageDraw.Draw(im)
    d.text((20, 15), label, font=font, fill='black')
    if g is not None:
        d.text((20, 100), 'PIN 4826', font=font, fill=(g,) * 3)
    buf = io.BytesIO()
    im.save(buf, 'PNG')
    png = buf.getvalue()
    digest = hashlib.sha256(png).hexdigest()[:16]
    print(f"  '{kategori}_{digest}_{digest == awalan}': '{base64.b64encode(png).decode()}',")
print('};')
