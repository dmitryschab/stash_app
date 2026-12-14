"""Stash /v1 haul offers — where a pick can actually be bought, priced for the buyer's country.

  POST /v1/haul/offers  {name, kind, country} -> {offers: [...], checkedAt, cached}
  Dead shop links are dropped before caching; one survivor may carry imageURL,
  the shop page's og:image, which becomes the pick's catalog photo.
  POST /v1/haul/photo   {name, kind, link} -> {imageURL, cached}
  The same catalog photo without the prices: a keyless web search, then og:image.

Its own module and its own router, mounted in app.py, like embeddings_api before it.

The Haul shelf knows what a save is selling but not where to buy it; its answer used to be a
store search URL, which is a question, not an answer. This route runs a plain web search, reads
the price each shop states on its own product page, and turns that into at most three offers the
buyer can actually order:

  slot 1  the country's own Amazon storefront, whenever it stocks the item — pinned even when
          a rival is cheaper, because one trusted checkout beats ten unknown ones;
  slot 1  (when Amazon doesn't) the maker's own store;
  the rest cheapest first, one offer per shop.

An offer must point at a concrete product page — on Amazon that means /dp/ or /gp/product/ —
because a search-results link is exactly the non-answer this route exists to replace. A foreign
Amazon storefront is not the pin: amazon.com does not ship to a Latvian buyer the way amazon.de
does, so it competes on price like anybody else.

Money: a lookup costs nothing — no model, no key, no fee. It used to be a web-searching model
at about $0.007 a lookup, which was most of what a heavy account cost; the model was withdrawn
and the search engine plus the shops' own structured data answer the same question for free. No
quota moves either. What bounds the route is a per-user per-UTC-day cap (the deep-pass pattern)
and a day-long answer cache shared across users, keyed on the product + country, so one lookup
serves everyone who saved the same viral thing.

shortcut: no Amazon listing is found on this path — its search page turns the box away or
answers with accessories — so the pin below only fires if a search result is itself a priced
Amazon page. A product API with an Amazon Associates account behind it is the upgrade.
"""
import hashlib
import json
import logging
import os
import re
import threading
import time
import unicodedata
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from html import unescape
from urllib.parse import parse_qs, unquote, urlparse

import requests
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, field_validator

from cloud_import_store import (
    QUOTA_CAS_ATTEMPTS,
    DynamoImportStore,
    _dynamo_value,
    _is_conditional_failure,
)
from stash_auth import entitled_store

log = logging.getLogger("stash-webhook")

router = APIRouter(prefix="/v1")

# Measured 2026-12-14 from the box on sixteen real picks: twelve came back with at least one shop
# priced in the buyer's currency, in about seven seconds, for nothing. Two searches, eight
# results each: the buyer's own region, and for a euro buyer Germany's shops as well.
SEARCH_RESULTS = 8
# DuckDuckGo answers a burst from one address with a 202 challenge page (seen after ~28 searches
# in a few minutes). One search at a time, spaced out, and a pause after a refusal keep a
# library sweep from locking the box out for everyone.
SEARCH_GAP = 1.0
SEARCH_COOLDOWN = 120.0
_search_lock = threading.Lock()
_search_clock = {"next": 0.0, "refused_until": 0.0}

MAX_OFFERS = 3
CACHE_HOURS = 24
# A catalog photo outlives a price: shops reshoot a product about never. A month also keeps the
# photo route free even while an answer sits behind a shop that has started refusing bots.
PHOTO_CACHE_HOURS = 24 * 30
# Sized for the app's library sweep, not a shopping session: at ~5 s a lookup and eight abreast
# a hundred ran out in a minute and left the rest of a library linkless until midnight. A lookup
# is free now; the cap is what stops one account using up the search engine's patience.
OFFER_DAILY_CAP = 500

