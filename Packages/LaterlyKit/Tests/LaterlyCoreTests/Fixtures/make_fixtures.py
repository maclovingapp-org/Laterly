#!/usr/bin/env python3
"""Writes Laterly's extractor fixtures: pages/<name>.html and expectations.json.

Each page copies the structure of a kind of site people save from (a news site, WordPress, Medium,
Substack, Ghost, a docs site, a wiki, a forum, a paywalled teaser, a video page, an old table layout,
a page with lazy-loaded images, pages in Japanese and Arabic, and so on), filled with original text
written for these tests, so the fixtures can be kept in the repository and redistributed.

Every page has marker sentences in its article body (which must survive extraction) and clutter
(navigation, adverts, share bars, newsletter boxes, related stories, comments, cookie banners) whose
phrases must not. Run it again after editing: python3 make_fixtures.py
"""
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
PAGES = os.path.join(HERE, "pages")

PARAGRAPHS = [
    "The harbour wakes before the town does, and by six the first boats have already cleared the breakwater, their engines low and steady, their decks stacked with crates that smell of rope, diesel and cold water.",
    "Nobody planned the market that grew along the quay, yet every stall seems to know its place, from the baker who arrives with flour on her sleeves to the man who sharpens knives, scissors and the occasional garden spade.",
    "Researchers who study small towns often say that routine is a kind of infrastructure, as real as roads or pipes, because it carries information, trust and help from one household to the next without anyone writing it down.",
    "When the storm came in late October, the tide rose higher than anyone could remember, flooding cellars, lifting benches from the promenade and carrying a blue rowing boat all the way to the steps of the library.",
    "Restoring an old bicycle teaches patience in a way few hobbies do, because every rusted bolt has its own history, and forcing one usually means a long evening with penetrating oil, a heat gun and a bruised thumb.",
    "The first rule of the workshop is that tools go back where they came from, a rule that sounds fussy until you have spent twenty minutes looking for a spoke key while a wheel spins slowly, unevenly, on the stand.",
    "Good soup starts with onions cooked slowly, salted early and stirred often, until they turn soft and golden, sweet enough to taste like a decision rather than an ingredient, and ready for stock, beans or barley.",
    "Software teams rarely fail because of one bad decision; they fail because of a hundred small ones that each seemed reasonable, such as skipping a test, postponing a migration or keeping an old flag for one more release.",
    "A well written error message tells you what happened, why it matters and what to do next, in plain words, without blame, and it never asks you to contact an administrator who does not exist.",
    "The observatory sits on a ridge above the village, and on clear winter nights the astronomers can see the faint smudge of a neighbouring galaxy, older light than any building, language or tree in the valley below.",
    "Gardeners in dry climates have learned to plant in the autumn, when the soil is still warm and the rains are on their way, so roots can settle in before the long, bright, thirsty months of summer arrive.",
    "Learning a second language as an adult is humbling, partly because you know exactly what you want to say, and partly because your mouth refuses to cooperate, turning confident sentences into slow, careful approximations.",
    "Train timetables are a quiet miracle of coordination, balancing freight, passengers, repairs and weather, and the people who build them talk about minutes the way poets talk about syllables, with care and some suspicion.",
    "The museum's newest room holds only one object, a wooden chair worn smooth by a century of use, and visitors tend to linger there longer than in the galleries full of gold, glass and painted ceilings.",
    "Long walks are good for thinking because they give the mind something simple to do, one foot after another, while the more complicated parts of a problem untangle themselves somewhere just out of view.",
    "Every printed map is a set of choices about what to leave out, which is why two maps of the same city can feel like portraits of different places, one made of streets, the other made of parks and water.",
    "The orchestra rehearsed the slow movement eleven times, not because anyone played badly, but because the conductor wanted the silence between the phrases to feel deliberate, patient and almost loud.",
    "Archivists say that the most fragile records are not the oldest ones, but the ones from the last thirty years, stored on formats that nobody can read anymore, in folders named by people who have since left.",
    "Bees choose their new home by a kind of debate, with scouts dancing for the sites they prefer until one location wins enough support, a process that biologists have compared to a careful, noisy election.",
    "Writing a recipe for other people is harder than cooking it, because you have to notice everything you do without thinking, like how hot is hot, how long is a while and what a good dough feels like.",
    "The ferry crossing takes forty minutes in calm weather, long enough for a coffee, a crossword and a conversation with a stranger who turns out to have grown up three streets away from your grandmother.",
    "Repairing furniture rather than replacing it is slowly becoming normal again, helped by workshops, online guides and a growing number of people who would rather keep a wobbly table than buy a new flat one.",
    "Mountain huts are run on a simple bargain, where walkers carry out their rubbish, keep their boots by the door and accept a shared dormitory in exchange for soup, a dry bed and a view of the dawn.",
    "The city's first tram line opened with a brass band, speeches and a ribbon that refused to tear, and the newspaper of the day described the ride as smooth, modern and only slightly terrifying.",
]

CLUTTER = {
    "nav": "Home Sections World Business Culture Opinion Sign in",
    "newsletter": "Sign up for our daily newsletter and never miss a story",
    "related": "Related stories you might have missed",
    "ad": "Advertisement",
    "share": "Share on Facebook Share on Twitter Copy link",
    "cookie": "We use cookies to improve your experience. Accept all cookies",
    "comments": "Join the conversation: 248 comments",
    "footer": "About us Careers Contact Privacy policy Terms of use",
    "promo": "Subscribe now for only 1 a week",
    "trending": "Trending now: the ten best gadgets of the year",
}


def paras(seed, count):
    return [PARAGRAPHS[(seed * 7 + i * 5) % len(PARAGRAPHS)] for i in range(count)]


def marker(name, which):
    return f"Marker {which} for {name} sits in the article body."


def page(title, head_extra, body, lang="en", charset="utf-8"):
    return f"""<!DOCTYPE html>
<html lang="{lang}">
<head>
<meta charset="{charset}">
<title>{title}</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
{head_extra}
<script>window.dataLayer = window.dataLayer || []; function gtag(){{dataLayer.push(arguments);}}</script>
<style>body {{ font-family: sans-serif; }}</style>
</head>
<body>
{body}
<script src="/assets/app.js"></script>
</body>
</html>
"""


def og(title, site=None, author=None, date=None, image=None, description=None, kind="article", extra=""):
    tags = [f'<meta property="og:title" content="{title}">', f'<meta property="og:type" content="{kind}">']
    if site:
        tags.append(f'<meta property="og:site_name" content="{site}">')
    if author:
        tags.append(f'<meta name="author" content="{author}">')
    if date:
        tags.append(f'<meta property="article:published_time" content="{date}">')
    if image:
        tags.append(f'<meta property="og:image" content="{image}">')
    if description:
        tags.append(f'<meta name="description" content="{description}">')
    return "\n".join(tags) + extra


def p_tags(items):
    return "\n".join(f"<p>{t}</p>" for t in items)


def site_header():
    return f"""<header class="site-header"><div class="logo"><a href="/">The Daily Quay</a></div>
<nav class="main-nav"><ul>{''.join(f'<li><a href="/{w.lower()}">{w}</a></li>' for w in CLUTTER['nav'].split())}</ul></nav></header>
<div class="cookie-banner" role="dialog"><p>{CLUTTER['cookie']}</p><button>Accept</button></div>"""


def site_footer():
    return f"""<footer class="site-footer"><ul>{''.join(f'<li><a href="/x">{w}</a></li>' for w in CLUTTER['footer'].split('  '))}</ul>
<p>{CLUTTER['footer']}</p></footer>"""


def related():
    links = "".join(f'<li><a href="/story-{i}">Another story number {i} about the harbour</a></li>' for i in range(6))
    return f'<aside class="related-stories"><h3>{CLUTTER["related"]}</h3><ul>{links}</ul></aside>'


