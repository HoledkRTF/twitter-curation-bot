import asyncio
import os
from twscrape import API, gather

async def main():
    api = API()  # Uses default accounts.db
    # Add account with cookies
    ct0 = os.getenv("TWITTER_CT0", "")
    auth_token = os.getenv("TWITTER_AUTH_TOKEN", "")
    
    # We can just construct a cookie string
    cookies = f"ct0={ct0}; auth_token={auth_token};"
    
    # Add account (it will skip if already exists)
    try:
        await api.pool.add_account("user", "pass", "email", "epass", cookies=cookies)
    except Exception as e:
        print("Add account error:", e)
        
    await api.pool.login_all()
    
    print("Fetching list tweets via search...")
    tweets = await gather(api.search("list:2078086710118715619 filter:media", limit=50))
    print(f"Got {len(tweets)} tweets!")
    
    c = 0
    for t in tweets:
        if t.media:
            c += 1
    print(f"Media tweets: {c}")

if __name__ == "__main__":
    asyncio.run(main())
