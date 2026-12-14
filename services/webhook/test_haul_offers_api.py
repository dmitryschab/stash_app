"""The offers route: where a pick can actually be bought, ranked for the buyer's country.

The ranking is the contract. The buyer told us their priorities outright: the country's own
Amazon storefront is always slot one when it stocks the item, the maker's own store leads when
Amazon doesn't, and everything else competes on price. A search URL is never an offer — the
whole feature exists because "Search Amazon" was the disaster it replaced — so an offer must
point at a concrete product page or it is dropped.

Money-wise this is a deep-pass sibling: no quota moves, a per-user per-UTC-day cap bounds the
spend, and a day-long cache means one lookup serves every user who saved the same product.
"""

import json

import pytest
from fastapi.testclient import TestClient

import haul_offers_api
import stash_auth
from app import app
from cloud_import_models import INITIAL_LIMIT
from cloud_import_store import DynamoImportStore
from conftest import ConditionalTable


@pytest.fixture
def table():
    return ConditionalTable()


@pytest.fixture
def store(table):
    subject = DynamoImportStore(table=table, user_id="user-a")
    app.dependency_overrides[stash_auth.current_user] = lambda: "user-a"
    app.dependency_overrides[stash_auth.entitled_store] = lambda: subject
    yield subject
    app.dependency_overrides.clear()


@pytest.fixture
def provider(monkeypatch):
    """Stand in for the web search and page reads, recording what was asked."""
    state = {"content": json.dumps({"offers": []}), "calls": []}

    def search(name, kind, country):
        state["calls"].append({"name": name, "kind": kind, "country": country})
        result = state["content"]
        if isinstance(result, Exception):
            raise result
        return json.loads(result)["offers"]

    monkeypatch.setattr(haul_offers_api, "_search", search)
    return state


@pytest.fixture(autouse=True)
def calm_search(monkeypatch):
    """No waiting between searches, and no refusal carried over from another test."""
    monkeypatch.setattr(haul_offers_api, "SEARCH_GAP", 0.0)
    monkeypatch.setattr(haul_offers_api, "_search_clock", {"next": 0.0, "refused_until": 0.0})


@pytest.fixture(autouse=True)
def pages(monkeypatch):
    """Stand in for the product-page fetch behind the picture: url -> html, or an exception.
    Autouse, so no test ever reaches a real shop; an unknown page fails like an unreachable one."""
    state = {"pages": {}, "fetched": []}

    def fetch(url):
        state["fetched"].append(url)
        page = state["pages"].get(url)
        if page is None:
            raise RuntimeError("unreachable page")
        if isinstance(page, Exception):
            raise page
        return page if isinstance(page, tuple) else (200, page)

    monkeypatch.setattr(haul_offers_api, "_fetch_page", fetch)
    return state


def og_page(image, title=""):
    return (f'<html><head><title>{title}</title>'
            f'<meta property="og:image" content="{image}"></head><body></body></html>')


def refuse(monkeypatch):
    monkeypatch.setattr(haul_offers_api, "_search",
                        lambda *args: pytest.fail("the provider was called for a refused request"))


def offer(merchant, url, amount, *, currency="EUR", brand=False, price=None):
    return {"merchant": merchant, "url": url, "amount": amount,
            "price": price or f"€{amount}", "currency": currency, "isBrandSite": brand}


def lookup(client, name="Logitech MX Master 4", country="LV", kind="mouse"):
    return client.post("/v1/haul/offers", json={"name": name, "kind": kind, "country": country})


# ------------------------------------------------------------------ ranking


def test_amazon_is_pinned_first_even_when_pricier(store, provider):
    provider["content"] = json.dumps({"offers": [
        offer("1a.lv", "https://www.1a.lv/p/mx-master-4", 79.0),
        offer("Amazon.de", "https://www.amazon.de/dp/B0ABC12345", 94.99),
        offer("Logitech", "https://www.logitech.com/products/mx-master-4", 89.0, brand=True),
    ]})
    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["merchant"] for entry in body["offers"]] == ["Amazon.de", "1a.lv", "Logitech"]
    assert [entry["kind"] for entry in body["offers"]] == ["amazon", "other", "brand"]
    assert body["offers"][0]["amount"] == 94.99