def newsletter():
    return f'<div class="newsletter-signup"><h4>{CLUTTER["newsletter"]}</h4><form><input type="email"><button>Sign up</button></form></div>'


def share():
    return f'<div class="share-bar social"><a href="#">{CLUTTER["share"]}</a></div>'


def ad():
    return f'<div class="ad-slot ad-container"><span>{CLUTTER["ad"]}</span><iframe src="https://ads.example.net/slot"></iframe></div>'


def comments():
    items = "".join(f'<li class="comment"><p>Reader {i} says this was a fine read, thanks.</p></li>' for i in range(5))
    return f'<section id="comments" class="comments-area"><h3>{CLUTTER["comments"]}</h3><ol>{items}</ol></section>'


FIXTURES = []


def fixture(name, html, title, must=None, must_not=None, images=0, author=None, code=False, table=False, quote=False,
            completeness="full", kind="article", site=None, date_year=None):
    FIXTURES.append({
        "name": name, "html": html, "title": title, "mustContain": must or [], "mustNotContain": must_not or [],
        "minImages": images, "author": author, "hasCode": code, "hasTable": table, "hasQuote": quote,
        "completeness": completeness, "kind": kind, "siteName": site, "year": date_year,
    })


STANDARD_CLUTTER = [CLUTTER["nav"], CLUTTER["newsletter"], CLUTTER["related"], CLUTTER["share"], CLUTTER["cookie"],
                    CLUTTER["comments"], "Another story number 3"]


def news_site(name, seed, title, author, layout):
    body_paras = [marker(name, 1)] + paras(seed, 7) + [marker(name, 2)]
    ps = list(body_paras)
    inner = p_tags(ps[:3]) + ad() + p_tags(ps[3:6]) + newsletter() + p_tags(ps[6:])
    figure = f'<figure class="lead"><img src="https://img.example.com/{name}/lead.jpg" width="1200" height="800" alt="The harbour at dawn"><figcaption>The harbour at dawn. Photo by a staff photographer.</figcaption></figure>'
    if layout == "article":
        main = f'<main><article class="story"><h1>{title}</h1><p class="byline">By {author}</p>{figure}<div class="story-body">{inner}</div>{share()}</article>{related()}</main>'
    elif layout == "divs":
        main = f'<div id="page"><div class="col-main"><div class="headline"><h1>{title}</h1></div><div class="author-line">By {author}</div>{figure}<div class="article-text">{inner}</div>{share()}</div><div class="sidebar">{related()}<div class="trending"><p>{CLUTTER["trending"]}</p></div></div></div>'
    else:
        main = f'<div class="wrapper"><section class="content-area"><h1 class="entry-title">{title}</h1><span class="author vcard">{author}</span>{figure}<section class="entry-content">{inner}</section></section>{related()}</div>'
    html = page(f"{title} | The Daily Quay", og(title, "The Daily Quay", author, "2026-03-14T08:00:00Z", f"https://img.example.com/{name}/lead.jpg"),
                site_header() + main + comments() + site_footer())
    fixture(name, html, title, [marker(name, 1), marker(name, 2), body_paras[3][:60]], STANDARD_CLUTTER + [CLUTTER["ad"]], images=1,
            author=author, site="The Daily Quay", date_year=2026)


news_site("news-article-tag", 1, "Harbour market draws record crowds after the storm", "Mara Ellison", "article")
news_site("news-div-soup", 2, "Ferry timetable changes for the winter season", "Tobias Renn", "divs")
news_site("news-section-layout", 3, "The library reopens with a single wooden chair", "Ines Calder", "section")


def wordpress(name, seed, title):
    body_paras = [marker(name, 1)] + paras(seed, 6) + [marker(name, 2)]
    content = p_tags(body_paras[:3]) + "<h2>What the volunteers found</h2>" + p_tags(body_paras[3:5]) + \
        "<blockquote><p>We kept every bolt in a jar, labelled by year, and the jars told the story better than we could.</p></blockquote>" + \
        "<ul><li>Clean the chain with a stiff brush and warm soapy water.</li><li>Dry everything before you oil anything at all.</li><li>Check the brake pads for wear and replace them in pairs.</li></ul>" + \
        p_tags(body_paras[5:])
    html = page(f"{title} &#8211; Spoke and Sprocket", og(title, "Spoke and Sprocket", "Dana Whitlow", "2025-09-02T10:30:00+02:00"),
                f"""<div id="page" class="site"><header id="masthead" class="site-header"><p class="site-title"><a href="/">Spoke and Sprocket</a></p>
<nav id="site-navigation" class="main-navigation"><div class="menu-primary-container"><ul id="primary-menu" class="menu"><li><a href="/">{CLUTTER['nav']}</a></li></ul></div></nav></header>
<div id="content" class="site-content"><div id="primary" class="content-area"><main id="main" class="site-main">
<article id="post-123" class="post-123 post type-post status-publish hentry"><header class="entry-header"><h1 class="entry-title">{title}</h1>
<div class="entry-meta"><span class="posted-on"><time class="entry-date published" datetime="2025-09-02T10:30:00+02:00">2 September 2025</time></span> <span class="byline">by <span class="author vcard"><a class="url fn n" href="/author/dana">Dana Whitlow</a></span></span></div></header>
<div class="entry-content">{content}<div class="sharedaddy sd-sharing-enabled"><h3 class="sd-title">Share this:</h3>{share()}</div></div>
<footer class="entry-footer"><span class="cat-links">Posted in Workshop</span></footer></article>
<nav class="navigation post-navigation"><a href="/prev">Previous post</a></nav>{comments()}</main></div>
<aside id="secondary" class="widget-area"><section class="widget widget_recent_entries"><h2 class="widget-title">Recent Posts</h2><ul><li><a href="/a">{CLUTTER['trending']}</a></li></ul></section>{newsletter()}</aside></div>
<footer id="colophon" class="site-footer"><div class="site-info">{CLUTTER['footer']}</div></footer></div>""")
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "We kept every bolt in a jar", "Dry everything before you oil"],
            [CLUTTER["nav"], CLUTTER["comments"], CLUTTER["trending"], CLUTTER["newsletter"], "Share this:", "Previous post"],
            author="Dana Whitlow", quote=True, site="Spoke and Sprocket", date_year=2025)


wordpress("wordpress-classic", 4, "How we restored forty bicycles in one winter")
wordpress("wordpress-twentytwenty", 5, "A beginner's guide to truing a wheel")


def medium(name, seed, title):
    body_paras = [marker(name, 1)] + paras(seed, 6) + [marker(name, 2)]
    sections = "".join(f'<div class="ab ca"><p class="pw-post-body-paragraph lh li lj lk ll" data-selectable-paragraph="">{t}</p></div>' for t in body_paras)
    html = page(f"{title} | by Riley Okafor | Medium", og(title, "Medium", "Riley Okafor", "2024-05-20T12:00:00Z", "https://miro.example.com/max/1400/lead.png") +
                '<script type="application/ld+json">{"@context":"https://schema.org","@type":"NewsArticle","headline":"' + title + '","author":{"@type":"Person","name":"Riley Okafor"},"datePublished":"2024-05-20T12:00:00Z","isAccessibleForFree":true}</script>',
                f"""<div id="root"><div class="a b c"><div class="metabar"><nav><a href="/">{CLUTTER['nav']}</a></nav></div>
<main><article><div class="l"><section><div class="gn go gp gq"><div class="ab ca"><h1 class="pw-post-title">{title}</h1></div>
<div class="speechify-ignore"><div class="pw-author"><a href="/@riley">Riley Okafor</a></div><span>Follow</span><span>8 min read</span></div>
<figure class="paragraph-image"><div><picture><source srcset="https://miro.example.com/max/700/lead.png 700w, https://miro.example.com/max/1400/lead.png 1400w" type="image/webp"><img alt="Diagram" class="bg lazy" width="700" height="400" src="https://miro.example.com/max/60/lead.png?q=20"></picture></div></figure>
{sections}</div></section></div></article>
<div class="pw-responses"><p>{CLUTTER['comments']}</p></div><div class="recirculation"><h2>More from Riley Okafor</h2><p>{CLUTTER['trending']}</p></div></main></div></div>""")
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], [CLUTTER["nav"], CLUTTER["comments"], "More from Riley Okafor", "8 min read"],
            images=1, author="Riley Okafor", site="Medium", date_year=2024)


