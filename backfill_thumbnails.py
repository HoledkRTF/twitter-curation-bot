"""Backfill thumbnail_url on saved video items in the Apify KV store.

Run with APIFY_API_TOKEN set in the environment (or apify_api_token in config.json):

    python backfill_thumbnails.py
"""

import json
import math
import os
import sys
import time

import httpx
from apify_client import ApifyClient

STORE_NAME = "twitter-curation-bot-storage"
DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"


def load_token():
    token = os.environ.get("APIFY_API_TOKEN", "")
    if not token and os.path.exists("config.json"):
        with open("config.json", "r") as f:
            token = json.load(f).get("apify_api_token", "")
    if not token:
        sys.exit("Set APIFY_API_TOKEN (or add apify_api_token to config.json).")
    return token


def syndication_token(tweet_id):
    value = (int(tweet_id) / 1e15) * math.pi
    whole = int(value)
    frac = value - whole
    out = []
    for _ in range(14):
        frac *= 36
        digit = int(frac)
        out.append(DIGITS[digit])
        frac -= digit
    return "".join(out).replace("0", "")


def tweet_id_from_url(url):
    for part in reversed((url or "").rstrip("/").split("/")):
        if part.isdigit():
            return part
    return None


def fetch_thumbnail(tweet_url, http):
    tweet_id = tweet_id_from_url(tweet_url)
    if not tweet_id:
        return None
    params = {"id": tweet_id, "lang": "en", "token": syndication_token(tweet_id)}
    try:
        res = http.get("https://cdn.syndication.twimg.com/tweet-result", params=params, timeout=15.0)
        if res.status_code != 200:
            return None
        data = res.json()
    except Exception:
        return None
    for media in data.get("mediaDetails") or []:
        if media.get("type") in ("video", "animated_gif"):
            return media.get("media_url_https") or media.get("media_url")
    return None


def main():
    token = load_token()
    client = ApifyClient(token)
    store_id = client.key_value_stores().get_or_create(name=STORE_NAME).id
    store = client.key_value_store(store_id)

    saved_rec = store.get_record("saved_likes")
    saved = saved_rec.get("value") if saved_rec and isinstance(saved_rec.get("value"), list) else []
    queue_rec = store.get_record("queue")
    queue = queue_rec.get("value") if queue_rec and isinstance(queue_rec.get("value"), list) else []
    queue_thumbs = {
        item.get("tweet_url"): item.get("thumbnail_url")
        for item in queue
        if isinstance(item, dict) and item.get("thumbnail_url")
    }

    updated = 0
    missing = 0
    with httpx.Client(headers={"User-Agent": "Mozilla/5.0"}) as http:
        for item in saved:
            if not isinstance(item, dict) or item.get("type") != "video":
                continue
            if item.get("thumbnail_url"):
                continue
            thumb = queue_thumbs.get(item.get("tweet_url")) or fetch_thumbnail(item.get("tweet_url"), http)
            if thumb:
                item["thumbnail_url"] = thumb
                updated += 1
            else:
                missing += 1
            time.sleep(0.15)

    if updated:
        store.set_record("saved_likes", saved)
    print(f"Updated {updated} saved video thumbnails. {missing} still missing.")


if __name__ == "__main__":
    main()
