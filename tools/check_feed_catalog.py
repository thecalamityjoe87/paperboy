#!/usr/bin/env python3
"""Check the feeds in data/feeds/catalog.json, the list behind Discover Feeds.

Loads each feed once, updates how many articles a week it publishes, and lists
the ones that don't load or haven't published in 90 days, to fix or remove by
hand. Run it before a release:

    python3 tools/check_feed_catalog.py
"""

import collections
import concurrent.futures
import gzip
import json
import pathlib
import threading
import time
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
from urllib.parse import urlparse

CATALOG = pathlib.Path(__file__).resolve().parent.parent / "data" / "feeds" / "catalog.json"
STALE_DAYS = 90
MAX_BYTES = 8_000_000
WORKERS = 24
# Between requests to the same site.
PAUSE_SECONDS = 0.6
HEADERS = {
    "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) feed-reader/1.0",
    "Accept": "application/rss+xml, application/atom+xml, application/xml, text/xml, */*;q=0.5",
    "Accept-Encoding": "gzip",
}

site_locks = collections.defaultdict(threading.Lock)


def site_of(url):
    return ".".join(urlparse(url).hostname.split(".")[-2:])


def local_name(element):
    return element.tag.rsplit("}", 1)[-1].lower() if isinstance(element.tag, str) else ""


def parse_date(text):
    for parse in (parsedate_to_datetime, lambda t: datetime.fromisoformat(t.replace("Z", "+00:00"))):
        try:
            date = parse(text.strip())
            return date if date.tzinfo else date.replace(tzinfo=timezone.utc)
        except (ValueError, TypeError):
            pass
    return None


def item_dates(root):
    """When each article was published, newest first."""
    dates = []
    for item in root.iter():
        if local_name(item) not in ("item", "entry"):
            continue
        texts = {local_name(child): child.text for child in item}
        found = (parse_date(texts[name]) for name in ("pubdate", "published", "date", "updated") if texts.get(name))
        date = next((d for d in found if d), None)
        if date:
            dates.append(date)
    return sorted(dates, reverse=True)


def articles_per_week(dates, now):
    # Only the newer half counts: feeds often keep a few old articles pinned. Some
    # are mostly old articles, so the last week's count is the least it can be.
    newest = dates[:max(2, (len(dates) + 1) // 2)]
    weeks = (min(dates[0], now) - newest[-1]).total_seconds() / 604800
    if len(newest) < 2:
        weeks = (now - newest[0]).total_seconds() / 604800
    last_week = sum(1 for date in dates if (now - date).days < 7)
    return round(max(len(newest) / max(weeks, 1 / 7), last_week if last_week > 1 else 0), 1)


def check(feed):
    """Returns (articles a week, None) or (None, problem)."""
    with site_locks[site_of(feed["feed"])]:
        try:
            request = urllib.request.Request(feed["feed"], headers=HEADERS)
            with urllib.request.urlopen(request, timeout=15) as response:
                body = response.read(MAX_BYTES)
                if response.headers.get("Content-Encoding") == "gzip":
                    body = gzip.decompress(body)
        except Exception as error:
            return None, str(error)
        finally:
            time.sleep(PAUSE_SECONDS)
    try:
        dates = item_dates(ET.fromstring(body.strip()))
    except ET.ParseError:
        return None, "not a feed"
    if not dates:
        return None, "no dated articles"
    now = datetime.now(timezone.utc)
    days = (now - dates[0]).days
    if days > STALE_DAYS:
        return None, f"nothing new for {days} days"
    return articles_per_week(dates, now), None


def main():
    catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
    # Spread each site's feeds out, so the workers don't all wait for the same one.
    turns = collections.Counter()
    queue = []
    for feed in catalog["feeds"]:
        site = site_of(feed["feed"])
        queue.append((turns[site], feed))
        turns[site] += 1
    feeds = [feed for _, feed in sorted(queue, key=lambda entry: entry[0])]

    problems = 0
    with concurrent.futures.ThreadPoolExecutor(WORKERS) as pool:
        for feed, (rate, problem) in zip(feeds, pool.map(check, feeds)):
            if problem:
                problems += 1
                print(f"{feed['title']}: {problem}\n    {feed['feed']}")
            else:
                feed["articles_per_week"] = rate
    CATALOG.write_text(json.dumps(catalog, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"{len(feeds)} feeds checked, {problems} with problems")


if __name__ == "__main__":
    main()