medium("medium-post", 6, "Why small teams should write their decisions down")
medium("medium-publication", 7, "The hidden cost of feature flags")


def substack(name, seed, title):
    body_paras = [marker(name, 1)] + paras(seed, 7) + [marker(name, 2)]
    html = page(title, og(title, "The Slow Letter", "Amara Quinn", "2025-01-10T07:00:00Z"),
                f"""<div id="entry"><div class="main-menu"><div class="navbar-buttons"><a>{CLUTTER['nav']}</a></div></div>
<div class="single-post-container"><div class="container"><div class="single-post"><div class="post-header"><h1 class="post-title published">{title}</h1>
<h3 class="subtitle">On patience, soup and other slow things</h3><div class="post-meta"><a class="frontend-pencraft-Text-module__decoration">Amara Quinn</a><div>Jan 10, 2025</div></div></div>
<div class="available-content"><div class="body markup" dir="auto">{p_tags(body_paras[:4])}<div class="subscription-widget-wrap"><div class="subscription-widget"><p>{CLUTTER['newsletter']}</p><form><input type="email"></form></div></div>{p_tags(body_paras[4:])}</div></div>
<div class="post-footer"><div class="post-ufi">{share()}</div></div></div></div></div><div class="comments-section"><p>{CLUTTER['comments']}</p></div></div>""")
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], [CLUTTER["newsletter"], CLUTTER["comments"], CLUTTER["share"]],
            author="Amara Quinn", site="The Slow Letter", date_year=2025)


substack("substack-letter", 8, "Notes on making soup in a small kitchen")


def ghost(name, seed, title):
    body_paras = [marker(name, 1)] + paras(seed, 6) + [marker(name, 2)]
    html = page(f"{title}", og(title, "Field Notes", "Owen Hart", "2023-11-01T09:00:00Z", "https://fieldnotes.example.org/content/images/feature.jpg"),
                f"""<div class="viewport"><header id="gh-head" class="gh-head"><nav class="gh-head-inner"><a class="gh-head-logo">Field Notes</a><ul class="nav"><li><a>{CLUTTER['nav']}</a></li></ul></nav></header>
<main id="site-main" class="site-main"><article class="article post"><header class="article-header gh-canvas"><h1 class="article-title">{title}</h1><p class="article-excerpt">A short walk through the observatory.</p>
<figure class="article-image"><img srcset="/content/images/size/w300/feature.jpg 300w, /content/images/size/w1000/feature.jpg 1000w, /content/images/size/w2000/feature.jpg 2000w" src="/content/images/size/w2000/feature.jpg" alt="Telescope"></figure></header>
<section class="gh-content gh-canvas">{p_tags(body_paras[:3])}<figure class="kg-card kg-image-card kg-card-hascaption"><img src="/content/images/2023/11/dome.jpg" class="kg-image" alt="The dome" loading="lazy" width="1600" height="1067"><figcaption>The dome at dusk.</figcaption></figure>{p_tags(body_paras[3:])}</section></article>
<section class="footer-cta"><h2>{CLUTTER['newsletter']}</h2></section><aside class="read-more-wrap"><h3>{CLUTTER['related']}</h3></aside></main>
<footer class="site-footer"><p>{CLUTTER['footer']}</p></footer></div>""")
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "The dome at dusk."], [CLUTTER["nav"], CLUTTER["newsletter"], CLUTTER["related"], CLUTTER["footer"]],
            images=2, site="Field Notes", date_year=2023)


ghost("ghost-blog", 9, "A night at the ridge observatory")


def docs_page(name, title):
    html = page(f"{title} - Tidewater Docs", og(title, "Tidewater Docs"),
                f"""<div class="docs-layout"><header class="topbar"><a>Tidewater</a><nav><a>Guides</a><a>API</a><a>Blog</a><input type="search" placeholder="Search docs"></nav></header>
<aside class="docs-sidebar"><nav class="toc-nav"><ul>{''.join(f'<li><a href="/docs/{i}">Sidebar topic {i}</a></li>' for i in range(20))}</ul></nav></aside>
<main class="docs-content"><article class="markdown-body"><h1>{title}</h1>
<p>{marker(name, 1)} Timetables are loaded from a single feed file, parsed once and kept in memory, so lookups stay fast even on a small server.</p>
<h2>Install the client</h2><p>Add the package to your project, then import it in the file that reads the feed, as the example below shows.</p>
<pre><code class="language-swift">import Tidewater

let feed = try Feed(contentsOf: url)
for departure in feed.departures(from: "Quay") {{
    print(departure.time, departure.destination)
}}</code></pre>
<h2>Options</h2><p>Every option has a safe default, and the table lists the ones most people change when they deploy, together with what each one controls.</p>
<table><thead><tr><th>Option</th><th>Default</th><th>Meaning</th></tr></thead><tbody>
<tr><td><code>refresh</code></td><td>300</td><td>Seconds between feed refreshes</td></tr>
<tr><td><code>timezone</code></td><td>UTC</td><td>Zone used for printed times</td></tr>
<tr><td><code>strict</code></td><td>false</td><td>Reject rows with missing stops</td></tr></tbody></table>
<p>{marker(name, 2)} If the feed cannot be read, the client keeps the last good copy and reports the error, rather than serving an empty timetable to riders.</p>
</article><nav class="pagination-nav"><a href="/prev">Previous: Getting started</a><a href="/next">Next: Deploying</a></nav>
<div class="feedback-widget"><p>Was this page helpful? Yes No</p></div></main>
<aside class="on-this-page"><h4>On this page</h4><ul><li><a href="#install">Install the client</a></li><li><a href="#options">Options</a></li></ul></aside></div>""")
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "feed.departures(from:", "Seconds between feed refreshes"],
            ["Sidebar topic 7", "Was this page helpful", "Previous: Getting started", "On this page"], code=True, table=True, site="Tidewater Docs")


docs_page("docs-reference", "Reading a timetable feed")


def wiki(name, title):
    body = [marker(name, 1)] + paras(10, 5) + [marker(name, 2)]
    html = page(f"{title} - Wikifolk", og(title, "Wikifolk"),
                f"""<div id="mw-page-base"></div><div id="mw-head"><div id="p-personal" role="navigation"><ul><li>Create account</li><li>Log in</li></ul></div>
<div id="left-navigation"><div class="vector-menu-tabs"><ul><li>Article</li><li>Talk</li></ul></div></div></div>
<div id="mw-panel" class="vector-legacy-sidebar"><div class="portal" role="navigation"><h3>Navigation</h3><ul><li>Main page</li><li>Contents</li><li>Random article</li></ul></div></div>
<div id="content" class="mw-body" role="main"><h1 id="firstHeading" class="firstHeading">{title}</h1><div id="siteSub">From Wikifolk, the free encyclopedia</div>
<div id="bodyContent" class="vector-body"><div id="mw-content-text" class="mw-body-content"><div class="mw-parser-output">
<table class="infobox vcard"><tbody><tr><th colspan="2">Harbour tram</th></tr><tr><th>Opened</th><td>1902</td></tr><tr><th>Length</th><td>4.2 km</td></tr><tr><th>Stops</th><td>11</td></tr></tbody></table>
<p>{body[0]}<sup id="cite_ref-1" class="reference"><a href="#cite_note-1">[1]</a></sup></p>
<div id="toc" class="toc" role="navigation"><div class="toctitle"><h2>Contents</h2></div><ul><li><a href="#History">1 History</a></li><li><a href="#Route">2 Route</a></li></ul></div>
<h2><span class="mw-headline" id="History">History</span><span class="mw-editsection">[edit]</span></h2>{p_tags(body[1:4])}
<h2><span class="mw-headline" id="Route">Route</span><span class="mw-editsection">[edit]</span></h2>{p_tags(body[4:])}
<h2><span class="mw-headline" id="References">References</span></h2><div class="reflist"><ol class="references"><li id="cite_note-1">Town council minutes, 1901.</li></ol></div>
<div class="navbox" role="navigation"><table><tr><th>Transport in the region</th></tr><tr><td><a>Ferry</a> · <a>Bus</a> · <a>Rail</a> · <a>Tram</a> · <a>Cable car</a></td></tr></table></div>
</div></div></div></div><div id="footer" role="contentinfo"><ul><li>This page was last edited on 3 March 2026.</li><li>Privacy policy</li></ul></div>""")
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], ["Create account", "Random article", "This page was last edited", "Transport in the region"],
            site="Wikifolk")