# Mirror of Shop.amazonHost in TikTokBrainKit/Core/Types.swift, fallback included: there is no
# worldwide Amazon, and a European buyer's nearest storefront that ships across the EU is .de.
_AMAZON_TLDS = {
    "US": "com", "CA": "ca", "MX": "com.mx", "BR": "com.br",
    "GB": "co.uk", "IE": "co.uk", "FR": "fr", "ES": "es", "IT": "it",
    "NL": "nl", "BE": "com.be", "SE": "se", "PL": "pl", "TR": "com.tr",
    "JP": "co.jp", "AU": "com.au", "IN": "in", "SG": "sg", "AE": "ae",
}


def amazon_host(country: str) -> str:
    return "www.amazon." + _AMAZON_TLDS.get(country, "de")


def _daily_cap() -> int:
    """Read per call, not at import — same reason as api_v1._daily_cap."""
    return int(os.environ.get("OFFER_DAILY_CAP") or OFFER_DAILY_CAP)


# shortcut: the currencies of the storefront countries above; every other buyer is priced in
# euros. Add a row when a buyer from another currency shows up.
_CURRENCIES = {
    "US": "USD", "CA": "CAD", "MX": "MXN", "BR": "BRL", "GB": "GBP", "SE": "SEK", "PL": "PLN",
    "TR": "TRY", "JP": "JPY", "AU": "AUD", "IN": "INR", "SG": "SGD", "AE": "AED",
}
# DuckDuckGo's region codes where they are not simply cc-cc ("lv-lv", "de-de"). A code it does
# not know is ignored, which costs the search its local lean and nothing else.
_SEARCH_REGIONS = {
    "US": "us-en", "GB": "uk-en", "CA": "ca-en", "AU": "au-en", "IE": "ie-en", "IN": "in-en",
    "SG": "sg-en", "SE": "se-sv", "BR": "br-pt", "MX": "mx-es", "BE": "be-nl", "AT": "at-de",
    "CH": "ch-de", "DK": "dk-da", "EE": "ee-et", "CZ": "cz-cs", "GR": "gr-el", "AE": "xa-en",
}
_PRICE_SIGNS = {"EUR": "€", "USD": "$", "GBP": "£"}


def _search(name: str, kind: str, country: str) -> list[dict]:
    """Shops whose own page names this product and states a price in the buyer's currency.

    Raises when the search engine refuses, so the route answers 502 and caches nothing.
    """
    currency = _CURRENCIES.get(country, "EUR")
    region = _SEARCH_REGIONS.get(country, f"{country}-{country}".lower())
    # A euro buyer also gets Germany's shops, which sell across the EU: amazon_host's reasoning.
    regions = [region] + (["de-de"] if currency == "EUR" and region != "de-de" else [])
    query = " ".join(part for part in (name, kind) if part)
    urls: list[str] = []
    for each in regions:
        for url in _web_search(query, each)[:SEARCH_RESULTS]:
            host = (urlparse(url).hostname or "").lower()
            if url not in urls and not any(skip in host for skip in _NOT_A_CATALOG):
                urls.append(url)
    if not urls:
        return []
    with ThreadPoolExecutor(max_workers=len(urls)) as pool:
        pages = list(pool.map(_page, urls))

    brand = (_words(name) or [""])[0]
    sign = _PRICE_SIGNS.get(currency)
    offers = []
    for url, (status, html) in zip(urls, pages):
        # The title check is what keeps a shop selling something else under the same words out.
        if status != 200 or not page_is_about(name, html):
            continue
        found = page_price(html)
        if not found or found[1] != currency:
            continue  # a US store's dollar price is not an offer to a buyer in Riga
        amount = found[0]
        host = _bare_host(url)
        offers.append({
            "merchant": _site_name(html) or host,
            "url": url,
            "price": f"{sign}{amount:.2f}" if sign else f"{amount:.2f} {currency}",
            "amount": amount,
            "currency": currency,
            # The maker's own store carries the maker's name in its address.
            "isBrandSite": len(brand) > 2 and brand in re.sub(r"[^a-z0-9]", "", host),
        })
    return offers