def test_without_amazon_the_brand_site_leads(store, provider):
    provider["content"] = json.dumps({"offers": [
        offer("220.lv", "https://220.lv/p/thing", 30.0),
        offer("Satechi", "https://satechi.net/products/thing", 40.0, brand=True),
        offer("1a.lv", "https://www.1a.lv/p/thing", 35.0),
    ]})
    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["merchant"] for entry in body["offers"]] == ["Satechi", "220.lv", "1a.lv"]
    assert [entry["kind"] for entry in body["offers"]] == ["brand", "other", "other"]


def test_without_amazon_or_brand_the_cheapest_wins_and_three_is_the_cap(store, provider):
    provider["content"] = json.dumps({"offers": [
        offer("Shop D", "https://shop-d.example/p/1", 44.0),
        offer("Shop A", "https://shop-a.example/p/1", 31.0),
        offer("Shop C", "https://shop-c.example/p/1", 39.0),
        offer("Shop B", "https://shop-b.example/p/1", 35.0),
    ]})
    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["amount"] for entry in body["offers"]] == [31.0, 35.0, 39.0]


def test_an_amazon_search_url_is_not_an_offer(store, provider):
    """A search-results link is exactly the non-answer this feature replaces."""
    provider["content"] = json.dumps({"offers": [
        offer("Amazon.de", "https://www.amazon.de/s?k=mx+master+4", 94.99),
        offer("1a.lv", "https://www.1a.lv/p/mx-master-4", 99.0),
    ]})
    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["merchant"] for entry in body["offers"]] == ["1a.lv"]


def test_a_foreign_amazon_storefront_is_not_the_pin(store, provider):
    """amazon.com does not ship to a Latvian buyer the way amazon.de does; it competes on
    price like any other shop instead of taking the reserved slot."""
    provider["content"] = json.dumps({"offers": [
        offer("Amazon.com", "https://www.amazon.com/dp/B0ABC12345", 60.0),
        offer("1a.lv", "https://www.1a.lv/p/mx-master-4", 80.0),
    ]})
    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["kind"] for entry in body["offers"]] == ["other", "other"]
    assert body["offers"][0]["merchant"] == "Amazon.com"  # cheapest first, no pin


def test_two_offers_from_one_shop_keep_only_the_cheaper(store, provider):
    provider["content"] = json.dumps({"offers": [
        offer("1a.lv", "https://www.1a.lv/p/bundle", 99.0),
        offer("1a.lv", "https://www.1a.lv/p/solo", 79.0),
    ]})
    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["amount"] for entry in body["offers"]] == [79.0]


def test_an_offer_without_a_usable_price_or_url_is_dropped(store, provider):
    provider["content"] = json.dumps({"offers": [
        {"merchant": "Priceless", "url": "https://shop.example/p/1", "price": "", "amount": 0,
         "currency": "EUR", "isBrandSite": False},
        {"merchant": "Linkless", "url": "not-a-url", "price": "€10", "amount": 10,
         "currency": "EUR", "isBrandSite": False},
        offer("Kept", "https://kept.example/p/1", 12.0),
    ]})
    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["merchant"] for entry in body["offers"]] == ["Kept"]


def test_no_offers_is_an_honest_200(store, provider):
    with TestClient(app) as client:
        response = lookup(client)

    assert response.status_code == 200
    assert response.json()["offers"] == []


# ------------------------------------------------------------------ cache


def test_the_answer_is_cached_for_a_day(store, provider):
    provider["content"] = json.dumps({"offers": [
        offer("Amazon.de", "https://www.amazon.de/dp/B0ABC12345", 94.99)]})
    with TestClient(app) as client:
        first = lookup(client).json()
        second = lookup(client).json()

    assert len(provider["calls"]) == 1
    assert first["cached"] is False
    assert second["cached"] is True
    assert second["offers"] == first["offers"]


def test_a_stale_cache_is_refreshed(store, table, provider):
    key = haul_offers_api._cache_key("LV", "Logitech MX Master 4")
    table.items[(key["PK"], key["SK"])] = {
        **key, "offers": [], "checkedAt": "2020-01-01T00:00:00+00:00"}
    provider["content"] = json.dumps({"offers": [
        offer("Amazon.de", "https://www.amazon.de/dp/B0ABC12345", 94.99)]})

    with TestClient(app) as client:
        body = lookup(client).json()

    assert len(provider["calls"]) == 1
    assert body["offers"][0]["merchant"] == "Amazon.de"