wiki("wiki-encyclopedia", "Harbour tram")


def forum(name, title):
    question = f"{marker(name, 1)} I have an old three-speed hub that slips under load in second gear, even after I adjusted the cable twice, cleaned the indicator chain and checked the shifter for play. What else should I look at before I open the hub itself?"
    answer = f"{marker(name, 2)} A slipping second gear on these hubs is almost always the pawls, which get sticky when old grease hardens. Before you open it, drip light oil into the oil port, ride for a day and see whether it improves, because sometimes that is all it needs."
    html = page(f"{title} - Bicycles Q&A", og(title, "Bicycles Q&A"),
                f"""<header class="s-topbar"><a>Bicycles Q&amp;A</a><nav><a>Questions</a><a>Tags</a><a>Users</a><a>Log in</a><a>Sign up</a></nav></header>
<div id="left-sidebar" class="left-sidebar"><nav role="navigation"><ol><li>Home</li><li>Questions</li><li>Tags</li><li>Users</li><li>Companies</li></ol></nav></div>
<div id="content"><div id="question-header"><h1 itemprop="name"><a class="question-hyperlink">{title}</a></h1></div>
<div id="mainbar" role="main"><div class="question" id="question"><div class="post-layout"><div class="votecell"><div class="js-vote-count">14</div></div>
<div class="postcell"><div class="s-prose js-post-body" itemprop="text"><p>{question}</p></div><div class="post-taglist"><a class="post-tag">hub</a><a class="post-tag">gears</a></div></div></div></div>
<div id="answers"><h2>2 Answers</h2><div class="answer accepted-answer"><div class="post-layout"><div class="votecell">22</div><div class="answercell"><div class="s-prose js-post-body" itemprop="text"><p>{answer}</p><p>If oil does not help, the hub needs a full strip and clean, which takes an evening with the right tools and a clear bench.</p></div></div></div></div></div></div>
<div id="sidebar" class="show-votes"><div class="s-sidebarwidget"><h4>Hot Network Questions</h4><ul><li><a>{CLUTTER['trending']}</a></li></ul></div></div></div>
<footer id="footer" class="site-footer"><p>{CLUTTER['footer']}</p></footer>""")
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], ["Hot Network Questions", "Companies", CLUTTER["trending"]], site="Bicycles Q&A")


forum("forum-question", "Three-speed hub slips in second gear")


def paywall(name, title, jsonld):
    body = [marker(name, 1)] + paras(11, 1)
    head = og(title, "The Ledger", "Priya Nandi", "2026-02-01T06:00:00Z")
    if jsonld:
        head += '<script type="application/ld+json">{"@context":"https://schema.org","@type":"NewsArticle","headline":"' + title + '","isAccessibleForFree":false,"hasPart":{"@type":"WebPageElement","isAccessibleForFree":false,"cssSelector":".paywall"}}</script>'
    html = page(f"{title} | The Ledger", head,
                site_header() + f"""<main><article><h1>{title}</h1><p class="byline">By Priya Nandi</p><div class="article-body">{p_tags(body)}
<div class="paywall meteredContent"><div class="tp-modal"><h2>{CLUTTER['promo']}</h2><p>Already a subscriber? Log in to keep reading.</p></div></div></div></article></main>""" + site_footer())
    fixture(name, html, title, [marker(name, 1)], [CLUTTER["promo"], CLUTTER["nav"]], author="Priya Nandi", completeness="partial", site="The Ledger")


paywall("paywall-jsonld", "Rates hold steady as the harbour budget grows", True)
paywall("paywall-markers", "Inside the ferry company's new contract", False)


def app_shell(name):
    html = page("Board – Plannerly", og("Board", "Plannerly"),
                """<div id="__next"><noscript>You need to enable JavaScript to run this app.</noscript><div class="loading-spinner"></div></div>
<script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{}}}</script>""")
    fixture(name, html, "Board", [], ["enable JavaScript"], completeness="titleOnly", site="Plannerly")


app_shell("spa-app-shell")


def signin_wall(name):
    html = page("Sign in – Teamspace", "",
                """<div class="auth"><h1>Sign in to continue</h1><form><label>Email</label><input type="email"><label>Password</label><input type="password"><button>Sign in</button></form><p><a>Forgot password?</a></p></div>""")
    fixture(name, html, "Sign in – Teamspace", [], ["Forgot password"], completeness="titleOnly")


signin_wall("signin-wall")


def video_page(name):
    title = "Truing a wheel in ten minutes"
    head = og(title, "YouTube", None, None, "https://i.ytimg.example.com/vi/abc123/maxresdefault.jpg",
              "A quick walk through truing a bicycle wheel with a spoke key and a zip tie.", kind="video.other") + \
        '<meta property="video:duration" content="612"><script type="application/ld+json">{"@context":"https://schema.org","@type":"VideoObject","name":"' + title + '","description":"A quick walk through truing a bicycle wheel with a spoke key and a zip tie.","thumbnailUrl":"https://i.ytimg.example.com/vi/abc123/maxresdefault.jpg","uploadDate":"2025-04-05","duration":"PT10M12S","author":{"@type":"Person","name":"Workshop Sam"}}</script>'
    html = page(f"{title} - YouTube", head,
                f"""<div id="masthead"><a>Home</a><a>Shorts</a><a>Subscriptions</a><input placeholder="Search"></div>
<div id="player"><video src="blob:https://example"></video></div><div id="info"><h1 class="title">{title}</h1>
<div id="description"><p>{marker(name, 1)} A quick walk through truing a bicycle wheel with a spoke key and a zip tie, filmed in one take at the bench.</p></div></div>
<div id="related"><p>{CLUTTER['trending']}</p></div><div id="comments"><p>{CLUTTER['comments']}</p></div>""")
    fixture(name, html, title, [marker(name, 1)], [CLUTTER["comments"], "Subscriptions"], kind="video", site="YouTube")


video_page("video-youtube")


def lazy_images(name):
    title = "Ten photographs from the flood"
    body = [marker(name, 1)] + paras(12, 4) + [marker(name, 2)]
    imgs = ""
    for i in range(3):
        imgs += f'<figure><img class="lazyload" src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" data-src="https://cdn.example.com/flood/{i}.jpg" width="1200" height="800" alt="Flood {i}"><noscript><img src="https://cdn.example.com/flood/{i}.jpg" alt="Flood {i}"></noscript><figcaption>Flood photograph {i}.</figcaption></figure>'
    html = page(title, og(title, "Coast Weekly", "Lena Brook"),
                site_header() + f'<main><article class="post"><h1>{title}</h1><div class="post-content">{p_tags(body[:2])}{imgs}{p_tags(body[2:])}</div>{share()}</article></main>' + site_footer())
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "Flood photograph 1."], [CLUTTER["share"], CLUTTER["nav"]], images=3,
            author="Lena Brook", site="Coast Weekly")