_JSON_LD = re.compile(
    r"""<script[^>]+type\s*=\s*["']application/ld\+json["'][^>]*>(.*?)</script>""", re.S | re.I)
_META_KEY = re.compile(r"""\b(?:property|name|itemprop)\s*=\s*["']([^"']+)["']""", re.I)
_OG_SITE = re.compile(r"""\b(?:property|name)\s*=\s*["']og:site_name["']""", re.I)


def _amount(value) -> float:
    """A shop's stated price as a number, or 0: "834,00" and " 1039.00 " are both prices."""
    text = re.sub(r"\s", "", str(value))
    if "," in text and "." not in text:
        text = text.replace(",", ".")
    try:
        return float(text)
    except ValueError:
        return 0.0


def _nodes(node):
    """Every object in a JSON-LD document, however deeply a shop nests its offer."""
    if isinstance(node, dict):
        yield node
        for value in node.values():
            yield from _nodes(value)
    elif isinstance(node, list):
        for value in node:
            yield from _nodes(value)


def page_price(html: str) -> tuple[float, str] | None:
    """(amount, ISO currency) as the shop's own structured data states it, or None.

    Never read off the visible page: a number near a currency sign is as often the crossed-out
    price, the monthly instalment or the shipping fee.
    """
    for block in _JSON_LD.findall(html):
        try:
            document = json.loads(block)
        except ValueError:
            continue
        for node in _nodes(document):
            kinds = node.get("@type")
            kinds = kinds if isinstance(kinds, list) else [kinds]
            if "Offer" not in kinds and "AggregateOffer" not in kinds:
                continue
            spec = node.get("priceSpecification")
            spec = spec[0] if isinstance(spec, list) and spec else spec
            spec = spec if isinstance(spec, dict) else {}
            amount = _amount(node.get("price") or node.get("lowPrice") or spec.get("price") or 0)
            currency = str(node.get("priceCurrency") or spec.get("priceCurrency") or "").upper()
            if amount > 0 and currency:
                return amount, currency

    meta: dict[str, str] = {}
    for tag in _META_TAG.findall(html):
        key, content = _META_KEY.search(tag), _CONTENT.search(tag)
        if key and content:
            meta.setdefault(key.group(1).lower(), content.group(1) or content.group(2) or "")
    for amount_key, currency_key in (("product:price:amount", "product:price:currency"),
                                     ("og:price:amount", "og:price:currency"),
                                     ("price", "pricecurrency")):
        amount = _amount(meta.get(amount_key, 0))
        currency = meta.get(currency_key, "").strip().upper()
        # Measured: Herman Miller's EU store writes itemprop price in cents (" 94600 " for a
        # €946 chair), and Thomann writes whole euros ("411"). Nothing tells the two apart, so
        # a five-figure whole number from this one tag is refused rather than shown.
        if amount_key == "price" and amount >= 10000 and amount.is_integer():
            continue
        if amount > 0 and currency:
            return amount, currency
    return None


def _site_name(html: str) -> str:
    """What the shop calls itself (og:site_name), or "" — the caller falls back on the host."""
    for tag in _META_TAG.findall(html):
        if _OG_SITE.search(tag) and (match := _CONTENT.search(tag)):
            return unescape(match.group(1) or match.group(2) or "").strip()
    return ""


def _clean(raw: dict) -> dict | None:
    """One validated offer, or None. A missing price is a dropped offer, not a guessed one —
    the same rule BuyPick.price lives by, one step downstream."""
    if not isinstance(raw, dict):
        return None
    merchant = str(raw.get("merchant") or "").strip()
    url = str(raw.get("url") or "").strip()
    price = str(raw.get("price") or "").strip()
    try:
        amount = float(raw.get("amount") or 0)
    except (TypeError, ValueError):
        return None
    parsed = urlparse(url)
    if not merchant or not price or amount <= 0:
        return None
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        return None
    return {
        "merchant": merchant,
        "url": url,
        "price": price,
        "amount": amount,
        "currency": str(raw.get("currency") or "").strip().upper(),
        "isBrandSite": bool(raw.get("isBrandSite")),
    }