def test_countries_do_not_share_a_cache(store, provider):
    with TestClient(app) as client:
        lookup(client, country="LV")
        lookup(client, country="DE")

    assert [call["country"] for call in provider["calls"]] == ["LV", "DE"]


def test_the_united_states_gets_its_own_storefront(store, provider):
    provider["content"] = json.dumps({"offers": [
        offer("Amazon.de", "https://www.amazon.de/dp/B0ABC12345", 80.0, currency="USD"),
        offer("Amazon.com", "https://www.amazon.com/dp/B0ABC12345", 99.0, currency="USD")]})
    with TestClient(app) as client:
        body = lookup(client, country="US").json()

    assert [entry["kind"] for entry in body["offers"]] == ["amazon", "other"]
    assert body["offers"][0]["merchant"] == "Amazon.com"


# ------------------------------------------------------------------ money


def test_the_daily_cap_refuses_with_retry_after(store, provider, monkeypatch):
    monkeypatch.setenv("OFFER_DAILY_CAP", "1")
    with TestClient(app) as client:
        assert lookup(client, name="First Product").status_code == 200
        refused = lookup(client, name="Second Product")

    assert refused.status_code == 429
    assert int(refused.headers["Retry-After"]) > 0
    assert len(provider["calls"]) == 1


def test_a_cache_hit_costs_nothing_against_the_cap(store, provider, monkeypatch):
    monkeypatch.setenv("OFFER_DAILY_CAP", "1")
    with TestClient(app) as client:
        assert lookup(client).status_code == 200
        again = lookup(client)

    assert again.status_code == 200
    assert again.json()["cached"] is True


def test_the_lookup_costs_no_quota(store, provider):
    with TestClient(app) as client:
        assert lookup(client).status_code == 200
    assert store.get_quota().initial_remaining == INITIAL_LIMIT


def test_a_caller_without_a_session_is_refused():
    with TestClient(app) as client:
        response = client.post("/v1/haul/offers", json={"name": "x", "country": "LV"})
    assert response.status_code == 401


# ------------------------------------------------------------------ provider failure


def test_a_provider_failure_is_a_502(store, provider):
    provider["content"] = RuntimeError("search 202")
    with TestClient(app) as client:
        assert lookup(client).status_code == 502


def test_a_failed_lookup_is_not_cached(store, provider):
    provider["content"] = RuntimeError("search 202")
    with TestClient(app) as client:
        assert lookup(client).status_code == 502
        provider["content"] = json.dumps({"offers": [
            offer("Amazon.de", "https://www.amazon.de/dp/B0ABC12345", 94.99)]})
        recovered = lookup(client).json()

    assert recovered["offers"][0]["merchant"] == "Amazon.de"



# ------------------------------------------------------------------ picture

BRAND = "https://www.logitech.com/products/mx-master-4"
OTHER = "https://www.1a.lv/p/mx-master-4"
AMAZON = "https://www.amazon.de/dp/B0ABC12345"


def test_the_brand_pages_og_image_rides_on_its_offer(store, provider, pages):
    provider["content"] = json.dumps({"offers": [
        offer("Amazon.de", AMAZON, 94.99), offer("Logitech", BRAND, 99.0, brand=True)]})
    pages["pages"][BRAND] = og_page("https://cdn.logitech.com/mx-master-4.png")

    with TestClient(app) as client:
        body = lookup(client).json()

    by_merchant = {entry["merchant"]: entry for entry in body["offers"]}
    assert by_merchant["Logitech"]["imageURL"] == "https://cdn.logitech.com/mx-master-4.png"
    assert "imageURL" not in by_merchant["Amazon.de"]
    # Amazon's page is fetched to catch an invented ASIN, but its photo is never taken.
    assert sorted(pages["fetched"]) == sorted([AMAZON, BRAND])


def test_a_brand_page_without_a_picture_falls_through_to_the_next_shop(store, provider, pages):
    provider["content"] = json.dumps({"offers": [
        offer("Logitech", BRAND, 99.0, brand=True), offer("1a.lv", OTHER, 96.9)]})
    pages["pages"][BRAND] = "<html><head><title>Logitech</title></head></html>"
    pages["pages"][OTHER] = og_page("https://img.1a.lv/mx.jpg")

    with TestClient(app) as client:
        body = lookup(client).json()

    by_merchant = {entry["merchant"]: entry for entry in body["offers"]}
    assert "imageURL" not in by_merchant["Logitech"]
    assert by_merchant["1a.lv"]["imageURL"] == "https://img.1a.lv/mx.jpg"
    assert sorted(pages["fetched"]) == sorted([BRAND, OTHER])