lazy_images("lazy-images-noscript")


def srcset_page(name):
    title = "The tram line opens"
    body = [marker(name, 1)] + paras(13, 5) + [marker(name, 2)]
    pic = '<picture><source type="image/avif" srcset="https://cdn.example.com/tram-800.avif 800w, https://cdn.example.com/tram-1600.avif 1600w"><source type="image/jpeg" srcset="https://cdn.example.com/tram-800.jpg 800w, https://cdn.example.com/tram-1600.jpg 1600w"><img src="https://cdn.example.com/tram-400.jpg" alt="The first tram" loading="lazy"></picture>'
    html = page(title, og(title, "Old Town Gazette"),
                f'<div class="layout"><nav class="navbar">{CLUTTER["nav"]}</nav><article>{p_tags(body[:2])}{pic}{p_tags(body[2:])}</article><div class="promo-box">{CLUTTER["promo"]}</div></div>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], [CLUTTER["promo"], CLUTTER["nav"]], images=1, site="Old Town Gazette")


srcset_page("picture-srcset")


def old_table_layout(name):
    title = "My trip along the coast railway"
    body = [marker(name, 1)] + paras(14, 5) + [marker(name, 2)]
    text = "<br><br>\n".join(body)
    html = f"""<html><head><title>{title}</title><meta http-equiv="Content-Type" content="text/html; charset=iso-8859-1"></head>
<body bgcolor="#ffffff"><table width="100%" border="0"><tr><td width="160" valign="top" class="menu"><a href="/">Home</a><br><a href="/trips">Trips</a><br><a href="/links">Links</a><br><a href="/guestbook">Guestbook</a></td>
<td valign="top"><font face="Verdana" size="2"><b>{title}</b><br><br>
{text}
</font></td></tr></table><center><font size="1">Visitors since 1999: 102384</font></center></body></html>"""
    fixture(name, html.encode("latin-1", "replace").decode("latin-1"), title, [marker(name, 1), marker(name, 2), body[3][:50]], ["Guestbook", "Visitors since 1999"])


old_table_layout("old-table-layout")


def br_paragraphs(name):
    title = "Notes from the allotment"
    body = [marker(name, 1)] + paras(15, 4) + [marker(name, 2)]
    html = page(title, "", f'<div id="wrap"><div id="menu"><a>Home</a> | <a>Archive</a> | <a>About</a></div><div id="post">{"<br><br>".join(body)}</div><div id="footer">{CLUTTER["footer"]}</div></div>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], [CLUTTER["footer"]])


br_paragraphs("br-separated-text")


def recipe(name):
    title = "Slow onion soup with barley"
    jsonld = '<script type="application/ld+json">{"@context":"https://schema.org","@type":"Recipe","name":"' + title + '","author":{"@type":"Person","name":"Noor Haddad"},"datePublished":"2024-10-12","image":["https://cdn.example.com/soup.jpg"],"recipeIngredient":["4 onions","1 litre stock","100 g barley"]}</script>'
    html = page(f"{title} | Kitchen Table", og(title, "Kitchen Table") + jsonld,
                site_header() + f"""<main><article class="recipe-post"><h1>{title}</h1><div class="jump-to"><a href="#recipe">Jump to recipe</a> <a href="#print">Print recipe</a></div>
<div class="entry-content"><p>{marker(name, 1)} {PARAGRAPHS[6]}</p><p>{PARAGRAPHS[19]}</p>{ad()}<p>{PARAGRAPHS[2]}</p>
<div id="recipe" class="wprm-recipe-container"><div class="wprm-recipe"><h2 class="wprm-recipe-name">{title}</h2><h3>Ingredients</h3>
<ul class="wprm-recipe-ingredients"><li>4 large onions, thinly sliced</li><li>1 litre of good vegetable stock</li><li>100 g pearl barley, rinsed</li><li>A knob of butter and a pinch of salt</li></ul>
<h3>Method</h3><ol class="wprm-recipe-instructions"><li>Melt the butter and cook the onions slowly for forty minutes, stirring often.</li><li>Add the stock and the barley and simmer until the barley is tender.</li><li>{marker(name, 2)}</li></ol></div></div></div></article></main>""" + site_footer())
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "pearl barley, rinsed"], [CLUTTER["ad"], CLUTTER["nav"], "Print recipe"], author="Noor Haddad", site="Kitchen Table")


recipe("recipe-jsonld")


def github_readme(name):
    title = "harbour-feed: a tiny timetable parser"
    html = page(f"GitHub - quay/harbour-feed: {title}", og(title, "GitHub"),
                f"""<div class="Header"><a>Product</a><a>Solutions</a><a>Pricing</a><a>Sign in</a><a>Sign up</a></div>
<div class="repository-content"><nav class="UnderlineNav"><a>Code</a><a>Issues 4</a><a>Pull requests 1</a><a>Actions</a></nav>
<div class="file-navigation"><span>main</span><span>Go to file</span></div>
<div id="readme" class="Box md js-code-block-container"><article class="markdown-body entry-content container-lg" itemprop="text">
<h1>harbour-feed</h1><p>{marker(name, 1)} A tiny parser for harbour timetable feeds, with no dependencies and a test suite that runs in under a second on an old laptop.</p>
<h2>Usage</h2><div class="highlight highlight-source-shell"><pre>npm install harbour-feed
harbour-feed parse timetable.csv --json</pre></div>
<p>The parser reads one row at a time, so it can handle feeds far larger than the memory of the machine it runs on, which matters on small servers.</p>
<h2>License</h2><p>{marker(name, 2)} Released under the MIT licence, so you can use it in anything you like.</p></article></div></div>
<div class="Layout-sidebar"><h2>About</h2><p>No description, website, or topics provided.</p><h2>Releases</h2><p>No releases published</p></div>
<footer class="footer"><p>Terms Privacy Security Status Docs Contact</p></footer>""")
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "harbour-feed parse timetable.csv"], ["Pull requests 1", "No releases published", "Terms Privacy Security"], code=True, site="GitHub")


github_readme("github-readme")


def homepage(name):
    items = "".join(f'<div class="card"><a href="/story-{i}"><h3>Headline number {i} about the town</h3></a><p class="dek">Short teaser {i}.</p></div>' for i in range(24))
    html = page("The Daily Quay – News from the harbour", og("The Daily Quay", "The Daily Quay", kind="website"),
                site_header() + f'<main class="front"><section class="top-stories">{items}</section></main>' + site_footer())
    fixture(name, html, "The Daily Quay", [], [CLUTTER["cookie"]], completeness="titleOnly", site="The Daily Quay")


homepage("homepage-link-list")


def japanese(name):
    title = "港町の朝市について"
    body = [
        f"{marker(name, 1)}",
        "港町の朝は早く、六時にはもう最初の船が防波堤を越えていきます。甲板にはロープと軽油と冷たい水の匂いがする木箱が積まれています。",
        "誰も計画したわけではないのに、岸壁沿いの市場にはそれぞれの屋台の場所が自然に決まっています。パン屋は袖に小麦粉をつけてやって来て、刃物研ぎの男は包丁やはさみを研ぎます。",
        "小さな町を研究する人々は、日々の習慣は道路や水道と同じくらい現実的なインフラだとよく言います。情報や信頼や助け合いを、誰も書き留めることなく家から家へと運ぶからです。",
        "十月の終わりに嵐が来たとき、潮は誰の記憶よりも高く上がり、地下室を水浸しにし、遊歩道のベンチを持ち上げ、青い手漕ぎボートを図書館の階段まで運びました。",
        f"{marker(name, 2)}",
    ]
    html = page(title, og(title, "港だより"), f'<header><nav><a>ホーム</a><a>ニュース</a><a>ログイン</a></nav></header><main><article><h1>{title}</h1>{p_tags(body)}</article></main><footer><p>著作権 港だより</p></footer>', lang="ja")
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "防波堤を越えていきます"], ["ログイン", "著作権"], site="港だより")