def _bare_host(url: str) -> str:
    host = (urlparse(url).hostname or "").lower()
    return host[4:] if host.startswith("www.") else host


def rank_offers(raw_offers: list[dict], storefront: str) -> list[dict]:
    """Up to MAX_OFFERS, in the order the buyer asked for: the country's Amazon pinned first
    whenever it has the item, the brand's own store when it doesn't, the rest cheapest-first,
    one offer per shop."""
    storefront_host = storefront[4:] if storefront.startswith("www.") else storefront
    kept: dict[str, dict] = {}
    for raw in raw_offers:
        offer = _clean(raw)
        if offer is None:
            continue
        host = _bare_host(offer["url"])
        path = urlparse(offer["url"]).path or ""
        if host.startswith("amazon.") or ".amazon." in f".{host}":
            # A search URL is the non-answer this route replaces; on Amazon it is detectable.
            if "/dp/" not in path and "/gp/product/" not in path:
                continue
            kind = "amazon" if host == storefront_host else "other"
        else:
            kind = "brand" if offer["isBrandSite"] else "other"
        entry = {"merchant": offer["merchant"], "url": offer["url"], "price": offer["price"],
                 "amount": offer["amount"], "currency": offer["currency"], "kind": kind}
        if host not in kept or entry["amount"] < kept[host]["amount"]:
            kept[host] = entry

    offers = sorted(kept.values(), key=lambda entry: entry["amount"])
    pinned = next((entry for entry in offers if entry["kind"] == "amazon"), None) \
        or next((entry for entry in offers if entry["kind"] == "brand"), None)
    if pinned:
        offers = [pinned] + [entry for entry in offers if entry is not pinned]
    return offers[:MAX_OFFERS]


# ---------------------------------------------------------------- picture

# Every non-Amazon offer's page is fetched once: it proves the link is real and it carries the
# product photo in its og:image tag. Amazon is skipped because it answers a bot with a captcha
# page, so a fetch would prove nothing about the listing.
PAGE_TIMEOUT = 10
# Only these prove the page is not there. A 403 is a bot check, which Aesop answers with; a 5xx
# is the shop having a bad minute; a transport error proves nothing at all. None of those are
# grounds to throw away what may be a real shop.
_PAGE_GONE = {404, 410}
_PAGE_HEADERS = {"User-Agent": (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
    "(KHTML, like Gecko) Version/17.4 Safari/605.1.15")}
_META_TAG = re.compile(r"<meta\b[^>]*>", re.I)
_OG_IMAGE = re.compile(r"""\b(?:property|name)\s*=\s*["']og:image["']""", re.I)
_CONTENT = re.compile(r"""\bcontent\s*=\s*(?:"([^"]*)"|'([^']*)')""", re.I)


def _fetch_page(url: str) -> tuple[int, str]:
    """(status, first megabyte of the body). og:image lives in <head>, but the price does not:
    measured on live shops, the structured data that states it sits up to 720 KB in. Raises only
    when the shop could not be reached at all."""
    response = requests.get(url, headers=_PAGE_HEADERS, timeout=PAGE_TIMEOUT, stream=True)
    if response.status_code != 200:
        response.close()
        return response.status_code, ""
    return 200, response.raw.read(1_000_000, decode_content=True).decode("utf-8", "replace")


def _page(url: str) -> tuple[int | None, str]:
    """_fetch_page with an unreachable shop reported as (None, "") instead of raised."""
    try:
        return _fetch_page(url)
    except Exception as error:
        log.info("product page unread (%s): %s", url, error)
        return None, ""


