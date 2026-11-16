#!/usr/bin/env python3
"""Turns docs/PRIVACY-POLICY.md into docs/photographair-privacy.html, the page in the public LabKey folder askidd_public.

Run from the repository root after any change to the policy: python3 -I Tools/privacy-html.py
It knows the small part of Markdown the policy uses: a title, ## headings, paragraphs, - bullets and | tables.
"""
import html, re, sys, pathlib

root = pathlib.Path(__file__).resolve().parent.parent
source = (root / "docs/PRIVACY-POLICY.md").read_text(encoding="utf-8")

def inline(text):
    text = html.escape(text, quote=False)
    return re.sub(r"([\w.+-]+@[\w-]+(?:\.[\w-]+)+)", r'<a href="mailto:\1">\1</a>', text)

out, bullets, table = [], [], []
def flush():
    global bullets, table
    if bullets:
        out.append("<ul>" + "".join(f"<li>{inline(b)}</li>" for b in bullets) + "</ul>")
        bullets = []
    if table:
        head, rows = table[0], [r for r in table[1:] if not set("".join(r)) <= set("-: ")]
        out.append("<table><thead><tr>" + "".join(f"<th>{inline(c)}</th>" for c in head) + "</tr></thead><tbody>"
                   + "".join("<tr>" + "".join(f"<td>{inline(c)}</td>" for c in r) + "</tr>" for r in rows) + "</tbody></table>")
        table = []

title = "PhotographAir privacy policy"
for line in source.splitlines():
    if line.startswith("# "):
        flush(); title = line[2:].strip(); out.append(f"<h1>{inline(title)}</h1>")
    elif line.startswith("## "):
        flush(); out.append(f"<h2>{inline(line[3:].strip())}</h2>")
    elif line.startswith("- "):
        bullets.append(line[2:].strip())
    elif line.startswith("|"):
        table.append([c.strip() for c in line.strip().strip("|").split("|")])
    elif line.strip():
        flush(); out.append(f"<p>{inline(line.strip())}</p>")
    else:
        flush()
flush()

page = f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)}</title>
<style>
  body {{ font: 16px/1.55 -apple-system, BlinkMacSystemFont, "Helvetica Neue", Arial, sans-serif; color: #1d1d1f; background: #fff; margin: 0; }}
  main {{ max-width: 760px; margin: 0 auto; padding: 32px 16px 64px; }}
  h1 {{ font-size: 28px; margin: 0 0 12px; }}
  h2 {{ font-size: 20px; margin: 32px 0 8px; }}
  p, li {{ color: #333; }}
  table {{ border-collapse: collapse; width: 100%; margin: 12px 0; font-size: 15px; }}
  th, td {{ border: 1px solid #ddd; padding: 8px 10px; text-align: left; vertical-align: top; }}
  th {{ background: #f5f5f7; }}
  td:first-child {{ white-space: nowrap; font-weight: 600; }}
  a {{ color: #0a6b6b; }}
  @media (max-width: 560px) {{ td:first-child {{ white-space: normal; }} }}
</style>
</head>
<body>
<main>
{chr(10).join(out)}
</main>
</body>
</html>
"""
(root / "docs/photographair-privacy.html").write_text(page, encoding="utf-8")
print("wrote docs/photographair-privacy.html", len(page), "bytes")