def test_a_page_failure_costs_only_the_picture(store, provider, pages):
    provider["content"] = json.dumps({"offers": [offer("Logitech", BRAND, 99.0, brand=True)]})
    pages["pages"][BRAND] = RuntimeError("connection reset")

    with TestClient(app) as client:
        response = lookup(client)

    assert response.status_code == 200
    assert [entry["merchant"] for entry in response.json()["offers"]] == ["Logitech"]
    assert "imageURL" not in response.json()["offers"][0]


def test_the_picture_is_cached_with_the_offers(store, provider, pages):
    provider["content"] = json.dumps({"offers": [offer("Logitech", BRAND, 99.0, brand=True)]})
    pages["pages"][BRAND] = og_page("https://cdn.logitech.com/mx-master-4.png")

    with TestClient(app) as client:
        lookup(client)
        second = lookup(client).json()

    assert second["cached"] is True
    assert second["offers"][0]["imageURL"] == "https://cdn.logitech.com/mx-master-4.png"
    assert pages["fetched"] == [BRAND]


def test_a_brands_logo_card_is_not_a_product_photo():
    # logitech.com answers every page with the same "logi" logo card; under a product name it
    # is a lie, and the video's own frame is the better picture.
    html = """<head>
      <meta property="og:image" content="https://resource.logitech.com/logitech-global-og-image.png">
      <meta property="og:image" content="https://resource.logitech.com/mx-master-3s-top.png">
    </head>"""
    assert haul_offers_api.og_image(html) == "https://resource.logitech.com/mx-master-3s-top.png"
    assert haul_offers_api.og_image(
        '<meta property="og:image" content="https://x.example/social-share.jpg">') is None


def test_og_image_reads_either_attribute_order_and_unescapes():
    html = """<head>
      <meta content="https://x.example/a.jpg?w=1&amp;h=2" property='og:image' />
      <meta property="og:image" content="https://x.example/b.jpg">
    </head>"""
    assert haul_offers_api.og_image(html) == "https://x.example/a.jpg?w=1&h=2"
    assert haul_offers_api.og_image('<meta property="og:image" content="/relative.jpg">') is None
    assert haul_offers_api.og_image("<head></head>") is None




# ------------------------------------------------------------------ dead links


def test_an_offer_whose_page_is_gone_is_dropped(store, provider, pages):
    # Measured on the live box: the model invents plausible product URLs that 404, and the
    # pick page was sending buyers to them.
    provider["content"] = json.dumps({"offers": [
        offer("Logitech", BRAND, 99.0, brand=True), offer("1a.lv", OTHER, 96.9)]})
    pages["pages"][BRAND] = (404, "")
    pages["pages"][OTHER] = og_page("https://img.1a.lv/mx.jpg")

    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["merchant"] for entry in body["offers"]] == ["1a.lv"]
    assert body["offers"][0]["imageURL"] == "https://img.1a.lv/mx.jpg"


def test_a_bot_blocked_shop_keeps_its_offer(store, provider, pages):
    # Aesop answers a server fetch with 403. That is not proof the product page is missing,
    # and dropping it would lose a real shop over a bot check.
    provider["content"] = json.dumps({"offers": [offer("Aesop", BRAND, 99.0, brand=True)]})
    pages["pages"][BRAND] = (403, "")

    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["merchant"] for entry in body["offers"]] == ["Aesop"]
    assert "imageURL" not in body["offers"][0]


def test_an_unreachable_shop_keeps_its_offer(store, provider, pages):
    provider["content"] = json.dumps({"offers": [offer("Logitech", BRAND, 99.0, brand=True)]})
    pages["pages"][BRAND] = RuntimeError("connection reset")

    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["merchant"] for entry in body["offers"]] == ["Logitech"]


def test_a_server_error_at_the_shop_keeps_its_offer(store, provider, pages):
    provider["content"] = json.dumps({"offers": [offer("Logitech", BRAND, 99.0, brand=True)]})
    pages["pages"][BRAND] = (503, "")

    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["merchant"] for entry in body["offers"]] == ["Logitech"]