# Measured on live shops: logitech.com serves "logitech-global-og-image.png" — the company
# logo on a green card — as the og:image of every page it has. A brand card under a product
# name is a wrong picture, which is worse than the video's own frame, so these never pass.
_GENERIC_IMAGE = ("og-image", "og_image", "ogimage", "logo", "social", "share",
                  "default", "placeholder", "banner")
_JSON_LD_IMAGE = re.compile(r'"image"\s*:\s*(?:\[\s*)?"(https?://[^"]+)"', re.I)


def og_image(html: str) -> str | None:
    """The page's og:image when it is an absolute http(s) URL and shows a product, else None."""
    for tag in _META_TAG.findall(html):
        if not _OG_IMAGE.search(tag):
            continue
        match = _CONTENT.search(tag)
        if not match:
            continue
        url = unescape(match.group(1) or match.group(2) or "").strip()
        if _shows_a_product(url):
            return url
        log.info("skipping generic og:image %s", url)
    # Shops that hand every page the same brand card still describe the product properly in
    # their schema.org block, and its "image" is the catalog shot.
    for url in _JSON_LD_IMAGE.findall(html):
        if _shows_a_product(url):
            return url
    return None


def _shows_a_product(url: str) -> bool:
    if urlparse(url).scheme not in ("http", "https"):
        return False
    file = urlparse(url).path.rsplit("/", 1)[-1].lower()
    return not any(word in file for word in _GENERIC_IMAGE)


DDG_URL = "https://html.duckduckgo.com/html/"
# The shops whose page is a bot check, a feed or a marketplace listing of somebody's used one:
# none of them hands back the catalog photo the product's own seller publishes.
_NOT_A_CATALOG = ("amazon.", "tiktok.com", "instagram.", "facebook.", "youtube.", "pinterest.",
                  "ebay.", "aliexpress.", "reddit.com", "wikipedia.org")
_DDG_LINK = re.compile(r'<a[^>]+class="result__a"[^>]+href="([^"]+)"', re.I)
# The page has to be the thing's own listing. Measured live: without this, "Logitech MX Master
# 3S" settled on hub.sync.logitech.com and its "Welcome to Logitech Hub" banner — a wrong
# picture, which the frame from the video beats.
_PRODUCT_PATH = ("/product/", "/products/", "/p/", "/dp/", "/shop/", "/item/")


def _web_search(query: str, region: str = "") -> list[str]:
    """One DuckDuckGo search as the pages it found, best first. Raises when it is refused.

    The HTML endpoint, because it needs no key and no account. A form post, not a GET: measured
    from the box, the same query is answered as a post and challenged (202) as a GET.
    """
    with _search_lock:
        now = time.monotonic()
        if now < _search_clock["refused_until"]:
            raise RuntimeError("search cooling down")
        if (wait := _search_clock["next"] - now) > 0:
            time.sleep(wait)
        _search_clock["next"] = time.monotonic() + SEARCH_GAP
        response = requests.post(DDG_URL, data={"q": query, **({"kl": region} if region else {})},
                                 headers=_PAGE_HEADERS, timeout=PAGE_TIMEOUT)
        if response.status_code != 200:
            _search_clock["refused_until"] = time.monotonic() + SEARCH_COOLDOWN
            raise RuntimeError(f"search {response.status_code}")

    links: list[str] = []
    for href in _DDG_LINK.findall(response.text):
        url = unescape(href)
        # DDG wraps results as /l/?uddg=<encoded>; older layouts link straight out.
        if "uddg=" in url:
            url = unquote(parse_qs(urlparse(url).query).get("uddg", [""])[0])
        if url.startswith("//"):
            url = "https:" + url
        if urlparse(url).scheme in ("http", "https") and urlparse(url).hostname and url not in links:
            links.append(url)
    return links