japanese("japanese-article")


def arabic(name):
    title = "سوق الميناء في الصباح"
    body = [
        f"{marker(name, 1)}",
        "يستيقظ الميناء قبل أن تستيقظ المدينة، وبحلول السادسة تكون القوارب الأولى قد عبرت حاجز الأمواج، ومحركاتها منخفضة وثابتة، وعلى أسطحها صناديق تفوح منها رائحة الحبال والوقود والماء البارد.",
        "لم يخطط أحد للسوق الذي نما على طول الرصيف، ومع ذلك يبدو أن كل كشك يعرف مكانه، من الخبازة التي تصل والدقيق على أكمامها إلى الرجل الذي يشحذ السكاكين والمقصات.",
        "يقول الباحثون الذين يدرسون البلدات الصغيرة إن الروتين نوع من البنية التحتية، حقيقي مثل الطرق أو الأنابيب، لأنه ينقل المعلومات والثقة والمساعدة من بيت إلى آخر.",
        f"{marker(name, 2)}",
    ]
    html = page(title, og(title, "أخبار الميناء"), f'<div dir="rtl"><nav class="menu"><a>الرئيسية</a><a>تسجيل الدخول</a></nav><article><h1>{title}</h1>{p_tags(body)}</article><div class="footer">جميع الحقوق محفوظة</div></div>', lang="ar")
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "حاجز الأمواج"], ["تسجيل الدخول", "جميع الحقوق محفوظة"], site="أخبار الميناء")


arabic("arabic-article")


def interview(name):
    title = "In conversation with a mapmaker"
    qa = ""
    for i, text in enumerate(paras(16, 4)):
        qa += f"<p><strong>Q: What did you learn from map number {i + 1}?</strong></p><p>{text}</p>"
    html = page(title, og(title, "Paper Atlas", "Jonas Feld"),
                site_header() + f'<main><article class="interview"><h1>{title}</h1><p class="byline">By Jonas Feld</p><div class="article-body"><p>{marker(name, 1)}</p>{qa}<p>{marker(name, 2)}</p></div></article>{related()}</main>' + site_footer())
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "What did you learn from map number 3?"], [CLUTTER["related"], CLUTTER["footer"]], author="Jonas Feld", site="Paper Atlas")


interview("interview-qa")


def poetry(name):
    title = "Low tide, a poem"
    lines = ["The water leaves the way a guest does,", "slowly, then all at once,", "and the harbour shows its ribs:", "rope, stone, a shoe, the moon.",
             "We walk out on the wet sand", "as if it had always been a road,", "and the gulls, unconvinced,", "keep their distance and their counsel."]
    stanza1 = "<br>\n".join(lines[:4])
    stanza2 = "<br>\n".join(lines[4:])
    html = page(title, og(title, "Tidelines Poetry"),
                f'<div class="site"><nav class="nav-menu"><a>Poems</a><a>Poets</a><a>Submit</a></nav><div class="poem-wrap entry-content"><h1>{title}</h1><p>{marker(name, 1)}</p><p>{stanza1}</p><p>{stanza2}</p><p>{marker(name, 2)}</p></div><div class="share-icons">{CLUTTER["share"]}</div></div>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "rope, stone, a shoe, the moon."], [CLUTTER["share"], "Submit"], site="Tidelines Poetry")


poetry("poetry-line-breaks")


def footnotes(name):
    title = "On archives that forget"
    body = [marker(name, 1)] + paras(17, 5) + [marker(name, 2)]
    ps = "".join(f'<p>{t}<sup class="footnote-ref"><a href="#fn{i}" id="fnref{i}">{i}</a></sup></p>' for i, t in enumerate(body, 1))
    notes = "".join(f'<li id="fn{i}"><p>Source note {i}, from the county archive. <a href="#fnref{i}">↩</a></p></li>' for i in range(1, 4))
    html = page(title, og(title, "Long Read Quarterly", "Hana Sato"),
                f'<header class="masthead"><nav>{CLUTTER["nav"]}</nav></header><main><article class="longform"><header><h1>{title}</h1><p class="byline">Hana Sato</p></header><div class="prose">{ps}<hr><section class="footnotes"><ol>{notes}</ol></section></div></article></main><div class="subscribe-box">{CLUTTER["promo"]}</div>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], [CLUTTER["promo"], CLUTTER["nav"]], author="Hana Sato", site="Long Read Quarterly")


footnotes("longform-footnotes")


def live_blog(name):
    title = "Storm updates: the tide peaks at noon"
    entries = "".join(f'<div class="live-entry"><time>{10 + i}:00</time><h3>Update {i + 1}</h3><p>{t}</p></div>' for i, t in enumerate([marker(name, 1)] + paras(18, 4) + [marker(name, 2)]))
    html = page(title, og(title, "The Daily Quay"), site_header() + f'<main><div class="liveblog"><h1>{title}</h1><div class="live-entries">{entries}</div></div><div class="ad-sidebar">{ad()}</div></main>' + site_footer())
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], [CLUTTER["ad"], CLUTTER["cookie"]], site="The Daily Quay")


live_blog("live-blog")


def press_release(name):
    title = "Harbour Authority announces new ferry route"
    body = [marker(name, 1)] + paras(19, 4) + [marker(name, 2)]
    html = page(title, og(title, "Harbour Authority Newsroom"),
                f'<div class="gov-header"><a>Skip to main content</a><nav><a>Services</a><a>News</a><a>Contact</a></nav></div><div class="breadcrumbs"><a>Home</a> &gt; <a>News</a></div><main id="main-content"><div class="news-release"><h1>{title}</h1><p class="date">For immediate release</p>{p_tags(body)}<h3>Media contact</h3><p>press@harbour.example</p></div></main><div class="gov-footer"><p>Accessibility statement Freedom of information</p></div>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], ["Skip to main content", "Accessibility statement"], site="Harbour Authority Newsroom")


press_release("press-release")


def review(name):
    title = "Review: the Quayside folding bike"
    body = [marker(name, 1)] + paras(20, 4)
    html = page(title, og(title, "Gear Test", "Sam Ortega"),
                site_header() + f"""<main><article class="review"><h1>{title}</h1><div class="review-score"><span>8/10</span></div>{p_tags(body)}
<div class="pros-cons"><h3>Pros</h3><ul><li>Folds in under ten seconds</li><li>Stable at speed</li></ul><h3>Cons</h3><ul><li>Heavy to carry upstairs</li></ul></div><p>{marker(name, 2)}</p>
<div class="affiliate-disclosure"><p>We may earn a commission when you buy through links on our site.</p></div><div class="buy-buttons"><a>Check price</a><a>Check price</a></div></article></main>""" + site_footer())
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "Folds in under ten seconds"], [CLUTTER["nav"], CLUTTER["footer"]], site="Gear Test")


review("product-review")


def amp(name):
    title = "Bees choose a new home"
    body = [marker(name, 1)] + paras(21, 5) + [marker(name, 2)]
    html = f"""<!doctype html><html amp lang="en"><head><meta charset="utf-8"><title>{title}</title><link rel="canonical" href="https://news.example.com/bees">
<script async src="https://cdn.ampproject.org/v0.js"></script><style amp-custom>body{{color:#222}}</style>{og(title, "Nature Wire")}</head>
<body><amp-sidebar id="sidebar"><nav><a>{CLUTTER['nav']}</a></nav></amp-sidebar><header class="amp-header"><a>Nature Wire</a></header>
<article><h1>{title}</h1><amp-img src="https://news.example.com/bees.jpg" width="1200" height="800" layout="responsive" alt="Bees"></amp-img>{p_tags(body)}</article>
<amp-ad width="300" height="250" type="adsense"></amp-ad><footer><p>{CLUTTER['footer']}</p></footer></body></html>"""
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], [CLUTTER["nav"], CLUTTER["footer"]], site="Nature Wire")