def test_a_made_up_amazon_listing_is_dropped(store, provider, pages):
    # Measured 2026-09-16: small models invent plausible ASINs, and amazon.de answers them with
    # a clean 404 rather than a bot check.
    provider["content"] = json.dumps({"offers": [
        offer("Amazon.de", AMAZON, 94.99), offer("1a.lv", OTHER, 96.9)]})
    pages["pages"][AMAZON] = (404, "")
    pages["pages"][OTHER] = (200, "")

    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["merchant"] for entry in body["offers"]] == ["1a.lv"]


def test_a_bot_checked_amazon_listing_survives(store, provider, pages):
    provider["content"] = json.dumps({"offers": [offer("Amazon.de", AMAZON, 94.99)]})
    pages["pages"][AMAZON] = (503, "")

    with TestClient(app) as client:
        body = lookup(client).json()

    assert [entry["merchant"] for entry in body["offers"]] == ["Amazon.de"]


def test_every_shop_dead_is_an_empty_answer(store, provider, pages):
    provider["content"] = json.dumps({"offers": [
        offer("Logitech", BRAND, 99.0, brand=True), offer("1a.lv", OTHER, 96.9)]})
    pages["pages"][BRAND] = (404, "")
    pages["pages"][OTHER] = (410, "")

    with TestClient(app) as client:
        body = lookup(client).json()

    assert body["offers"] == []


def test_each_shop_is_checked_exactly_once(store, provider, pages):
    provider["content"] = json.dumps({"offers": [
        offer("Logitech", BRAND, 99.0, brand=True), offer("1a.lv", OTHER, 96.9),
        offer("Amazon.de", AMAZON, 94.99)]})
    pages["pages"][BRAND] = og_page("https://cdn.logitech.com/mx.png")
    pages["pages"][OTHER] = og_page("https://img.1a.lv/mx.jpg")

    with TestClient(app) as client:
        lookup(client)

    assert sorted(pages["fetched"]) == sorted([BRAND, OTHER, AMAZON])


def test_a_dead_brand_page_does_not_steal_the_picture(store, provider, pages):
    # The brand site is asked first for the photo, but a 404 there must not stop a live shop
    # further down the list from supplying one.
    provider["content"] = json.dumps({"offers": [
        offer("Logitech", BRAND, 99.0, brand=True), offer("1a.lv", OTHER, 96.9)]})
    pages["pages"][BRAND] = (404, "")
    pages["pages"][OTHER] = og_page("https://img.1a.lv/mx.jpg")

    with TestClient(app) as client:
        body = lookup(client).json()

    assert body["offers"][0]["imageURL"] == "https://img.1a.lv/mx.jpg"


# ------------------------------------------------------------------ the search behind the prices

MAKER = "https://www.logitech.com/de-de/products/mice/mx-master-4.html"
LOCAL = "https://www.1a.lv/p/logitech-mx-master-4"
ABROAD = "https://www.bestbuy.com/site/logitech-mx-master-4"
REVIEW = "https://www.rtings.com/mouse/reviews/logitech/mx-master-4"
OTHER_THING = "https://www.220.lv/p/logitech-mx-keys"


def shop_page(title, amount, currency, site=""):
    """A product page the way shops publish one: a title and a schema.org offer."""
    site_tag = f'<meta property="og:site_name" content="{site}">' if site else ""
    return (f"<html><head><title>{title}</title>{site_tag}"
            '<script type="application/ld+json">{"@context": "https://schema.org", "@graph": ['
            '{"@type": "Product", "name": "x", "offers": {"@type": "Offer", '
            f'"price": "{amount}", "priceCurrency": "{currency}"}}}}]}}</script></head></html>')


class SearchPost:
    """Stands in for requests.post on the search page: one canned answer per region asked."""

    def __init__(self, by_region, status=200):
        self.by_region, self.status, self.calls = by_region, status, []

    def __call__(self, url, data=None, headers=None, timeout=None):
        self.calls.append(data)
        html = ddg(*self.by_region.get(data.get("kl", ""), []))
        return type("Response", (), {"status_code": self.status, "text": html})()


