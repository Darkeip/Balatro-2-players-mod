"""Bundle the guest site into one portable, offline-openable HTML file."""
import base64
import hashlib
from pathlib import Path

root = Path(__file__).resolve().parent
read = lambda f: (root / f).read_text(encoding="utf-8")
css = read("style.css")
js = read("transport.js") + "\n" + read("app.js")
def policy(data):
    return "'sha256-" + base64.b64encode(hashlib.sha256(data.encode()).digest()).decode() + "'"

page = read("template.html").replace("default-src 'self';",
    f"default-src 'none'; script-src {policy(js)}; style-src {policy(css)};")
page = page.replace('<link rel="stylesheet" href="style.css">', "<style>" + css + "</style>")
page = page.replace('<script defer src="transport.js"></script>', "").replace('<script defer src="app.js"></script>', "")
page = page.replace("</body>", "<script>" + js + "</script></body>")
(root.parent / "docs" / "index.html").write_bytes(page.encode())