def shop_pages(name: str, kind: str, limit: int = 3) -> list[str]:
    """The first few product pages a plain web search finds for the pick, best first.

    A blocked or changed search page yields no links, which costs the pick its photo and
    nothing else.
    """
    query = " ".join(part for part in (name, kind) if part)
    try:
        links = _web_search(query)
    except Exception as error:
        log.info("photo search unread (%s): %s", query, error)
        return []

    pages: list[str] = []
    for url in links:
        host = (urlparse(url).hostname or "").lower()
        if any(skip in host for skip in _NOT_A_CATALOG):
            continue
        if not any(part in urlparse(url).path.lower() for part in _PRODUCT_PATH):
            continue  # a review, a hub, a category: pages that picture something else
        pages.append(url)
        if len(pages) == limit:
            break
    return pages


def product_photo(name: str, kind: str = "", link: str | None = None) -> str | None:
    """The product's own catalog photo, from the first page that publishes one.

    The video's own link leads when it has one — a creator linking the product links the seller
    — and a web search supplies the rest. Same og:image reader the offers path uses, so a pick
    gets the same picture whether its prices answered or not.
    """
    if link:
        status, html = _page(link)
        if status == 200 and (image := og_image(html)):
            return image  # a linked seller answers before any search is run
    for url in shop_pages(name, kind):
        if url == link:
            continue
        status, html = _page(url)
        if status != 200 or not page_is_about(name, html):
            continue
        if image := og_image(html):
            return image
    return None


_TITLE = re.compile(r"<title[^>]*>(.*?)</title>", re.I | re.S)
_OG_TITLE = re.compile(r"""\b(?:property|name)\s*=\s*["']og:title["']""", re.I)
# PickFrames.matchFloor, replayed: a page has to carry three quarters of the pick's words
# before its picture may claim to be the pick. Measured live, this is what separates
# keychron.com's K3 listing from a lamp shop that merely sells something called Umbra.
NAME_MATCH_FLOOR = 0.75


def page_is_about(name: str, html: str) -> bool:
    """Does this page's own title name the product the pick names?

    The search will answer something for any words at all: "Umbra desk lamp" found a Czech shop
    selling a different brand's Umbra table lamp, and its photo would have sat on the pick page
    as if it were the thing. A wrong picture is worse than the video's own frame.
    """
    wanted = _words(name)
    if not wanted:
        return False
    titles = [unescape(match) for match in _TITLE.findall(html)]
    for tag in _META_TAG.findall(html):
        if _OG_TITLE.search(tag) and (match := _CONTENT.search(tag)):
            titles.append(unescape(match.group(1) or match.group(2) or ""))
    for title in titles:
        present = set(_words(title))
        if sum(word in present for word in wanted) / len(wanted) >= NAME_MATCH_FLOOR:
            return True
    return False


def _words(text: str) -> list[str]:
    """Lowercased alphanumeric runs, accents folded — "SKÅDIS" and "skadis" are one word."""
    folded = unicodedata.normalize("NFKD", text.lower())
    stripped = "".join(char for char in folded if not unicodedata.combining(char))
    return [word for word in re.split(r"[^a-z0-9]+", stripped) if word]


def verify_offers(offers: list[dict]) -> list[dict]:
    """Drop offers whose product page is definitively gone, and put "imageURL" on the first
    survivor whose page shows a product photo.

    A dead link is worse than no link on a card whose whole job is telling someone where to
    buy. Every shop is checked at once rather than in turn, because the search ahead of this
    already spends part of the app's timeout budget.
    shortcut: the search has just read these same pages, so each survivor is fetched twice;
    hand the bodies through if the second read ever shows up in the lookup time.
    """
    if not offers:
        return offers
    urls = [entry["url"] for entry in offers]
    with ThreadPoolExecutor(max_workers=len(urls)) as pool:
        pages = dict(zip(urls, pool.map(_page, urls)))

    kept = []
    for entry in offers:
        status = pages.get(entry["url"], (None, ""))[0]
        if status in _PAGE_GONE:
            log.info("dropping dead offer %s (%s)", entry["url"], status)
            continue
        kept.append(entry)

    # Brand site first for the photo, but a dead or pictureless one must not stop a live shop
    # further down the list from supplying it.
    # Amazon's page is checked for existence only; its photo was never the one this card used.
    for entry in sorted((e for e in kept if e["kind"] != "amazon"), key=lambda e: e["kind"] != "brand"):
        status, html = pages.get(entry["url"], (None, ""))
        if status == 200 and (image := og_image(html)):
            entry["imageURL"] = image
            break
    return kept


