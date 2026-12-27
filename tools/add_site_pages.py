#!/usr/bin/env python3
"""Makes the exported web game findable: search and share tags, readable text
while the game loads, and the plain pages in web/ (rules, sitemap).

    tools/add_site_pages.py build/web [https://address/of/the/game/]

Run after the web export. Search engines cannot read a game drawn on a canvas,
so everything they should know has to be in the HTML.
"""
import html
import json
import pathlib
import re
import shutil
import sys

DEFAULT_SITE = "https://xtremrakib007.github.io/RsLUDO/"
WEB = pathlib.Path(__file__).resolve().parent.parent / "web"
PAGES = ["ludo-rules", "snakes-and-ladders"]
# Published only once web/contact.json says who is responsible and how to reach them.
LEGAL_PAGES = ["privacy", "delete-account"]
CONTACT_FIELDS = ("developer", "email", "policy_date")


def head_tags(info: dict, site: str) -> str:
    title, text = html.escape(info["title"]), html.escape(info["description"])
    data = {
        "@context": "https://schema.org",
        "@type": ["VideoGame", "WebApplication"],
        "name": "RS Ludo",
        "url": site,
        "image": site + "img/share.jpg",
        "description": info["description"],
        "applicationCategory": "GameApplication",
        "genre": "Board game",
        "operatingSystem": "Any",
        "gamePlatform": "Web browser",
        "playMode": ["MultiPlayer", "CoOp"],
        "numberOfPlayers": {"@type": "QuantitativeValue", "minValue": 2, "maxValue": 4},
        "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
    }
    return f"""<title>{title}</title>
<meta name="description" content="{text}">
<link rel="canonical" href="{site}">
<meta property="og:type" content="website">
<meta property="og:site_name" content="RS Ludo">
<meta property="og:title" content="{title}">
<meta property="og:description" content="{text}">
<meta property="og:url" content="{site}">
<meta property="og:image" content="{site}img/share.jpg">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="RS Ludo: Ludo and Snakes and Ladders boards">
<meta name="twitter:card" content="summary_large_image">
<script type="application/ld+json">{json.dumps(data)}</script>
<style>#rs-about{{position:absolute;top:0;bottom:16%;left:0;right:0;display:flex;flex-direction:column;justify-content:center;align-items:center;padding:24px;text-align:center;color:#e8ebff;font:17px/1.5 system-ui,-apple-system,sans-serif}}#rs-about h1{{margin:0 0 12px;color:#ffd35c;font-size:32px;line-height:1.2}}#rs-about p{{margin:0 0 12px;max-width:440px}}#rs-about a{{color:#9cc4ff;margin:0 8px;display:inline-block}}</style>"""


# Shown over the loading bar; Godot removes it with the bar when the game starts.
ABOUT = """<div id="rs-about">
<h1>Play Ludo online with friends</h1>
<p>RS Ludo is loading. It is free and needs no download.</p>
<p>Play with 2 to 4 players online, team up 2 vs 2, talk by voice, or share one device for Ludo and Snakes &amp; Ladders.</p>
<p><a href="ludo-rules/">Ludo rules</a> <a href="snakes-and-ladders/">Snakes &amp; Ladders</a></p>
</div>
"""


def replace_once(text: str, old: str, new: str) -> str:
    if text.count(old) != 1:
        sys.exit(f"add_site_pages: expected exactly one {old!r} in index.html, found {text.count(old)}")
    return text.replace(old, new)


def load_contact() -> dict:
    """The filled-in contact details, or {} while any is missing."""
    raw = json.loads((WEB / "contact.json").read_text(encoding="utf-8"))
    contact = {k: str(raw.get(k, "")).strip() for k in CONTACT_FIELDS}
    if all(contact.values()):
        return contact
    if 'online/privacy_url="http' in (WEB.parent / "project.godot").read_text(encoding="utf-8"):
        sys.exit("add_site_pages: the app links to the privacy policy, but web/contact.json is not filled in")
    print("Privacy and delete-account pages left out: fill in web/contact.json to publish them")
    return {}


def main() -> None:
    build = pathlib.Path(sys.argv[1])
    site = (sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] else DEFAULT_SITE).rstrip("/") + "/"
    contact = load_contact()
    pages = PAGES + (LEGAL_PAGES if contact else [])
    about = ABOUT.replace("</a></p>", '</a> <a href="privacy/">Privacy</a></p>') if contact else ABOUT
    index = build / "index.html"
    page = index.read_text(encoding="utf-8")
    page = re.sub(r"<meta property=['\"]og:[^>]*>\s*", "", page)
    page = replace_once(page, "<title>RS Ludo</title>", head_tags(json.loads((WEB / "index_extra.json").read_text()), site))
    page = replace_once(page, '<progress id="status-progress">', about + '<progress id="status-progress">')
    index.write_text(page, encoding="utf-8")

    shutil.copytree(WEB / "img", build / "img", dirs_exist_ok=True)
    shutil.copy(WEB / "site.css", build / "site.css")
    for name in pages:
        (build / name).mkdir(exist_ok=True)
        text = (WEB / name / "index.html").read_text(encoding="utf-8").replace("{{SITE}}", site)
        for key, value in contact.items():
            text = text.replace("{{" + key.upper() + "}}", html.escape(value))
        if "{{" in text:
            sys.exit(f"add_site_pages: web/{name}/index.html has an unknown placeholder")
        (build / name / "index.html").write_text(text, encoding="utf-8")
    urls = "".join(f"  <url><loc>{site}{p}</loc></url>\n" for p in [""] + [n + "/" for n in pages])
    (build / "sitemap.xml").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n' + urls + "</urlset>\n")
    print(f"Added search tags, {len(pages)} pages and a sitemap for {site}")


if __name__ == "__main__":
    main()