def test_offers_are_the_shops_whose_own_page_prices_this_product(store, pages, monkeypatch):
    post = SearchPost({"lv-lv": [LOCAL, ABROAD, REVIEW, OTHER_THING], "de-de": [MAKER, LOCAL]})
    monkeypatch.setattr(haul_offers_api.requests, "post", post)
    pages["pages"].update({
        LOCAL: shop_page("Logitech MX Master 4 pele | 1a.lv", "119.00", "EUR"),
        MAKER: shop_page("Logitech MX Master 4", "129.99", "EUR", site="Logitech"),
        ABROAD: shop_page("Logitech MX Master 4 - Best Buy", "99.99", "USD"),   # not this buyer's money
        REVIEW: "<html><head><title>Logitech MX Master 4 review</title></head></html>",  # no price
        OTHER_THING: shop_page("Logitech MX Keys S", "89.00", "EUR"),           # another product
    })

    with TestClient(app) as client:
        body = lookup(client).json()

    # A euro buyer is searched for at home and in Germany, each once.
    assert [call["kl"] for call in post.calls] == ["lv-lv", "de-de"]
    assert [call["q"] for call in post.calls] == ["Logitech MX Master 4 mouse"] * 2
    # The maker's store leads when Amazon has nothing; the price is the page's own.
    assert [(entry["merchant"], entry["kind"], entry["price"]) for entry in body["offers"]] == [
        ("Logitech", "brand", "€129.99"), ("1a.lv", "other", "€119.00")]


def test_a_dollar_buyer_is_searched_once_and_priced_in_dollars(store, pages, monkeypatch):
    post = SearchPost({"us-en": [ABROAD, LOCAL]})
    monkeypatch.setattr(haul_offers_api.requests, "post", post)
    pages["pages"].update({
        ABROAD: shop_page("Logitech MX Master 4 - Best Buy", "99.99", "USD", site="Best Buy"),
        LOCAL: shop_page("Logitech MX Master 4 pele | 1a.lv", "119.00", "EUR"),
    })

    with TestClient(app) as client:
        body = lookup(client, country="US").json()

    assert [call["kl"] for call in post.calls] == ["us-en"]
    assert [(entry["merchant"], entry["price"]) for entry in body["offers"]] == [("Best Buy", "$99.99")]


def test_a_refused_search_is_a_502_and_the_next_lookup_does_not_ask_again(store, monkeypatch):
    post = SearchPost({}, status=202)   # DuckDuckGo's challenge page
    monkeypatch.setattr(haul_offers_api.requests, "post", post)

    with TestClient(app) as client:
        assert lookup(client).status_code == 502
        assert lookup(client, name="Another thing").status_code == 502

    assert len(post.calls) == 1   # the second lookup met the cooldown, not the search engine


def test_the_price_is_read_from_structured_data_only():
    price = haul_offers_api.page_price
    assert price(shop_page("x", "1039.0", "EUR")) == (1039.0, "EUR")
    # An aggregate offer states its lowest price; a comma is a decimal point.
    assert price('<script type="application/ld+json">{"@type": "AggregateOffer", '
                 '"lowPrice": "64,90", "priceCurrency": "eur"}</script>') == (64.9, "EUR")
    # OpenGraph product tags, when the shop publishes no JSON-LD offer.
    assert price('<meta property="product:price:amount" content="1200">'
                 '<meta property="product:price:currency" content="EUR">') == (1200.0, "EUR")
    # Thomann's whole euros are a price; Herman Miller's cents in the same tag are not.
    assert price('<meta itemprop="price" content="411"><meta itemprop="priceCurrency" content="EUR">') \
        == (411.0, "EUR")
    assert price('<meta itemprop="priceCurrency" content="EUR" />'
                 '<meta itemprop="price" content=" 94600 " />') is None
    # A number on the page is not a price, and broken JSON-LD is skipped, not fatal.
    assert price("<html><body>Now only €49.99!</body></html>") is None
    assert price('<script type="application/ld+json">{not json</script>') is None


# ------------------------------------------------------------------ input


def test_a_blank_name_is_refused(store, monkeypatch):
    refuse(monkeypatch)
    with TestClient(app) as client:
        response = client.post("/v1/haul/offers", json={"name": "   ", "country": "LV"})
    assert response.status_code == 422


def test_a_bad_country_code_is_refused(store, monkeypatch):
    refuse(monkeypatch)
    with TestClient(app) as client:
        response = client.post("/v1/haul/offers", json={"name": "x", "country": "Latvia"})
    assert response.status_code == 422


# ------------------------------------------------------------------ photo route