amp("amp-page")


def newsletter_archive(name):
    title = "Issue 42: Maps, ferries and soup"
    body = [marker(name, 1)] + paras(22, 5) + [marker(name, 2)]
    tds = "".join(f'<tr><td class="mcnTextContent" style="padding:9px 18px;">{t}</td></tr>' for t in body)
    html = f"""<html><head><title>{title}</title></head><body><center><table class="bodyTable" width="100%"><tr><td align="center"><table class="templateContainer" width="600">
<tr><td class="preheader">View this email in your browser</td></tr><tr><td><h1>{title}</h1></td></tr>{tds}
<tr><td class="footerContent">You are receiving this because you signed up. Unsubscribe from this list. Update your preferences.</td></tr></table></td></tr></table></center></body></html>"""
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], ["View this email in your browser", "Unsubscribe from this list"])


newsletter_archive("email-newsletter-archive")


def personal_static(name):
    title = "Why I walk to work"
    body = [marker(name, 1)] + paras(23, 4) + [marker(name, 2)]
    html = page(f"{title} · Ana Lopes", og(title, "Ana Lopes", "Ana Lopes", "2022-06-18"),
                f'<div class="container"><header><a class="site-title">Ana Lopes</a><nav><a>Posts</a><a>Projects</a><a>About</a></nav></header><main><h1 class="post-title">{title}</h1><time datetime="2022-06-18">June 18, 2022</time><div class="post-content">{p_tags(body)}</div><div class="post-tags"><a>#walking</a><a>#life</a></div></main><footer>© 2022 Ana Lopes · Built with Hugo</footer></div>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], ["Built with Hugo", "Projects"], author="Ana Lopes", date_year=2022)


personal_static("hugo-personal-blog")


def reddit_like(name):
    title = "I rebuilt my grandfather's workbench"
    post = f"{marker(name, 1)} {PARAGRAPHS[21]} {PARAGRAPHS[5]}"
    html = page(f"{title} : r/woodworking", og(title, "Threadit"),
                f"""<div id="SHORTCUT_FOCUSABLE_DIV"><header><a>Threadit</a><input placeholder="Search"><a>Log In</a></header><div class="community-sidebar"><h2>About Community</h2><p>A place for woodworkers. 2.1m members.</p></div>
<shreddit-post><h1 slot="title">{title}</h1><div slot="text-body"><div class="md"><p>{post}</p><p>{marker(name, 2)} {PARAGRAPHS[0]}</p></div></div></shreddit-post>
<div class="comments-page"><p>{CLUTTER['comments']}</p><div class="comment"><p>Beautiful work, what finish did you use?</p></div></div></div>""")
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], ["About Community", CLUTTER["comments"], "what finish did you use"], site="Threadit")


reddit_like("community-post")


def table_heavy(name):
    title = "Ferry fares for 2026"
    rows = "".join(f"<tr><td>Route {i}</td><td>{2 + i}.50</td><td>{4 + i}.00</td><td>{i * 10} min</td><td>Daily</td></tr>" for i in range(1, 13))
    html = page(title, og(title, "Harbour Authority"),
                f'<nav class="topnav">{CLUTTER["nav"]}</nav><main><article><h1>{title}</h1><p>{marker(name, 1)} Fares change on the first of January and apply to every route the authority runs, including the late summer sailings.</p><table class="fares"><caption>Fares by route</caption><thead><tr><th>Route</th><th>Single</th><th>Return</th><th>Time</th><th>Days</th></tr></thead><tbody>{rows}</tbody></table><p>{marker(name, 2)} Children under five travel free on every route, and season tickets are available at the quay office.</p></article></main>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "Route 12", "Fares by route"], [CLUTTER["nav"]], table=True, site="Harbour Authority")


table_heavy("data-table-fares")


def nested_quotes(name):
    title = "What the letters say"
    body = paras(24, 3)
    html = page(title, og(title, "Archive Stories"),
                f'<div class="page"><div class="menu-bar">{CLUTTER["nav"]}</div><article class="story-content"><h1>{title}</h1><p>{marker(name, 1)} {body[0]}</p><blockquote><p>Dear Clara, the tram finally runs, and it is every bit as loud as Father warned. We rode it twice before lunch.</p><blockquote><p>He says it will never pay for itself.</p></blockquote></blockquote><p>{body[1]}</p><p>{body[2]}</p><p>{marker(name, 2)}</p></article></div>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "Dear Clara, the tram finally runs", "never pay for itself"], [CLUTTER["nav"]], quote=True, site="Archive Stories")


nested_quotes("nested-blockquotes")


def code_tutorial(name):
    title = "Parsing CSV without a library"
    html = page(title, og(title, "Byte Sized", "Kofi Mensah", "2025-07-07"),
                f"""<div class="site-wrapper"><header class="site-nav"><nav>{CLUTTER['nav']}</nav></header><main class="post"><h1>{title}</h1><span class="post-author">Kofi Mensah</span>
<div class="post-body"><p>{marker(name, 1)} {PARAGRAPHS[7]}</p><p>Start with the simplest possible reader, one that splits on commas, and then add quoting once the tests show you why you need it.</p>
<pre class="highlight"><code class="language-python">def read_rows(text):
    rows = []
    for line in text.splitlines():
        rows.append(line.split(","))
    return rows</code></pre>
<p>That version breaks as soon as a field contains a comma, so the next step is a small state machine that knows whether it is inside quotes.</p>
<pre><code>state = OUTSIDE
for ch in text:
    if ch == '"':
        state = INSIDE if state == OUTSIDE else OUTSIDE</code></pre>
<p>Inline code such as <code>split(",")</code> stays inline. {marker(name, 2)}</p></div><div class="newsletter-cta">{CLUTTER['newsletter']}</div></main></div>""")
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "def read_rows(text):", "state = INSIDE if state == OUTSIDE else OUTSIDE"],
            [CLUTTER["newsletter"], CLUTTER["nav"]], code=True, author="Kofi Mensah", site="Byte Sized", date_year=2025)


code_tutorial("code-tutorial")