# ---------------------------------------------------------------- cache + cap

def _cache_key(country: str, name: str) -> dict[str, str]:
    """Global, not per-user: a price is a fact about a shop, and one lookup should serve every
    account that saved the same viral thing. Hashed so a product name never becomes a key."""
    slug = " ".join(name.lower().split())
    digest = hashlib.sha256(f"{country}|{slug}".encode()).hexdigest()[:24]
    return {"PK": f"OFFERS#{digest}", "SK": "OFFERS"}


def _photo_key(name: str) -> dict[str, str]:
    """No country in the key: a shop's catalog photo of a product is the same picture in every
    country, so one lookup serves every buyer who saved it."""
    slug = " ".join(name.lower().split())
    digest = hashlib.sha256(f"photo|{slug}".encode()).hexdigest()[:24]
    return {"PK": f"PHOTO#{digest}", "SK": "PHOTO"}


def _fresh(item: dict, hours: int = CACHE_HOURS) -> bool:
    try:
        checked = datetime.fromisoformat(item["checkedAt"])
    except (KeyError, TypeError, ValueError):
        return False
    return datetime.now(timezone.utc) - checked < timedelta(hours=hours)


def _offers_out(stored: list) -> list[dict]:
    """Dynamo hands numbers back as Decimal; the wire promises plain numbers."""
    return [{**offer, "amount": float(offer.get("amount", 0))} for offer in stored]


def _charge(store: DynamoImportStore) -> None:
    """Count one lookup against the caller's daily allowance, or 429.

    charge_deep_pass, re-played on its own counter: sharing DEEPPASS would let an evening of
    shopping starve the library backfill (and the reverse). Charged up front — the searches
    are made whether or not they find anything.
    """
    cap = _daily_cap()
    key = {"PK": store.partition, "SK": "OFFERCAP"}
    today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    for _ in range(QUOTA_CAS_ATTEMPTS):
        item = store.table.get_item(Key=key).get("Item")
        used = int(item.get("usedToday", 0)) if item and item.get("utcDay") == today else 0
        if used >= int((item or {}).get("cap", cap)):  # per-account override, as on DEEPPASS
            now = datetime.now(timezone.utc)
            midnight = (now + timedelta(days=1)).replace(hour=0, minute=0, second=0, microsecond=0)
            raise HTTPException(
                status_code=429, detail="offer lookup daily cap reached",
                headers={"Retry-After": str(max(1, int((midnight - now).total_seconds())))})
        try:
            if item is None:
                store.table.put_item(
                    Item={**key, "utcDay": today, "usedToday": 1,
                          "updatedAt": datetime.now(timezone.utc).isoformat()},
                    ConditionExpression="attribute_not_exists(PK)",
                )
            else:
                store.table.update_item(
                    Key=key,
                    UpdateExpression="SET utcDay = :today, usedToday = :used, updatedAt = :now",
                    ConditionExpression="utcDay = :prevDay AND usedToday = :prevUsed",
                    ExpressionAttributeValues={
                        ":today": today, ":used": used + 1,
                        ":now": datetime.now(timezone.utc).isoformat(),
                        ":prevDay": item.get("utcDay"),
                        ":prevUsed": int(item.get("usedToday", 0)),
                    },
                )
        except Exception as error:
            if _is_conditional_failure(error):
                continue
            raise
        return
    raise RuntimeError("offer cap contention: compare-and-set did not settle")