LINK = "https://www.baseus.com/products/security-s1-pro"
PAGE_TITLE = "Baseus Security S1 Pro Outdoor Camera | 220.lv"
FOUND = "https://www.220.lv/en/baseus-security-s1-pro"


@pytest.fixture
def search_results(monkeypatch):
    """Stand in for the keyless web search behind the photo route: the pages it would find."""
    state = {"pages": [], "queries": []}

    def shop_pages(name, kind, limit=3):
        state["queries"].append({"name": name, "kind": kind})
        return state["pages"][:limit]

    monkeypatch.setattr(haul_offers_api, "shop_pages", shop_pages)
    return state


def photo(client, name="Baseus Security S1 Pro", kind="camera", link=None):
    body = {"name": name, "kind": kind}
    if link:
        body["link"] = link
    return client.post("/v1/haul/photo", json=body)


def test_the_videos_own_link_is_the_first_place_the_photo_is_looked_for(store, pages, search_results):
    pages["pages"][LINK] = og_page("https://cdn.baseus.com/s1-pro.jpg")
    search_results["pages"] = [FOUND]

    with TestClient(app) as client:
        body = photo(client, link=LINK).json()

    assert body == {"imageURL": "https://cdn.baseus.com/s1-pro.jpg", "cached": False}
    # The search is never run: the creator's own link already named the seller.
    assert pages["fetched"] == [LINK]
    assert search_results["queries"] == []


def test_a_pick_with_no_link_falls_back_to_the_search(store, pages, search_results):
    search_results["pages"] = [FOUND]
    pages["pages"][FOUND] = og_page("https://img.220.lv/s1-pro.jpg", PAGE_TITLE)

    with TestClient(app) as client:
        body = photo(client).json()

    assert body["imageURL"] == "https://img.220.lv/s1-pro.jpg"
    assert search_results["queries"] == [{"name": "Baseus Security S1 Pro", "kind": "camera"}]


def test_a_pictureless_first_result_falls_through_to_the_next(store, pages, search_results):
    search_results["pages"] = [FOUND, LINK]
    pages["pages"][FOUND] = f"<html><head><title>{PAGE_TITLE}</title></head></html>"
    pages["pages"][LINK] = og_page("https://cdn.baseus.com/s1-pro.jpg", PAGE_TITLE)

    with TestClient(app) as client:
        assert photo(client).json()["imageURL"] == "https://cdn.baseus.com/s1-pro.jpg"
    assert pages["fetched"] == [FOUND, LINK]


def test_no_photo_anywhere_is_an_honest_null(store, pages, search_results):
    search_results["pages"] = [FOUND]
    pages["pages"][FOUND] = RuntimeError("connection reset")

    with TestClient(app) as client:
        response = photo(client)

    assert response.status_code == 200
    assert response.json()["imageURL"] is None


def test_the_photo_is_cached_and_a_miss_is_cached_too(store, pages, search_results):
    search_results["pages"] = [FOUND]
    pages["pages"][FOUND] = og_page("https://img.220.lv/s1-pro.jpg", PAGE_TITLE)

    with TestClient(app) as client:
        first = photo(client).json()
        second = photo(client).json()
        search_results["pages"] = [FOUND]   # the search answers, the page does not
        pages["pages"][FOUND] = "<html><head><title>220.lv</title></head></html>"
        miss = photo(client, name="Nothing Sells This").json()
        miss_again = photo(client, name="Nothing Sells This").json()

    assert first["cached"] is False and second == {"imageURL": first["imageURL"], "cached": True}
    assert miss["imageURL"] is None and miss_again == {"imageURL": None, "cached": True}
    # One page read for the hit, one for the miss — the cache answered the repeats.
    assert pages["fetched"] == [FOUND, FOUND]


def test_the_photo_lookup_spends_no_model_and_no_cap(store, pages, search_results, monkeypatch):
    monkeypatch.setenv("OFFER_DAILY_CAP", "1")
    refuse(monkeypatch)
    search_results["pages"] = [FOUND]
    pages["pages"][FOUND] = og_page("https://img.220.lv/s1-pro.jpg", PAGE_TITLE)

    with TestClient(app) as client:
        for _ in range(3):
            assert photo(client, name=f"thing {_}").status_code == 200
    assert store.table.get_item(Key={"PK": store.partition, "SK": "OFFERCAP"}).get("Item") is None