def photo_essay(name):
    title = "Mountain huts in winter"
    figs = "".join(f'<figure class="photo"><img src="https://photos.example.com/huts/{i}.jpg" width="2000" height="1333" alt="Hut {i}"><figcaption>Hut number {i} in deep snow.</figcaption></figure>' for i in range(6))
    html = page(title, og(title, "Wide Angle"),
                f'<nav class="global-nav">{CLUTTER["nav"]}</nav><main><article class="photo-essay"><h1>{title}</h1><p>{marker(name, 1)} {PARAGRAPHS[22]}</p>{figs}<p>{marker(name, 2)}</p></article></main>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], [CLUTTER["nav"]], images=6, site="Wide Angle")


photo_essay("photo-essay")


def section_headings(name):
    title = "A field guide to train timetables"
    blocks = ""
    for i, t in enumerate(paras(3, 6)):
        blocks += f"<h2>Part {i + 1}</h2><p>{t}</p>"
    html = page(title, og(title, "Rail Notes", "Esme Ward"),
                f'<div class="page-wrap"><div class="header-bar">{CLUTTER["nav"]}</div><div class="main-column"><div class="post-entry"><h1>{title}</h1><p>{marker(name, 1)}</p>{blocks}<p>{marker(name, 2)}</p></div></div><div class="right-rail"><div class="widget">{CLUTTER["trending"]}</div></div></div>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "Part 4"], [CLUTTER["trending"], CLUTTER["nav"]], author="Esme Ward", site="Rail Notes")


section_headings("headings-sections")


def hidden_elements(name):
    title = "The quiet work of archivists"
    body = [marker(name, 1)] + paras(5, 4) + [marker(name, 2)]
    html = page(title, og(title, "Records Review"),
                f'<main><article><h1>{title}</h1>{p_tags(body[:3])}<div style="display: none">Hidden promotional text that should not appear.</div><div hidden>Another hidden block for screen sizes.</div><div aria-hidden="true" class="icon">★</div>{p_tags(body[3:])}</article><div class="modal-overlay popup"><p>{CLUTTER["newsletter"]}</p></div></main>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], ["Hidden promotional text", "Another hidden block", CLUTTER["newsletter"]], site="Records Review")


hidden_elements("hidden-elements")


def itemprop_body(name):
    title = "Learning a language at forty"
    body = [marker(name, 1)] + paras(8, 5) + [marker(name, 2)]
    html = page(title, og(title, "Midlife Magazine", "Carmen Diaz"),
                site_header() + f'<div class="grid"><div class="col-8"><div itemprop="articleBody" class="c-entry">{p_tags(body)}</div></div><div class="col-4"><div class="most-popular"><h3>Most popular</h3><ol><li><a>{CLUTTER["trending"]}</a></li></ol></div></div></div>' + site_footer())
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], [CLUTTER["trending"], "Most popular", CLUTTER["nav"]], site="Midlife Magazine")


itemprop_body("itemprop-article-body")


def multi_page(name):
    title = "The ferry that never sank (page 1 of 3)"
    body = [marker(name, 1)] + paras(9, 5) + [marker(name, 2)]
    html = page(title, og(title, "History Today Weekly"),
                f'<div id="container"><div id="navigation">{CLUTTER["nav"]}</div><div id="article"><h1>{title}</h1>{p_tags(body)}<div class="pagination"><a href="?page=2">Next page</a> <a href="?page=3">3</a></div></div></div>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], [CLUTTER["nav"]], site="History Today Weekly")


multi_page("multi-page-first")


def text_with_links(name):
    title = "A reading list for slow evenings"
    items = [f'{t} See <a href="https://books.example.com/{i}">this book</a> for more.' for i, t in enumerate(paras(14, 5))]
    html = page(title, og(title, "Shelf Life"),
                f'<div class="site"><div class="topnav">{"".join(f"<a href=/{i}>Link {i}</a>" for i in range(15))}</div><article class="entry"><h1>{title}</h1><p>{marker(name, 1)}</p>{p_tags(items)}<p>{marker(name, 2)}</p></article></div>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "this book"], ["Link 11"], site="Shelf Life")


text_with_links("article-with-links")


def latin1_page(name):
    title = "Café notes from the old quarter"
    body = [marker(name, 1), "The café on the corner serves crêpes, brioche and a très bon café au lait, and the owner remembers every regular's order.", PARAGRAPHS[13], PARAGRAPHS[1], marker(name, 2)]
    html = f'<html><head><meta charset="windows-1252"><title>{title}</title></head><body><div id="nav">Accueil · Archives</div><div class="content"><h1>{title}</h1>{p_tags(body)}</div></body></html>'
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "très bon café au lait"], ["Accueil"])
    FIXTURES[-1]["encoding"] = "cp1252"


latin1_page("windows-1252-encoding")


def cookie_wall_article(name):
    title = "What the river carries"
    body = [marker(name, 1)] + paras(15, 5) + [marker(name, 2)]
    html = page(title, og(title, "Valley Post"),
                f'<div id="onetrust-consent-sdk"><div id="onetrust-banner-sdk" class="otFlat"><p>{CLUTTER["cookie"]}</p><button>Accept</button><button>Settings</button></div></div><div class="gdpr-overlay"></div><main><article><h1>{title}</h1>{p_tags(body)}</article></main>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2)], [CLUTTER["cookie"]], site="Valley Post")


cookie_wall_article("cookie-consent-overlay")


def podcast(name):
    title = "Episode 12: The keeper of the timetables"
    html = page(title, og(title, "Slow Signals Podcast"),
                f"""<header><nav>{CLUTTER['nav']}</nav></header><main><article class="episode"><h1>{title}</h1><div class="player"><audio controls src="https://cdn.example.com/ep12.mp3"></audio><a class="subscribe-buttons">Apple Podcasts Spotify RSS</a></div>
<div class="show-notes"><h2>Show notes</h2><p>{marker(name, 1)} {PARAGRAPHS[12]}</p><ul><li>00:00 Welcome and introductions to the guest and the topic</li><li>04:30 How a timetable is built from the ground up</li><li>22:10 Why minutes matter more than hours</li></ul><p>{marker(name, 2)} {PARAGRAPHS[16]}</p></div></article></main>""")
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "How a timetable is built"], [CLUTTER["nav"], "Apple Podcasts Spotify RSS"], site="Slow Signals Podcast")


podcast("podcast-show-notes")


def figure_captions(name):
    title = "Seeds that wait for rain"
    body = [marker(name, 1)] + paras(10, 4) + [marker(name, 2)]
    html = page(title, og(title, "Dry Garden"),
                f'<div class="page"><div class="sidebar-left">{CLUTTER["trending"]}</div><div class="article-container"><h1>{title}</h1>{p_tags(body[:2])}<figure class="wp-block-image size-large"><img src="/wp-content/uploads/seed.jpg" alt="Seeds" width="1024" height="683" srcset="/wp-content/uploads/seed.jpg 1024w, /wp-content/uploads/seed-300x200.jpg 300w"><figcaption class="wp-element-caption">Seeds in dry soil, before the first rain.</figcaption></figure>{p_tags(body[2:])}</div></div>')
    fixture(name, html, title, [marker(name, 1), marker(name, 2), "Seeds in dry soil, before the first rain."], [CLUTTER["trending"]], images=1, site="Dry Garden")


figure_captions("figure-with-caption")


def main():
    os.makedirs(PAGES, exist_ok=True)
    for name in os.listdir(PAGES):
        os.remove(os.path.join(PAGES, name))
    expectations = []
    for item in FIXTURES:
        html = item.pop("html")
        encoding = item.pop("encoding", "utf-8")
        with open(os.path.join(PAGES, item["name"] + ".html"), "wb") as handle:
            handle.write(html.encode(encoding, "replace"))
        expectations.append(item)
    with open(os.path.join(HERE, "expectations.json"), "w", encoding="utf-8") as handle:
        json.dump(expectations, handle, ensure_ascii=False, indent=1)
    print(f"Wrote {len(expectations)} fixtures")
    write_pocket_export(expectations)


def write_pocket_export(expectations):
    """A Pocket export (the CSV Pocket sent when it closed) with 2,000 rows: 1,850 different links to the
    fixture pages on a local test server (script/fixture-server.py) and 150 duplicates of earlier rows with
    tracking parameters, a "www." host or other tags, which the import must merge."""
    import csv
    import io
    names = [e["name"] for e in expectations]
    tags = ["reading", "work", "recipes", "travel", "history", "code", ""]
    out = io.StringIO()
    writer = csv.writer(out, lineterminator="\n")
    writer.writerow(["title", "url", "time_added", "cursor", "tags", "status"])
    base = 1_700_000_000
    for n in range(1850):
        name = names[n % len(names)]
        url = f"http://127.0.0.1:8765/pages/{name}.html?item={n}"
        status = "archive" if n % 4 == 0 else "unread"
        writer.writerow([f"Saved page {n}", url, base + n * 3600, "", tags[n % len(tags)], status])
    for n in range(150):
        original = n * 11
        name = names[original % len(names)]
        url = f"http://127.0.0.1:8765/pages/{name}.html?item={original}&utm_source=pocket_saves&utm_medium=web"
        writer.writerow([f"Saved page {original}", url, base + original * 3600 + 60, "", "duplicate|merged", "unread"])
    with open(os.path.join(HERE, "pocket-export-2000.csv"), "w", encoding="utf-8") as handle:
        handle.write(out.getvalue())


if __name__ == "__main__":
    main()