# ---------------------------------------------------------------- the route

class OfferRequest(BaseModel):
    name: str
    kind: str = ""
    country: str = "LV"

    @field_validator("name")
    @classmethod
    def name_must_say_something(cls, value: str) -> str:
        value = value.strip()
        if not value or len(value) > 200:
            raise ValueError("name must be 1..200 characters")
        return value

    @field_validator("country")
    @classmethod
    def country_is_a_code(cls, value: str) -> str:
        value = value.strip().upper()
        if not re.fullmatch(r"[A-Z]{2}", value):
            raise ValueError("country must be a two-letter ISO code")
        return value


@router.post("/haul/offers")
def haul_offers(body: OfferRequest, store: DynamoImportStore = Depends(entitled_store)):
    """Up to three ranked offers for one pick, or an honest empty list.

    `entitled_store` rather than `user_store`: every lookup draws on a search engine that
    rations the box, and the subscription check is what stops a stranger drawing on it.
    """
    storefront = amazon_host(body.country)
    key = _cache_key(body.country, body.name)
    cached = store.table.get_item(Key=key).get("Item")
    if cached and _fresh(cached):
        return {"offers": _offers_out(cached.get("offers") or []),
                "checkedAt": cached["checkedAt"], "cached": True}

    _charge(store)  # 429 before any search is made
    try:
        offers = rank_offers(_search(body.name, body.kind, body.country), storefront)
    except Exception as error:
        # The app shows its store-search fallback and tries again next open; a refused search
        # costs this screen its prices and nothing else. Nothing is cached — a failure must
        # not become the day's answer.
        log.warning("offer lookup failed: %s", error)
        raise HTTPException(status_code=502, detail="offers unavailable")
    offers = verify_offers(offers)

    checked_at = datetime.now(timezone.utc).isoformat()
    # An empty answer is cached too: "nobody ships this here" is a day's worth of true, and
    # re-asking on every open would spend the cap proving it.
    store.table.put_item(Item={**key, "offers": _dynamo_value(offers), "checkedAt": checked_at})
    return {"offers": offers, "checkedAt": checked_at, "cached": False}


class PhotoRequest(BaseModel):
    name: str
    kind: str = ""
    # The link the video itself gave, when it gave one. Checked before any search.
    link: str | None = None

    @field_validator("name")
    @classmethod
    def name_must_say_something(cls, value: str) -> str:
        value = value.strip()
        if not value or len(value) > 200:
            raise ValueError("name must be 1..200 characters")
        return value

    @field_validator("link")
    @classmethod
    def link_is_a_web_address(cls, value: str | None) -> str | None:
        if not value:
            return None
        return value if urlparse(value).scheme in ("http", "https") else None


@router.post("/haul/photo")
def haul_photo(body: PhotoRequest, store: DynamoImportStore = Depends(entitled_store)):
    """The pick's catalog photo — the seller's own product shot — or null.

    Deliberately not part of /haul/offers: a picture must not depend on a price search that has
    a bad day, which is the whole reason a pick was still wearing a frame of the video. No
    quota moves, because no model runs here: this is a search page and at most three HEAD-sized
    reads. A miss is cached too, so a product nobody photographs is asked about once a month.
    """
    key = _photo_key(body.name)
    cached = store.table.get_item(Key=key).get("Item")
    if cached and _fresh(cached, hours=PHOTO_CACHE_HOURS):
        return {"imageURL": cached.get("imageURL") or None, "cached": True}

    image = product_photo(body.name, body.kind, body.link)
    checked_at = datetime.now(timezone.utc).isoformat()
    store.table.put_item(Item={**key, "imageURL": image or "", "checkedAt": checked_at})
    return {"imageURL": image, "cached": False}