def test_a_blank_photo_name_is_refused(store):
    with TestClient(app) as client:
        assert client.post("/v1/haul/photo", json={"name": " "}).status_code == 422


def test_a_photo_caller_without_a_session_is_refused():
    with TestClient(app) as client:
        assert client.post("/v1/haul/photo", json={"name": "x"}).status_code == 401


# ------------------------------------------------------------------ the search behind the photo


class FakeSearch:
    """One canned DuckDuckGo HTML answer."""

    def __init__(self, html, status=200):
        self.html, self.status, self.calls = html, status, []

    def __call__(self, url, data=None, headers=None, timeout=None):
        self.calls.append({"url": url, "data": data})
        return type("Response", (), {"status_code": self.status, "text": self.html})()


def ddg(*hrefs):
    links = "".join(f'<a rel="nofollow" class="result__a" href="{href}">result</a>' for href in hrefs)
    return f"<html><body>{links}</body></html>"


def test_the_search_unwraps_duckduckgos_redirect_and_keeps_only_listings(monkeypatch):
    search = FakeSearch(ddg(
        "//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.amazon.de%2Fdp%2FB0ABC&rut=x",
        "//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.baseus.com%2Fproducts%2Fs1-pro&rut=x",
        "https://www.tiktok.com/@baseus.us/video/123",
        "https://hub.sync.baseus.com/s1-pro",
        "https://www.thestyleshaker.com/product-reviews/baseus-s1-pro",
        "https://www.220.lv/en/p/baseus-s1-pro",
    ))
    monkeypatch.setattr(haul_offers_api.requests, "post", search)

    # Amazon and TikTok are not catalogs; a hub page and a review are not listings.
    assert haul_offers_api.shop_pages("Baseus Security S1 Pro", "camera") == [
        "https://www.baseus.com/products/s1-pro", "https://www.220.lv/en/p/baseus-s1-pro"]
    assert search.calls[0]["data"] == {"q": "Baseus Security S1 Pro camera"}


def test_a_shop_that_serves_one_brand_card_everywhere_falls_back_to_its_schema(store, pages, search_results):
    # logitech.com's og:image is the "logi" logo on every page; its JSON-LD names the mouse.
    search_results["pages"] = [FOUND]
    pages["pages"][FOUND] = """<html><head><title>Baseus Security S1 Pro outdoor camera</title>
      <meta property="og:image" content="https://resource.logitech.com/logitech-global-og-image.png">
      <script type="application/ld+json">{"@type": "Product", "name": "MX Master 3S",
        "image": "https://resource.logitech.com/mx-master-3s-top-view.png"}</script>
    </head></html>"""

    with TestClient(app) as client:
        assert photo(client).json()["imageURL"] == \
            "https://resource.logitech.com/mx-master-3s-top-view.png"


def test_a_blocked_search_costs_only_the_photo(monkeypatch):
    monkeypatch.setattr(haul_offers_api.requests, "post", FakeSearch("<html>anomaly</html>", 403))
    assert haul_offers_api.shop_pages("Baseus Security S1 Pro", "camera") == []

    def explode(*args, **kwargs):
        raise RuntimeError("connection reset")

    monkeypatch.setattr(haul_offers_api, "_search_clock", {"next": 0.0, "refused_until": 0.0})
    monkeypatch.setattr(haul_offers_api.requests, "post", explode)
    assert haul_offers_api.shop_pages("x", "") == []


def test_a_page_that_is_not_about_this_product_keeps_its_picture(store, pages, search_results):
    # Live: "Umbra desk lamp" found a shop selling a different brand's Umbra table lamp, and
    # its photo would have sat on the pick page as if it were the thing.
    search_results["pages"] = [FOUND]
    pages["pages"][FOUND] = og_page("https://bomma.cz/umbra-table-lamp.png",
                                    "Umbra table lamp | BOMMA")

    with TestClient(app) as client:
        body = photo(client, name="Umbra desk lamp", kind="lamp").json()

    assert body["imageURL"] is None


def test_accents_and_punctuation_do_not_break_the_name_match():
    assert haul_offers_api.page_is_about(
        "Ikea Skadis pegboard", "<title>SKÅDIS pegboard, white - IKEA</title>")
    assert not haul_offers_api.page_is_about(
        "Ikea Skadis pegboard", "<title>SKÅDIS shelf, white - IKEA</title>")
