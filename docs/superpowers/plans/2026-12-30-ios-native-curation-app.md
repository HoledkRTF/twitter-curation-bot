# Native iOS Curation App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a sideloadable, high-performance native iOS app (SwiftUI + AVPlayer) for swipe-curating the queue and browsing/managing saved likes and collections, backed by the existing Next.js API routes and Apify KV store.

**Architecture:** Extend the existing `web/` Next.js API with persistent `saved_likes` and `collections` records in Apify KV (`twitter-curation-bot-storage`), optional Bearer token auth (`API_SECRET`), and Telegram like syncing in `bot.py`. Build a zero-dependency native SwiftUI iOS 17+ app (`ios/`) organized around a testable Swift Package (`CurationCore`) for models, networking, and serialized action execution, plus a custom `AVPlayerLayer` 3-slot video pool streaming directly from `video.twimg.com` (with automatic `/api/proxy` fallback) and a disk/memory cached image pipeline. Generate the `.xcodeproj` and compile an unsigned `.ipa` for AltStore/Sideloadly using XcodeGen on a GitHub Actions `macos-latest` runner.

**Tech Stack:** Swift 5.9+, SwiftUI (iOS 17.0+), AVFoundation/AVKit, Security (Keychain), XcodeGen, GitHub Actions (`macos-latest`), Next.js 14.2.15 App Router, TypeScript 5.4.5, Apify KV Store, Node.js v24 built-in `node:test`, Python 3.11+ (`bot.py`).

## Global Constraints

- Minimum iOS target: `17.0` (`arm64`, portrait orientation, sideloaded unsigned `.ipa` via AltStore or Sideloadly).
- Zero third-party Swift/CocoaPods/SPM dependencies; use only Apple system frameworks (`SwiftUI`, `AVFoundation`, `AVKit`, `UIKit`, `Security`, `Foundation`).
- Zero new npm dependencies in `web/` and zero new pip dependencies in `requirements.txt`.
- Existing `web/` UI and `bot.py` deployments MUST keep working when `API_SECRET` env var is unset (auth check fails open only when unset; fails closed `401` when set).
- Apify KV store name stays `twitter-curation-bot-storage`; cap `saved_likes` at `5000` entries (newest first).
- Never embed `APIFY_API_TOKEN`, `TELEGRAM_BOT_TOKEN`, or `TELEGRAM_CHANNEL_ID` in the iOS app; all backend access goes through the deployed `web/` URL.
- Video playback streams directly from `twimg.com` with `Referer: https://twitter.com/` via `AVURLAssetHTTPHeaderFieldsKey` and falls back to `/api/proxy?url=...` on failure (plus a manual "Force Proxy" toggle in Settings).
- Follow repo `Version Codenaming` rule in `.agents/AGENTS.md` (max 5 codenames) and tag the finished release commit.
- Build note: development happens on Windows without Xcode, so iOS compilation, `swift test`, and `.ipa` packaging run in GitHub Actions (`macos-latest`).

---

## File Structure

### Backend (`web/` and `bot.py`)
- Modify `web/src/lib/types.ts` — Add `SavedItem`, `MediaCollection`, and API response types.
- Create `web/src/lib/auth.ts` — Optional `API_SECRET` Bearer auth guard using `crypto.timingSafeEqual`.
- Create `web/src/lib/library.ts` — Pure, erasable-TS helpers for `saved_likes` and `collections` CRUD/filtering.
- Create `web/src/lib/library.test.mjs` — `node:test` unit tests for `library.ts`.
- Modify `web/src/app/api/queue/route.ts` — Add auth guard; switch `Cache-Control` to `private, no-store` when auth is enabled.
- Modify `web/src/app/api/action/route.ts` — Add auth guard; prepend liked items to `saved_likes` and remove them on `undo` of `like`.
- Modify `web/src/app/api/list/route.ts` — Add auth guard.
- Modify `web/src/app/api/proxy/route.ts` — Add auth guard; switch `Cache-Control` to `private, max-age=86400` when auth is enabled.
- Create `web/src/app/api/saved/route.ts` — `GET` paginated/filtered/searched saved likes; `DELETE` remove saved item and scrub from collections.
- Create `web/src/app/api/collections/route.ts` — `GET` list collections; `POST` create; `PATCH` rename or add/remove item; `DELETE` remove collection.
- Modify `web/.env.example` — Document optional `API_SECRET`.
- Modify `bot.py` — Append Telegram-liked items to `saved_likes` asynchronously on `_storage_executor`.

### iOS Core Package (`ios/CurationCore/`)
- Create `ios/CurationCore/Package.swift` — SwiftPM library & test target supporting iOS 17+ and macOS 14+.
- Create `ios/CurationCore/Sources/CurationCore/Models.swift` — `Codable` models, media URL helpers, Twitter image URL optimizer.
- Create `ios/CurationCore/Sources/CurationCore/APIClient.swift` — `URLSession` client for all backend endpoints with Bearer auth header and proxy URL builder.
- Create `ios/CurationCore/Sources/CurationCore/ActionQueue.swift` — `actor` serializing `like`/`skip`/`undo` requests FIFO to eliminate Apify KV races.
- Create `ios/CurationCore/Tests/CurationCoreTests/CurationCoreTests.swift` — Unit tests for decoding, URL optimization, auth header attachment, and `ActionQueue` FIFO ordering.

### iOS App Target (`ios/CurationApp/` + XcodeGen)
- Create `ios/project.yml` — XcodeGen spec generating `CurationApp.xcodeproj` cleanly.
- Create `ios/CurationApp/Resources/Info.plist` — Orientation lock, display name, Photo Library add-only description.
- Create `ios/CurationApp/Storage/AppSettings.swift` — `@Observable` settings backed by `UserDefaults` + Keychain helper for optional API token.
- Create `ios/CurationApp/Media/ImagePipeline.swift` — Actor image loader with `URLCache` (50 MB mem / 300 MB disk), dedup, auth/proxy support, background decoding, and prefetching.
- Create `ios/CurationApp/Media/VideoPlayerPool.swift` — Bounded 3-slot `AVPlayer` pool with direct `AVURLAsset` header injection, forward buffering, automatic proxy/alternate-URL fallback, looping, and memory-warning cleanup.
- Create `ios/CurationApp/Media/PlayerLayerView.swift` — `UIViewRepresentable` wrapping `AVPlayerLayer` with `.resizeAspect`.
- Create `ios/CurationApp/ViewModels/QueueViewModel.swift` — Queue loading, pagination, optimistic actions, 4.5s undo window, list switcher, prefetching.
- Create `ios/CurationApp/ViewModels/SavedViewModel.swift` — Saved likes pagination/search/filter, delete, collections CRUD, membership toggling.
- Create `ios/CurationApp/Views/Queue/MediaSlideView.swift` — Video layer / horizontal album carousel, loading spinner, paused indicator, duration/resolution badge, scrub bar, heart burst, seek ripple.
- Create `ios/CurationApp/Views/Queue/QueueView.swift` — Swipe card deck (drag right Love / left Skip on single media; buttons + double-tap on albums), double-tap seek/like, haptics, undo toast, list 1/2 toggle, mute button.
- Create `ios/CurationApp/Views/Saved/SavedGridView.swift` — Segmented `All Likes` / `Collections`, search bar, type filter pills, 3-column `LazyVGrid` with cached thumbnails & badges.
- Create `ios/CurationApp/Views/Saved/CollectionsView.swift` — Collections list with cover thumbs, create/rename/delete alerts, drill-down grid.
- Create `ios/CurationApp/Views/Saved/SavedDetailViewer.swift` — Fullscreen playback/carousel, Open Tweet, collection assignment sheet, Save/Share media, Remove from Saved.
- Create `ios/CurationApp/Views/SettingsView.swift` — Server URL, API token (Keychain), Force Proxy toggle, Connection Test, Cache size & clear.
- Create `ios/CurationApp/CurationApp.swift` — App entry, `AVAudioSession` setup, root `TabView` (`Queue`, `Saved`).

### CI & Packaging
- Create `.github/workflows/build-ios.yml` — Runs `swift test`, generates Xcode project via XcodeGen, builds unsigned Release `.ipa`, verifies archive, uploads artifact.
- Modify `.agents/AGENTS.md` — Add new codename (evict oldest so list stays at 5).

---

### Task 1: Backend Types, Optional Auth Guard & Pure Library Helpers

**Files:**
- Modify: `web/src/lib/types.ts`
- Create: `web/src/lib/auth.ts`
- Create: `web/src/lib/library.ts`
- Create: `web/src/lib/library.test.mjs`

**Interfaces:**
- Produces in `web/src/lib/types.ts`: `MediaItem`, `BotStats`, `SavedItem`, `MediaCollection`, `QueueResponse`, `SavedResponse`, `CollectionsResponse`
- Produces in `web/src/lib/auth.ts`: `isAuthEnabled(): boolean`, `requireAuth(req: NextRequest): NextResponse | null`
- Produces in `web/src/lib/library.ts`: `MAX_SAVED_ITEMS`, `addSavedItem(saved, item, savedAt?)`, `removeSavedItem(saved, collections, tweetUrl)`, `filterSavedItems(saved, options)`, `createCollection(collections, name, id?, createdAt?)`, `renameCollection(collections, id, name)`, `deleteCollection(collections, id)`, `setCollectionMembership(collections, collectionId, tweetUrl, included)`

- [ ] **Step 1: Write the failing unit tests for `library.ts`**

Create `web/src/lib/library.test.mjs`:

```javascript
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  MAX_SAVED_ITEMS,
  addSavedItem,
  removeSavedItem,
  filterSavedItems,
  createCollection,
  renameCollection,
  deleteCollection,
  setCollectionMembership,
} from './library.ts';

const sampleVideo = {
  tweet_url: 'https://x.com/alice/status/1',
  text: 'Sunset clip',
  screen_name: 'alice',
  type: 'video',
  url: 'https://video.twimg.com/1.mp4',
  duration_millis: 12000,
};

const sampleAlbum = {
  tweet_url: 'https://x.com/bob/status/2',
  text: 'Photo set',
  screen_name: 'bob',
  type: 'album',
  url: 'https://pbs.twimg.com/media/a.jpg',
  urls: ['https://pbs.twimg.com/media/a.jpg', 'https://pbs.twimg.com/media/b.jpg'],
};

test('addSavedItem prepends newest item, dedupes by tweet_url, and caps list', () => {
  const first = addSavedItem([], sampleVideo, '2026-12-30T00:00:00.000Z');
  assert.equal(first.length, 1);
  assert.equal(first[0].saved_at, '2026-12-30T00:00:00.000Z');

  const second = addSavedItem(first, sampleAlbum, '2026-12-30T00:01:00.000Z');
  assert.equal(second.length, 2);
  assert.equal(second[0].tweet_url, sampleAlbum.tweet_url);

  const deduped = addSavedItem(second, sampleVideo, '2026-12-30T00:02:00.000Z');
  assert.equal(deduped.length, 2);
  assert.equal(deduped[0].tweet_url, sampleVideo.tweet_url);
  assert.equal(deduped[0].saved_at, '2026-12-30T00:02:00.000Z');

  const full = Array.from({ length: MAX_SAVED_ITEMS }, (_, i) => ({
    ...sampleVideo,
    tweet_url: `https://x.com/u/status/${i + 100}`,
    saved_at: '2026-12-01T00:00:00.000Z',
  }));
  const capped = addSavedItem(full, sampleAlbum, '2026-12-30T00:03:00.000Z');
  assert.equal(capped.length, MAX_SAVED_ITEMS);
  assert.equal(capped[0].tweet_url, sampleAlbum.tweet_url);
});

test('filterSavedItems filters by type, collection membership, and search query', () => {
  const saved = addSavedItem(
    addSavedItem([], sampleVideo, '2026-12-30T00:00:00.000Z'),
    sampleAlbum,
    '2026-12-30T00:01:00.000Z'
  );
  const cols = setCollectionMembership(
    createCollection([], 'Favorites', 'col-1', '2026-12-30T00:00:00.000Z'),
    'col-1',
    sampleVideo.tweet_url,
    true
  );

  assert.equal(filterSavedItems(saved, { type: 'video' }).length, 1);
  assert.equal(filterSavedItems(saved, { type: 'photo' }).length, 1);
  assert.equal(filterSavedItems(saved, { query: 'ALICE' }).length, 1);
  assert.equal(filterSavedItems(saved, { query: 'sunset' }).length, 1);
  assert.equal(filterSavedItems(saved, { collectionId: 'col-1', collections: cols }).length, 1);
  assert.equal(filterSavedItems(saved, { collectionId: 'missing', collections: cols }).length, 0);
});

test('removeSavedItem removes item and scrubs it from every collection', () => {
  const saved = addSavedItem(
    addSavedItem([], sampleVideo, '2026-12-30T00:00:00.000Z'),
    sampleAlbum,
    '2026-12-30T00:01:00.000Z'
  );
  let cols = createCollection([], 'One', 'c1', '2026-12-30T00:00:00.000Z');
  cols = setCollectionMembership(cols, 'c1', sampleVideo.tweet_url, true);
  cols = setCollectionMembership(cols, 'c1', sampleAlbum.tweet_url, true);

  const result = removeSavedItem(saved, cols, sampleVideo.tweet_url);
  assert.equal(result.saved.length, 1);
  assert.deepEqual(result.collections[0].tweet_urls, [sampleAlbum.tweet_url]);
});

test('collection create, rename, delete, and membership toggling work cleanly', () => {
  let cols = createCollection([], '  Weekend  ', 'c1', '2026-12-30T00:00:00.000Z');
  assert.equal(cols[0].name, 'Weekend');
  assert.throws(() => createCollection(cols, '   ', 'c2'));

  cols = renameCollection(cols, 'c1', '  Top Picks ');
  assert.equal(cols[0].name, 'Top Picks');

  cols = setCollectionMembership(cols, 'c1', sampleVideo.tweet_url, true);
  cols = setCollectionMembership(cols, 'c1', sampleVideo.tweet_url, true);
  assert.deepEqual(cols[0].tweet_urls, [sampleVideo.tweet_url]);

  cols = setCollectionMembership(cols, 'c1', sampleVideo.tweet_url, false);
  assert.deepEqual(cols[0].tweet_urls, []);

  cols = deleteCollection(cols, 'c1');
  assert.equal(cols.length, 0);
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd web && node --test src/lib/library.test.mjs`
Expected: FAIL with `ERR_MODULE_NOT_FOUND` for `./library.ts`.

- [ ] **Step 3: Update `web/src/lib/types.ts` and implement `auth.ts` and `library.ts`**

Update `web/src/lib/types.ts`:

```typescript
export interface MediaItem {
  tweet_url: string;
  text: string;
  screen_name?: string;
  type: 'video' | 'photo' | 'album';
  url: string;
  urls?: string[];
  width?: number;
  height?: number;
  duration_millis?: number;
  source_list?: string;
  source_list_num?: string;
}

export interface SavedItem extends MediaItem {
  saved_at: string;
}

export interface MediaCollection {
  id: string;
  name: string;
  created_at: string;
  tweet_urls: string[];
}

export interface BotStats {
  loved: number;
  skipped: number;
}
```

Create `web/src/lib/auth.ts`:

```typescript
import { timingSafeEqual } from 'node:crypto';
import { NextRequest, NextResponse } from 'next/server';

export function isAuthEnabled(): boolean {
  return Boolean(process.env.API_SECRET && process.env.API_SECRET.trim().length > 0);
}

export function requireAuth(req: NextRequest): NextResponse | null {
  const expected = process.env.API_SECRET?.trim();
  if (!expected) {
    return null;
  }

  const header = req.headers.get('authorization') || '';
  const match = header.match(/^Bearer\s+(.+)$/i);
  const provided = match?.[1]?.trim() || '';

  const expectedBuf = Buffer.from(expected, 'utf8');
  const providedBuf = Buffer.from(provided, 'utf8');

  if (
    expectedBuf.length !== providedBuf.length ||
    !timingSafeEqual(expectedBuf, providedBuf)
  ) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
  }

  return null;
}
```

Create `web/src/lib/library.ts` (uses only `import type` and erasable TS so Node 24 runs it directly):

```typescript
import type { MediaItem, SavedItem, MediaCollection } from './types';

export const MAX_SAVED_ITEMS = 5000;

export interface SavedFilterOptions {
  type?: 'all' | 'video' | 'photo';
  query?: string;
  collectionId?: string;
  collections?: MediaCollection[];
}

export function addSavedItem(
  saved: SavedItem[],
  item: MediaItem,
  savedAt: string = new Date().toISOString()
): SavedItem[] {
  const entry: SavedItem = {
    tweet_url: item.tweet_url,
    text: item.text || '',
    screen_name: item.screen_name,
    type: item.type,
    url: item.url,
    urls: item.urls,
    width: item.width,
    height: item.height,
    duration_millis: item.duration_millis,
    source_list: item.source_list,
    source_list_num: item.source_list_num,
    saved_at: savedAt,
  };
  const rest = saved.filter(existing => existing.tweet_url !== item.tweet_url);
  return [entry, ...rest].slice(0, MAX_SAVED_ITEMS);
}

export function removeSavedItem(
  saved: SavedItem[],
  collections: MediaCollection[],
  tweetUrl: string
): { saved: SavedItem[]; collections: MediaCollection[] } {
  return {
    saved: saved.filter(item => item.tweet_url !== tweetUrl),
    collections: collections.map(col => ({
      ...col,
      tweet_urls: col.tweet_urls.filter(url => url !== tweetUrl),
    })),
  };
}

export function filterSavedItems(
  saved: SavedItem[],
  options: SavedFilterOptions
): SavedItem[] {
  const type = options.type || 'all';
  const query = (options.query || '').trim().toLowerCase();
  const collectionId = options.collectionId?.trim();

  let allowedUrls: Set<string> | null = null;
  if (collectionId) {
    const col = (options.collections || []).find(c => c.id === collectionId);
    allowedUrls = new Set(col ? col.tweet_urls : []);
  }

  return saved.filter(item => {
    if (allowedUrls && !allowedUrls.has(item.tweet_url)) {
      return false;
    }
    if (type === 'video' && item.type !== 'video') {
      return false;
    }
    if (type === 'photo' && item.type !== 'photo' && item.type !== 'album') {
      return false;
    }
    if (query) {
      const author = (item.screen_name || '').toLowerCase();
      const text = (item.text || '').toLowerCase();
      if (!author.includes(query) && !text.includes(query)) {
        return false;
      }
    }
    return true;
  });
}

export function createCollection(
  collections: MediaCollection[],
  name: string,
  id: string = crypto.randomUUID(),
  createdAt: string = new Date().toISOString()
): MediaCollection[] {
  const trimmed = name.trim().slice(0, 80);
  if (!trimmed) {
    throw new Error('Collection name is required');
  }
  const col: MediaCollection = {
    id,
    name: trimmed,
    created_at: createdAt,
    tweet_urls: [],
  };
  return [col, ...collections];
}

export function renameCollection(
  collections: MediaCollection[],
  id: string,
  name: string
): MediaCollection[] {
  const trimmed = name.trim().slice(0, 80);
  if (!trimmed) {
    throw new Error('Collection name is required');
  }
  return collections.map(col => (col.id === id ? { ...col, name: trimmed } : col));
}

export function deleteCollection(
  collections: MediaCollection[],
  id: string
): MediaCollection[] {
  return collections.filter(col => col.id !== id);
}

export function setCollectionMembership(
  collections: MediaCollection[],
  collectionId: string,
  tweetUrl: string,
  included: boolean
): MediaCollection[] {
  return collections.map(col => {
    if (col.id !== collectionId) return col;
    const without = col.tweet_urls.filter(url => url !== tweetUrl);
    return {
      ...col,
      tweet_urls: included ? [tweetUrl, ...without] : without,
    };
  });
}
```

- [ ] **Step 4: Run unit tests and TypeScript check**

Run: `cd web && node --test src/lib/library.test.mjs && npx tsc --noEmit`
Expected: All 4 tests PASS, `tsc --noEmit` exits 0.

- [ ] **Step 5: Commit**

```bash
git add web/src/lib/types.ts web/src/lib/auth.ts web/src/lib/library.ts web/src/lib/library.test.mjs
git commit -m "feat(web): add saved likes/collections helpers and optional API_SECRET auth"
```

---

### Task 2: Persist Saved Likes & Add `/api/saved` and `/api/collections`

**Files:**
- Modify: `web/src/app/api/queue/route.ts`
- Modify: `web/src/app/api/action/route.ts`
- Modify: `web/src/app/api/list/route.ts`
- Modify: `web/src/app/api/proxy/route.ts`
- Create: `web/src/app/api/saved/route.ts`
- Create: `web/src/app/api/collections/route.ts`
- Modify: `web/.env.example`

**Interfaces:**
- Consumes: `requireAuth`, `isAuthEnabled` from `@/lib/auth`; `addSavedItem`, `removeSavedItem`, `filterSavedItems`, `createCollection`, `renameCollection`, `deleteCollection`, `setCollectionMembership` from `@/lib/library`; `SavedItem`, `MediaCollection`, `MediaItem`, `BotStats` from `@/lib/types`
- Produces HTTP API:
  - `GET /api/queue?limit=30&offset=0` -> `{ queue, stats, media_filter, mediaFilter, active_list, list1_url, list2_url, totalCount, hasMore, fromCache }`
  - `POST /api/action` -> body `{ action: 'like' | 'skip' | 'undo', tweetUrl?, item?, previousAction? }` -> `{ success, remainingCount }`
  - `POST /api/list` -> body `{ active_list?, list1_url?, list2_url? }` -> `{ success, active_list }`
  - `GET /api/proxy?url=<https://*.twimg.com/...>` -> streamed bytes with range support
  - `GET /api/saved?limit=30&offset=0&type=all|video|photo&q=&collectionId=` -> `{ items, collections, totalCount, hasMore }`
  - `DELETE /api/saved?tweetUrl=<url>` -> `{ success, totalCount }`
  - `GET /api/collections` -> `{ collections }`
  - `POST /api/collections` -> body `{ name }` -> `{ collection, collections }`
  - `PATCH /api/collections` -> body `{ id, name?, tweetUrl?, included? }` -> `{ collections }`
  - `DELETE /api/collections?id=<id>` -> `{ collections }`

- [ ] **Step 1: Add auth guard and private cache header to `queue`, `list`, and `proxy`**

In `web/src/app/api/queue/route.ts`, add import:

```typescript
import { isAuthEnabled, requireAuth } from '@/lib/auth';
```

At the top of `GET(req: NextRequest)` (before `try {`), add:

```typescript
  const authError = requireAuth(req);
  if (authError) return authError;
  const cacheControl = isAuthEnabled()
    ? 'private, no-store'
    : 'public, s-maxage=3, stale-while-revalidate=15';
```

Replace both `'Cache-Control': 'public, s-maxage=3, stale-while-revalidate=15'` literals with `'Cache-Control': cacheControl`.

In `web/src/app/api/list/route.ts`, add import `import { requireAuth } from '@/lib/auth';` and at the top of `POST(req: NextRequest)`:

```typescript
  const authError = requireAuth(req);
  if (authError) return authError;
```

In `web/src/app/api/proxy/route.ts`, add import `import { isAuthEnabled, requireAuth } from '@/lib/auth';`, at the top of `GET(req: NextRequest)`:

```typescript
  const authError = requireAuth(req);
  if (authError) return authError;
```

And replace the `Cache-Control` line with:

```typescript
    responseHeaders.set(
      'Cache-Control',
      isAuthEnabled()
        ? 'private, max-age=86400'
        : 'public, max-age=86400, s-maxage=86400, stale-while-revalidate=604800'
    );
```

- [ ] **Step 2: Update `web/src/app/api/action/route.ts` to persist `saved_likes` and support undo**

Add imports:

```typescript
import { SavedItem, MediaCollection } from '@/lib/types';
import { addSavedItem, removeSavedItem } from '@/lib/library';
import { requireAuth } from '@/lib/auth';
```

At the top of `POST(req: NextRequest)`:

```typescript
  const authError = requireAuth(req);
  if (authError) return authError;
```

Fetch `saved_likes` and `collections` alongside `queue` and `bot_stats`:

```typescript
    const [qRec, sRec, savedRec, colRec] = await Promise.all([
      store.getRecord('queue'),
      store.getRecord('bot_stats'),
      store.getRecord('saved_likes'),
      store.getRecord('collections'),
    ]);

    let queue = (qRec?.value as unknown as MediaItem[]) || [];
    let stats = (sRec?.value as unknown as BotStats) || { loved: 0, skipped: 0 };
    let savedLikes = (savedRec?.value as unknown as SavedItem[]) || [];
    let collections = (colRec?.value as unknown as MediaCollection[]) || [];
```

In the `action === 'undo'` block, when `previousAction === 'like'`, also remove from `saved_likes` and `collections`:

```typescript
      if (previousAction === 'like') {
        stats.loved = Math.max(0, (stats.loved || 0) - 1);
        const updated = removeSavedItem(savedLikes, collections, undoItem.tweet_url);
        savedLikes = updated.saved;
        collections = updated.collections;
      } else {
        stats.skipped = Math.max(0, (stats.skipped || 0) - 1);
      }

      invalidateQueueCache();

      const writes = [
        store.setRecord({ key: 'queue', value: queue as any }),
        store.setRecord({ key: 'bot_stats', value: stats as any }),
      ];
      if (previousAction === 'like') {
        writes.push(store.setRecord({ key: 'saved_likes', value: savedLikes as any }));
        writes.push(store.setRecord({ key: 'collections', value: collections as any }));
      }
      await Promise.all(writes);
```

In the `action === 'like'` block (before `invalidateQueueCache()`), add:

```typescript
      savedLikes = addSavedItem(savedLikes, item);
```

And in the final `Promise.all` writes after `queue.splice(itemIndex, 1)`:

```typescript
    const writes = [
      store.setRecord({ key: 'queue', value: queue as any }),
      store.setRecord({ key: 'bot_stats', value: stats as any }),
    ];
    if (action === 'like') {
      writes.push(store.setRecord({ key: 'saved_likes', value: savedLikes as any }));
    }
    await Promise.all(writes);
```

- [ ] **Step 3: Create `web/src/app/api/saved/route.ts`**

```typescript
import { NextRequest, NextResponse } from 'next/server';
import { getStoreClient } from '@/lib/apify';
import { requireAuth } from '@/lib/auth';
import { filterSavedItems, removeSavedItem } from '@/lib/library';
import { MediaCollection, SavedItem } from '@/lib/types';

export const dynamic = 'force-dynamic';

export async function GET(req: NextRequest) {
  const authError = requireAuth(req);
  if (authError) return authError;

  try {
    const { searchParams } = new URL(req.url);
    const limit = Math.min(100, Math.max(1, parseInt(searchParams.get('limit') || '30', 10)));
    const offset = Math.max(0, parseInt(searchParams.get('offset') || '0', 10));
    const rawType = searchParams.get('type') || 'all';
    const type: 'all' | 'video' | 'photo' =
      rawType === 'video' || rawType === 'photo' ? rawType : 'all';
    const query = searchParams.get('q') || '';
    const collectionId = searchParams.get('collectionId') || undefined;

    const store = await getStoreClient();
    const [savedRec, colRec] = await Promise.all([
      store.getRecord('saved_likes'),
      store.getRecord('collections'),
    ]);

    const saved = (savedRec?.value as unknown as SavedItem[]) || [];
    const collections = (colRec?.value as unknown as MediaCollection[]) || [];

    const filtered = filterSavedItems(saved, { type, query, collectionId, collections });
    const paged = filtered.slice(offset, offset + limit);

    return NextResponse.json(
      {
        items: paged,
        collections,
        totalCount: filtered.length,
        hasMore: offset + limit < filtered.length,
      },
      { headers: { 'Cache-Control': 'private, no-store' } }
    );
  } catch (err: any) {
    return NextResponse.json({ error: err.message }, { status: 500 });
  }
}

export async function DELETE(req: NextRequest) {
  const authError = requireAuth(req);
  if (authError) return authError;

  try {
    const tweetUrl = new URL(req.url).searchParams.get('tweetUrl') || '';
    if (!tweetUrl) {
      return NextResponse.json({ error: 'Missing tweetUrl' }, { status: 400 });
    }

    const store = await getStoreClient();
    const [savedRec, colRec] = await Promise.all([
      store.getRecord('saved_likes'),
      store.getRecord('collections'),
    ]);

    const saved = (savedRec?.value as unknown as SavedItem[]) || [];
    const collections = (colRec?.value as unknown as MediaCollection[]) || [];
    const updated = removeSavedItem(saved, collections, tweetUrl);

    await Promise.all([
      store.setRecord({ key: 'saved_likes', value: updated.saved as any }),
      store.setRecord({ key: 'collections', value: updated.collections as any }),
    ]);

    return NextResponse.json({ success: true, totalCount: updated.saved.length });
  } catch (err: any) {
    return NextResponse.json({ error: err.message }, { status: 500 });
  }
}
```

- [ ] **Step 4: Create `web/src/app/api/collections/route.ts` and update `web/.env.example`**

Create `web/src/app/api/collections/route.ts`:

```typescript
import { NextRequest, NextResponse } from 'next/server';
import { getStoreClient } from '@/lib/apify';
import { requireAuth } from '@/lib/auth';
import {
  createCollection,
  deleteCollection,
  renameCollection,
  setCollectionMembership,
} from '@/lib/library';
import { MediaCollection } from '@/lib/types';

export const dynamic = 'force-dynamic';

export async function GET(req: NextRequest) {
  const authError = requireAuth(req);
  if (authError) return authError;

  try {
    const store = await getStoreClient();
    const colRec = await store.getRecord('collections');
    const collections = (colRec?.value as unknown as MediaCollection[]) || [];
    return NextResponse.json(
      { collections },
      { headers: { 'Cache-Control': 'private, no-store' } }
    );
  } catch (err: any) {
    return NextResponse.json({ error: err.message }, { status: 500 });
  }
}

export async function POST(req: NextRequest) {
  const authError = requireAuth(req);
  if (authError) return authError;

  try {
    const { name } = await req.json();
    if (typeof name !== 'string' || !name.trim()) {
      return NextResponse.json({ error: 'Collection name is required' }, { status: 400 });
    }

    const store = await getStoreClient();
    const colRec = await store.getRecord('collections');
    const existing = (colRec?.value as unknown as MediaCollection[]) || [];
    const collections = createCollection(existing, name);

    await store.setRecord({ key: 'collections', value: collections as any });
    return NextResponse.json({ collection: collections[0], collections }, { status: 201 });
  } catch (err: any) {
    return NextResponse.json({ error: err.message }, { status: 500 });
  }
}

export async function PATCH(req: NextRequest) {
  const authError = requireAuth(req);
  if (authError) return authError;

  try {
    const { id, name, tweetUrl, included } = await req.json();
    if (typeof id !== 'string' || !id) {
      return NextResponse.json({ error: 'Missing collection id' }, { status: 400 });
    }

    const store = await getStoreClient();
    const colRec = await store.getRecord('collections');
    let collections = (colRec?.value as unknown as MediaCollection[]) || [];

    if (!collections.some(c => c.id === id)) {
      return NextResponse.json({ error: 'Collection not found' }, { status: 404 });
    }

    if (typeof name === 'string') {
      collections = renameCollection(collections, id, name);
    }
    if (typeof tweetUrl === 'string' && tweetUrl && typeof included === 'boolean') {
      collections = setCollectionMembership(collections, id, tweetUrl, included);
    }

    await store.setRecord({ key: 'collections', value: collections as any });
    return NextResponse.json({ collections });
  } catch (err: any) {
    return NextResponse.json({ error: err.message }, { status: 500 });
  }
}

export async function DELETE(req: NextRequest) {
  const authError = requireAuth(req);
  if (authError) return authError;

  try {
    const id = new URL(req.url).searchParams.get('id') || '';
    if (!id) {
      return NextResponse.json({ error: 'Missing collection id' }, { status: 400 });
    }

    const store = await getStoreClient();
    const colRec = await store.getRecord('collections');
    const existing = (colRec?.value as unknown as MediaCollection[]) || [];
    const collections = deleteCollection(existing, id);

    await store.setRecord({ key: 'collections', value: collections as any });
    return NextResponse.json({ collections });
  } catch (err: any) {
    return NextResponse.json({ error: err.message }, { status: 500 });
  }
}
```

Append to `web/.env.example`:

```dotenv
# Optional Bearer token required by all /api/* routes when set (recommended for the iOS app)
API_SECRET=
```

- [ ] **Step 5: Verify TypeScript and Next.js production build**

Run: `cd web && node --test src/lib/library.test.mjs && npx tsc --noEmit && npm run build`
Expected: Unit tests PASS, `tsc --noEmit` exits 0, Next.js build succeeds listing `/api/saved` and `/api/collections`.

- [ ] **Step 6: Commit**

```bash
git add web/src/app/api/queue/route.ts web/src/app/api/action/route.ts web/src/app/api/list/route.ts web/src/app/api/proxy/route.ts web/src/app/api/saved/route.ts web/src/app/api/collections/route.ts web/.env.example
git commit -m "feat(web): persist saved_likes and add /api/saved and /api/collections routes"
```

---

### Task 3: Sync Telegram Bot Likes to `saved_likes`

**Files:**
- Modify: `bot.py:52-65`
- Modify: `bot.py:1412-1440`

**Interfaces:**
- Produces in `bot.py`: `_merge_saved_like(saved_list, item, saved_at=None) -> list`, `_sync_append_saved_like(item) -> None`
- Consumes: existing `store_client`, `_storage_executor`, `_sync_set_records`

- [ ] **Step 1: Add `_merge_saved_like` and `_sync_append_saved_like` right after `_sync_set_records` in `bot.py`**

```python
def _merge_saved_like(saved_list, item, saved_at=None):
    from datetime import datetime, timezone
    tweet_url = item.get("tweet_url")
    if not tweet_url:
        return list(saved_list or [])
    entry = {
        "tweet_url": tweet_url,
        "text": str(item.get("text") or "")[:800],
        "screen_name": item.get("screen_name"),
        "type": item.get("type") if item.get("type") in ("video", "photo", "album") else "photo",
        "url": str(item.get("url") or ""),
        "urls": list(item["urls"]) if isinstance(item.get("urls"), list) else None,
        "width": item.get("width"),
        "height": item.get("height"),
        "duration_millis": item.get("duration_millis"),
        "source_list": item.get("source_list"),
        "source_list_num": item.get("source_list_num"),
        "saved_at": saved_at or datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
    }
    entry = {k: v for k, v in entry.items() if v is not None}
    rest = [x for x in (saved_list or []) if isinstance(x, dict) and x.get("tweet_url") != tweet_url]
    return [entry, *rest][:5000]

def _sync_append_saved_like(item):
    if not store_client or not isinstance(item, dict) or not item.get("tweet_url"):
        return
    try:
        rec = store_client.get_record("saved_likes")
        current = rec.get("value") if rec and isinstance(rec.get("value"), list) else []
        updated = _merge_saved_like(current, item)
        _sync_set_records({"saved_likes": updated})
    except Exception as e:
        print(f"Error appending saved_like to KV store: {e}")
```

- [ ] **Step 2: Hook `_sync_append_saved_like` into `_do_like_transfer` in `bot.py`**

Inside `finally:` under `if copy_success:` (right after `await cleanup_reviewed_message(query, "like")`), add:

```python
                        if item:
                            _storage_executor.submit(_sync_append_saved_like, dict(item))
```

- [ ] **Step 3: Syntax-check and smoke-test `_merge_saved_like`**

Run: `python -m py_compile bot.py && python -c "import ast, pathlib; src = pathlib.Path('bot.py').read_text(encoding='utf-8'); ns = {}; mod = ast.parse(src); fn = [n for n in mod.body if getattr(n, 'name', '') == '_merge_saved_like'][0]; exec(compile(ast.Module(body=[fn], type_ignores=[]), 'bot.py', 'exec'), ns); r = ns['_merge_saved_like']([{'tweet_url': 'a'}], {'tweet_url': 'b', 'type': 'video', 'url': 'https://v.twimg.com/1.mp4'}, '2026-12-30T00:00:00Z'); assert len(r) == 2 and r[0]['tweet_url'] == 'b' and r[0]['saved_at'] == '2026-12-30T00:00:00Z'; r2 = ns['_merge_saved_like'](r, {'tweet_url': 'a', 'type': 'photo', 'url': 'https://p.twimg.com/2.jpg'}, '2026-12-30T00:01:00Z'); assert len(r2) == 2 and r2[0]['tweet_url'] == 'a'; print('OK')" `
Expected: `OK` with exit code 0.

- [ ] **Step 4: Commit**

```bash
git add bot.py
git commit -m "feat(bot): mirror Telegram likes into Apify saved_likes"
```

---

### Task 4: `CurationCore` Swift Package (Models, API Client & Serialized `ActionQueue`)

**Files:**
- Create: `ios/CurationCore/Package.swift`
- Create: `ios/CurationCore/Sources/CurationCore/Models.swift`
- Create: `ios/CurationCore/Sources/CurationCore/APIClient.swift`
- Create: `ios/CurationCore/Sources/CurationCore/ActionQueue.swift`
- Create: `ios/CurationCore/Tests/CurationCoreTests/CurationCoreTests.swift`

**Interfaces:**
- Produces:
  - `MediaType` (`.video`, `.photo`, `.album`)
  - `MediaItem` (`Codable`, `Identifiable`, `Hashable`, `Sendable`): `id` (= `tweetURL`), `tweetURL`, `text`, `screenName`, `type`, `url`, `urls`, `width`, `height`, `durationMillis`, `sourceList`, `sourceListNum`, `albumURLs`, `videoURLs`, `authorHandle`, `durationLabel`, `resolutionLabel`
  - `SavedItem` (`Codable`, `Identifiable`, `Hashable`, `Sendable`): all `MediaItem` fields + `savedAt`, `asMediaItem`
  - `MediaCollection` (`Codable`, `Identifiable`, `Hashable`, `Sendable`): `id`, `name`, `createdAt`, `tweetURLs`
  - `MediaURLHelper.optimizedImageURL(_:name:)`, `MediaURLHelper.proxyURL(baseURL:target:)`
  - `APIClient` (`Sendable`): `fetchQueue(limit:offset:)`, `sendAction(_:tweetURL:item:previousAction:)`, `switchList(_:)`, `fetchSaved(limit:offset:type:query:collectionId:)`, `deleteSaved(tweetURL:)`, `fetchCollections()`, `createCollection(name:)`, `updateCollection(id:name:tweetURL:included:)`, `deleteCollection(id:)`, `makeRequest(path:queryItems:method:body:)`
  - `ActionQueue` (`actor`): `enqueue(action:item:)`, `enqueueUndo(item:previousAction:)`, `pendingCount`, `onError`

- [ ] **Step 1: Create `ios/CurationCore/Package.swift`**

```swift
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CurationCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "CurationCore", targets: ["CurationCore"]),
    ],
    targets: [
        .target(name: "CurationCore"),
        .testTarget(
            name: "CurationCoreTests",
            dependencies: ["CurationCore"]
        ),
    ]
)
```

- [ ] **Step 2: Create `ios/CurationCore/Sources/CurationCore/Models.swift`**

```swift
import Foundation

public enum MediaType: String, Codable, Sendable {
    case video
    case photo
    case album
}

public enum MediaFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case video
    case photo

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .all: return "All"
        case .video: return "Videos"
        case .photo: return "Photos"
        }
    }
}

public struct MediaItem: Codable, Identifiable, Hashable, Sendable {
    public let tweetURL: String
    public let text: String
    public let screenName: String?
    public let type: MediaType
    public let url: String
    public let urls: [String]?
    public let width: Int?
    public let height: Int?
    public let durationMillis: Int?
    public let sourceList: String?
    public let sourceListNum: String?

    public var id: String { tweetURL }

    public enum CodingKeys: String, CodingKey {
        case tweetURL = "tweet_url"
        case text
        case screenName = "screen_name"
        case type
        case url
        case urls
        case width
        case height
        case durationMillis = "duration_millis"
        case sourceList = "source_list"
        case sourceListNum = "source_list_num"
    }

    public init(
        tweetURL: String,
        text: String,
        screenName: String? = nil,
        type: MediaType,
        url: String,
        urls: [String]? = nil,
        width: Int? = nil,
        height: Int? = nil,
        durationMillis: Int? = nil,
        sourceList: String? = nil,
        sourceListNum: String? = nil
    ) {
        self.tweetURL = tweetURL
        self.text = text
        self.screenName = screenName
        self.type = type
        self.url = url
        self.urls = urls
        self.width = width
        self.height = height
        self.durationMillis = durationMillis
        self.sourceList = sourceList
        self.sourceListNum = sourceListNum
    }

    public var isAlbum: Bool {
        type == .album || (type == .photo && (urls?.count ?? 0) > 1)
    }

    public var albumURLs: [String] {
        if let urls, !urls.isEmpty { return urls }
        return [url]
    }

    public var videoURLs: [String] {
        if let urls, !urls.isEmpty { return urls }
        return [url]
    }

    public var authorHandle: String {
        if let screenName, !screenName.isEmpty, screenName != "unknown", screenName != "i" {
            return "@\(screenName)"
        }
        let parts = tweetURL.split(separator: "/").map(String.init)
        if parts.count >= 4, parts[2] != "unknown", parts[2] != "i" {
            return "@\(parts[2])"
        }
        return "View Tweet"
    }

    public var durationLabel: String? {
        guard let millis = durationMillis, millis > 0 else { return nil }
        let totalSeconds = Int((Double(millis) / 1000.0).rounded())
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    public var resolutionLabel: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(min(width, height))p"
    }
}

public struct SavedItem: Codable, Identifiable, Hashable, Sendable {
    public let tweetURL: String
    public let text: String
    public let screenName: String?
    public let type: MediaType
    public let url: String
    public let urls: [String]?
    public let width: Int?
    public let height: Int?
    public let durationMillis: Int?
    public let sourceList: String?
    public let sourceListNum: String?
    public let savedAt: String

    public var id: String { tweetURL }

    public enum CodingKeys: String, CodingKey {
        case tweetURL = "tweet_url"
        case text
        case screenName = "screen_name"
        case type
        case url
        case urls
        case width
        case height
        case durationMillis = "duration_millis"
        case sourceList = "source_list"
        case sourceListNum = "source_list_num"
        case savedAt = "saved_at"
    }

    public var asMediaItem: MediaItem {
        MediaItem(
            tweetURL: tweetURL,
            text: text,
            screenName: screenName,
            type: type,
            url: url,
            urls: urls,
            width: width,
            height: height,
            durationMillis: durationMillis,
            sourceList: sourceList,
            sourceListNum: sourceListNum
        )
    }
}

public struct MediaCollection: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let createdAt: String
    public let tweetURLs: [String]

    public enum CodingKeys: String, CodingKey {
        case id
        case name
        case createdAt = "created_at"
        case tweetURLs = "tweet_urls"
    }
}

public struct BotStats: Codable, Hashable, Sendable {
    public let loved: Int
    public let skipped: Int
}

public struct QueueResponse: Codable, Sendable {
    public let queue: [MediaItem]
    public let stats: BotStats
    public let activeList: String
    public let totalCount: Int
    public let hasMore: Bool

    public enum CodingKeys: String, CodingKey {
        case queue
        case stats
        case activeList = "active_list"
        case totalCount
        case hasMore
    }
}

public struct ActionResponse: Codable, Sendable {
    public let success: Bool
    public let remainingCount: Int
}

public struct SavedResponse: Codable, Sendable {
    public let items: [SavedItem]
    public let collections: [MediaCollection]
    public let totalCount: Int
    public let hasMore: Bool
}

public struct CollectionsResponse: Codable, Sendable {
    public let collections: [MediaCollection]
}

public struct CreateCollectionResponse: Codable, Sendable {
    public let collection: MediaCollection
    public let collections: [MediaCollection]
}

public enum MediaURLHelper {
    public static let browserUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    public static let twitterReferer = "https://twitter.com/"

    public static func optimizedImageURL(_ raw: String, size: String = "large") -> String {
        guard let url = URL(string: raw),
              let host = url.host?.lowercased(),
              host.contains("pbs.twimg.com"),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return raw }

        var items = comps.queryItems ?? []
        func upsert(_ name: String, _ value: String) {
            if let idx = items.firstIndex(where: { $0.name == name }) {
                items[idx].value = value
            } else {
                items.append(URLQueryItem(name: name, value: value))
            }
        }

        if items.contains(where: { $0.name == "format" }) {
            upsert("format", "jpg")
            upsert("name", size)
        } else {
            let extMatch = comps.path.lowercased()
            if extMatch.hasSuffix(".jpg") || extMatch.hasSuffix(".jpeg") || extMatch.hasSuffix(".png") {
                comps.path = (comps.path as NSString).deletingPathExtension
                upsert("format", "jpg")
                upsert("name", size)
            }
        }
        comps.queryItems = items.isEmpty ? nil : items
        return comps.url?.absoluteString ?? raw
    }

    public static func proxyURL(baseURL: URL, target: String) -> URL? {
        var comps = URLComponents(
            url: baseURL.appendingPathComponent("api/proxy"),
            resolvingAgainstBaseURL: false
        )
        comps?.queryItems = [URLQueryItem(name: "url", value: target)]
        return comps?.url
    }

    public static func normalizeBaseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard var comps = URLComponents(string: withScheme),
              let scheme = comps.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              comps.host != nil
        else { return nil }
        while comps.path.hasSuffix("/") {
            comps.path.removeLast()
        }
        return comps.url
    }
}
```

- [ ] **Step 3: Create `ios/CurationCore/Sources/CurationCore/APIClient.swift`**

```swift
import Foundation

public enum APIError: LocalizedError, Sendable {
    case invalidBaseURL
    case httpError(statusCode: Int, message: String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "Please set a valid backend URL in Settings."
        case let .httpError(code, message):
            return message.isEmpty ? "Server returned HTTP \(code)." : message
        case let .decodingError(detail):
            return "Could not decode server response: \(detail)"
        }
    }
}

public enum SwipeAction: String, Codable, Sendable {
    case like
    case skip
}

public struct APIClient: Sendable {
    public let baseURL: URL
    public let apiToken: String?
    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    public init(baseURL: URL, apiToken: String? = nil, session: URLSession = .shared) {
        self.baseURL = baseURL
        let trimmed = apiToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiToken = (trimmed?.isEmpty ?? true) ? nil : trimmed
        self.session = session
    }

    public func authHeaders() -> [String: String] {
        guard let apiToken else { return [:] }
        return ["Authorization": "Bearer \(apiToken)"]
    }

    public func makeRequest(
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String = "GET",
        body: Data? = nil,
        timeout: TimeInterval = 20
    ) throws -> URLRequest {
        var comps = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        )
        if !queryItems.isEmpty {
            comps?.queryItems = queryItems
        }
        guard let url = comps?.url else { throw APIError.invalidBaseURL }

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if let apiToken {
            req.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        return req
    }

    private func perform<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.httpError(statusCode: 0, message: "No HTTP response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] ?? ""
            throw APIError.httpError(statusCode: http.statusCode, message: msg)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decodingError(error.localizedDescription)
        }
    }

    public func fetchQueue(limit: Int = 30, offset: Int = 0) async throws -> QueueResponse {
        let req = try makeRequest(
            path: "api/queue",
            queryItems: [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset)),
            ],
            timeout: 15
        )
        return try await perform(req, as: QueueResponse.self)
    }

    @discardableResult
    public func sendAction(_ action: SwipeAction, tweetURL: String) async throws -> ActionResponse {
        struct Payload: Encodable {
            let action: String
            let tweetUrl: String
        }
        let body = try encoder.encode(Payload(action: action.rawValue, tweetUrl: tweetURL))
        let req = try makeRequest(path: "api/action", method: "POST", body: body, timeout: 30)
        return try await perform(req, as: ActionResponse.self)
    }

    @discardableResult
    public func sendUndo(item: MediaItem, previousAction: SwipeAction) async throws -> ActionResponse {
        struct Payload: Encodable {
            let action: String
            let item: MediaItem
            let previousAction: String
        }
        let body = try encoder.encode(
            Payload(action: "undo", item: item, previousAction: previousAction.rawValue)
        )
        let req = try makeRequest(path: "api/action", method: "POST", body: body, timeout: 15)
        return try await perform(req, as: ActionResponse.self)
    }

    public func switchList(_ listNum: String) async throws {
        let body = try encoder.encode(["active_list": listNum])
        let req = try makeRequest(path: "api/list", method: "POST", body: body, timeout: 10)
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Failed to switch list.")
        }
    }

    public func fetchSaved(
        limit: Int = 60,
        offset: Int = 0,
        type: MediaFilter = .all,
        query: String = "",
        collectionId: String? = nil
    ) async throws -> SavedResponse {
        var items = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "type", value: type.rawValue),
        ]
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        if let collectionId, !collectionId.isEmpty {
            items.append(URLQueryItem(name: "collectionId", value: collectionId))
        }
        let req = try makeRequest(path: "api/saved", queryItems: items, timeout: 15)
        return try await perform(req, as: SavedResponse.self)
    }

    public func deleteSaved(tweetURL: String) async throws {
        let req = try makeRequest(
            path: "api/saved",
            queryItems: [URLQueryItem(name: "tweetUrl", value: tweetURL)],
            method: "DELETE",
            timeout: 15
        )
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Failed to remove saved item.")
        }
    }

    public func fetchCollections() async throws -> [MediaCollection] {
        let req = try makeRequest(path: "api/collections", timeout: 15)
        return try await perform(req, as: CollectionsResponse.self).collections
    }

    public func createCollection(name: String) async throws -> CreateCollectionResponse {
        let body = try encoder.encode(["name": name])
        let req = try makeRequest(path: "api/collections", method: "POST", body: body, timeout: 15)
        return try await perform(req, as: CreateCollectionResponse.self)
    }

    public func updateCollection(
        id: String,
        name: String? = nil,
        tweetURL: String? = nil,
        included: Bool? = nil
    ) async throws -> [MediaCollection] {
        struct Payload: Encodable {
            let id: String
            let name: String?
            let tweetUrl: String?
            let included: Bool?
        }
        let body = try encoder.encode(Payload(id: id, name: name, tweetUrl: tweetURL, included: included))
        let req = try makeRequest(path: "api/collections", method: "PATCH", body: body, timeout: 15)
        return try await perform(req, as: CollectionsResponse.self).collections
    }

    public func deleteCollection(id: String) async throws -> [MediaCollection] {
        let req = try makeRequest(
            path: "api/collections",
            queryItems: [URLQueryItem(name: "id", value: id)],
            method: "DELETE",
            timeout: 15
        )
        return try await perform(req, as: CollectionsResponse.self).collections
    }
}
```

- [ ] **Step 4: Create `ios/CurationCore/Sources/CurationCore/ActionQueue.swift`**

```swift
import Foundation

public actor ActionQueue {
    private enum Operation: Sendable {
        case swipe(SwipeAction, String)
        case undo(MediaItem, SwipeAction)
    }

    private let client: APIClient
    private let onFailure: (@Sendable (String) -> Void)?
    private var pending: [Operation] = []
    private var isDraining = false

    public init(client: APIClient, onFailure: (@Sendable (String) -> Void)? = nil) {
        self.client = client
        self.onFailure = onFailure
    }

    public var pendingCount: Int {
        pending.count + (isDraining ? 1 : 0)
    }

    public func enqueue(action: SwipeAction, tweetURL: String) {
        pending.append(.swipe(action, tweetURL))
        startDrainingIfNeeded()
    }

    public func enqueueUndo(item: MediaItem, previousAction: SwipeAction) {
        pending.append(.undo(item, previousAction))
        startDrainingIfNeeded()
    }

    public func waitUntilIdle() async {
        while isDraining || !pending.isEmpty {
            await Task.yield()
        }
    }

    private func startDrainingIfNeeded() {
        guard !isDraining else { return }
        isDraining = true
        Task {
            await drain()
        }
    }

    private func drain() async {
        while !pending.isEmpty {
            let op = pending.removeFirst()
            do {
                switch op {
                case let .swipe(action, tweetURL):
                    try await client.sendAction(action, tweetURL: tweetURL)
                case let .undo(item, previousAction):
                    try await client.sendUndo(item: item, previousAction: previousAction)
                }
            } catch {
                onFailure?(error.localizedDescription)
            }
        }
        isDraining = false
    }
}
```

- [ ] **Step 5: Write `ios/CurationCore/Tests/CurationCoreTests/CurationCoreTests.swift`**

```swift
import XCTest
@testable import CurationCore

final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    static var recordedRequests: [URLRequest] = []
    private static let lock = NSLock()

    static func reset() {
        lock.lock()
        recordedRequests = []
        handler = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.recordedRequests.append(request)
        let currentHandler = Self.handler
        Self.lock.unlock()

        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (resp, data) = try currentHandler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class CurationCoreTests: XCTestCase {
    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    func testOptimizedImageURLAndBaseURLNormalization() {
        let jpg = MediaURLHelper.optimizedImageURL("https://pbs.twimg.com/media/ABC123.jpg", size: "medium")
        XCTAssertTrue(jpg.contains("format=jpg"))
        XCTAssertTrue(jpg.contains("name=medium"))
        XCTAssertFalse(jpg.contains(".jpg?"))

        let base = MediaURLHelper.normalizeBaseURL("my-app.vercel.app/")
        XCTAssertEqual(base?.absoluteString, "https://my-app.vercel.app")

        let proxy = MediaURLHelper.proxyURL(baseURL: base!, target: "https://video.twimg.com/v.mp4")
        XCTAssertEqual(proxy?.host, "my-app.vercel.app")
        XCTAssertEqual(proxy?.path, "/api/proxy")
    }

    func testQueueDecodingAndAuthorHandle() throws {
        let json = """
        {
          "queue": [{
            "tweet_url": "https://x.com/alice/status/42",
            "text": "Hello",
            "type": "video",
            "url": "https://video.twimg.com/42.mp4",
            "width": 720,
            "height": 1280,
            "duration_millis": 65000
          }],
          "stats": { "loved": 3, "skipped": 1 },
          "active_list": "2",
          "totalCount": 1,
          "hasMore": false
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(QueueResponse.self, from: json)
        let item = decoded.queue[0]
        XCTAssertEqual(item.authorHandle, "@alice")
        XCTAssertEqual(item.durationLabel, "1:05")
        XCTAssertEqual(item.resolutionLabel, "720p")
        XCTAssertEqual(decoded.activeList, "2")
    }

    func testActionQueueSerializesFIFOAndAttachesBearerHeader() async {
        let expectation = XCTestExpectation(description: "Two actions recorded")
        var bodies: [String] = []
        MockURLProtocol.handler = { req in
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer secret-123")
            let bodyData: Data = {
                if let direct = req.httpBody { return direct }
                guard let stream = req.httpBodyStream else { return Data() }
                stream.open()
                defer { stream.close() }
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 1024)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count > 0 { data.append(buffer, count: count) } else { break }
                }
                return data
            }()
            bodies.append(String(decoding: bodyData, as: UTF8.self))
            if bodies.count == 2 { expectation.fulfill() }
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"success":true,"remainingCount":0}"#.data(using: .utf8)!)
        }

        let client = APIClient(
            baseURL: URL(string: "https://example.com")!,
            apiToken: "secret-123",
            session: makeSession()
        )
        let queue = ActionQueue(client: client)
        await queue.enqueue(action: .like, tweetURL: "https://x.com/a/status/1")
        await queue.enqueue(action: .skip, tweetURL: "https://x.com/a/status/2")
        await queue.waitUntilIdle()
        await fulfillment(of: [expectation], timeout: 2.0)

        XCTAssertEqual(bodies.count, 2)
        XCTAssertTrue(bodies[0].contains("status\\/1") || bodies[0].contains("status/1"))
        XCTAssertTrue(bodies[1].contains("status\\/2") || bodies[1].contains("status/2"))
    }
}
```

- [ ] **Step 6: Commit** (CI runs `swift test` in Task 9)

```bash
git add ios/CurationCore
git commit -m "feat(ios): add CurationCore Swift package with models, APIClient, and ActionQueue"
```

---

### Task 5: XcodeGen Spec, App Settings (Keychain) & Settings UI

**Files:**
- Create: `ios/project.yml`
- Create: `ios/CurationApp/Resources/Info.plist`
- Create: `ios/CurationApp/Storage/AppSettings.swift`
- Create: `ios/CurationApp/Views/SettingsView.swift`
- Create: `ios/CurationApp/CurationApp.swift`

**Interfaces:**
- Produces: `AppSettings` (`@Observable @MainActor`), `KeychainStore`, `SettingsView`, `CurationApp`
- Consumes: `APIClient`, `MediaURLHelper` from `CurationCore`

- [ ] **Step 1: Create `ios/project.yml`**

```yaml
name: CurationApp
options:
  bundleIdPrefix: com.curation
  deploymentTarget:
    iOS: "17.0"
  xcodeVersion: "16.0"
packages:
  CurationCore:
    path: CurationCore
targets:
  CurationApp:
    type: application
    platform: iOS
    deploymentTarget: "17.0"
    sources:
      - path: CurationApp
        excludes:
          - Resources/Info.plist
    info:
      path: CurationApp/Resources/Info.plist
    dependencies:
      - package: CurationCore
        product: CurationCore
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.curation.app
        PRODUCT_NAME: CurationApp
        MARKETING_VERSION: "1.0.0"
        CURRENT_PROJECT_VERSION: "1"
        SWIFT_VERSION: "5.9"
        CODE_SIGN_STYLE: Automatic
        TARGETED_DEVICE_FAMILY: "1"
        GENERATE_INFOPLIST_FILE: NO
        ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS: YES
```

- [ ] **Step 2: Create `ios/CurationApp/Resources/Info.plist`**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Curation</string>
    <key>CFBundleExecutable</key>
    <string>$(EXECUTABLE_NAME)</string>
    <key>CFBundleIdentifier</key>
    <string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$(PRODUCT_NAME)</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$(MARKETING_VERSION)</string>
    <key>CFBundleVersion</key>
    <string>$(CURRENT_PROJECT_VERSION)</string>
    <key>LSRequiresIPhoneOS</key>
    <true/>
    <key>UIApplicationSceneManifest</key>
    <dict>
        <key>UIApplicationSupportsMultipleScenes</key>
        <false/>
    </dict>
    <key>UILaunchScreen</key>
    <dict>
        <key>UIColorName</key>
        <string></string>
    </dict>
    <key>UISupportedInterfaceOrientations</key>
    <array>
        <string>UIInterfaceOrientationPortrait</string>
    </array>
    <key>UIUserInterfaceStyle</key>
    <string>Dark</string>
    <key>NSPhotoLibraryAddUsageDescription</key>
    <string>Save liked photos and videos to your Photos library when you choose Save.</string>
</dict>
</plist>
```

- [ ] **Step 3: Create `ios/CurationApp/Storage/AppSettings.swift`**

```swift
import Foundation
import Observation
import Security
import CurationCore

enum KeychainStore {
    private static let service = "com.curation.app"
    private static let account = "api_secret"

    static func readToken() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8)
        else { return "" }
        return token
    }

    static func saveToken(_ token: String) {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(baseQuery as CFDictionary)
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        var insert = baseQuery
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(insert as CFDictionary, nil)
    }
}

@Observable
@MainActor
final class AppSettings {
    private enum Keys {
        static let baseURL = "curation.baseURL"
        static let forceProxy = "curation.forceProxy"
        static let isMuted = "curation.isMuted"
    }

    var baseURLString: String {
        didSet { UserDefaults.standard.set(baseURLString, forKey: Keys.baseURL) }
    }

    var apiToken: String {
        didSet { KeychainStore.saveToken(apiToken) }
    }

    var forceProxy: Bool {
        didSet { UserDefaults.standard.set(forceProxy, forKey: Keys.forceProxy) }
    }

    var isMuted: Bool {
        didSet { UserDefaults.standard.set(isMuted, forKey: Keys.isMuted) }
    }

    var configVersion: Int = 0

    init() {
        self.baseURLString = UserDefaults.standard.string(forKey: Keys.baseURL) ?? ""
        self.apiToken = KeychainStore.readToken()
        self.forceProxy = UserDefaults.standard.bool(forKey: Keys.forceProxy)
        if UserDefaults.standard.object(forKey: Keys.isMuted) != nil {
            self.isMuted = UserDefaults.standard.bool(forKey: Keys.isMuted)
        } else {
            self.isMuted = true
        }
    }

    var normalizedBaseURL: URL? {
        MediaURLHelper.normalizeBaseURL(baseURLString)
    }

    var apiClient: APIClient? {
        guard let url = normalizedBaseURL else { return nil }
        return APIClient(baseURL: url, apiToken: apiToken)
    }

    func notifyConfigChanged() {
        configVersion &+= 1
    }
}
```

- [ ] **Step 4: Create `ios/CurationApp/Views/SettingsView.swift`**

```swift
import SwiftUI
import CurationCore

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var draftURL: String = ""
    @State private var draftToken: String = ""
    @State private var draftForceProxy: Bool = false
    @State private var testStatus: String?
    @State private var isTesting = false
    @State private var cacheBytes: Int = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("Backend Connection") {
                    TextField("https://your-app.vercel.app", text: $draftURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    SecureField("API Secret (optional, stored in Keychain)", text: $draftToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Toggle("Always route media through /api/proxy", isOn: $draftForceProxy)

                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            Text("Test Connection")
                            Spacer()
                            if isTesting { ProgressView() }
                        }
                    }
                    .disabled(isTesting)

                    if let testStatus {
                        Text(testStatus)
                            .font(.footnote)
                            .foregroundStyle(testStatus.hasPrefix("Connected") ? .green : .red)
                    }
                }

                Section("Storage & Cache") {
                    HStack {
                        Text("Image Cache")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: Int64(cacheBytes), countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                    Button("Clear Media Cache", role: .destructive) {
                        Task {
                            await ImagePipeline.shared.clearCache()
                            cacheBytes = await ImagePipeline.shared.diskUsageBytes()
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        settings.baseURLString = draftURL
                        settings.apiToken = draftToken
                        settings.forceProxy = draftForceProxy
                        settings.notifyConfigChanged()
                        dismiss()
                    }
                    .disabled(MediaURLHelper.normalizeBaseURL(draftURL) == nil)
                }
            }
            .onAppear {
                draftURL = settings.baseURLString
                draftToken = settings.apiToken
                draftForceProxy = settings.forceProxy
                Task { cacheBytes = await ImagePipeline.shared.diskUsageBytes() }
            }
        }
    }

    private func testConnection() async {
        guard let url = MediaURLHelper.normalizeBaseURL(draftURL) else {
            testStatus = "Enter a valid http(s) backend URL."
            return
        }
        isTesting = true
        testStatus = nil
        let start = CFAbsoluteTimeGetCurrent()
        do {
            let client = APIClient(baseURL: url, apiToken: draftToken)
            let res = try await client.fetchQueue(limit: 1, offset: 0)
            let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            testStatus = "Connected (\(ms) ms) • \(res.totalCount) items in queue"
        } catch {
            testStatus = error.localizedDescription
        }
        isTesting = false
    }
}
```

- [ ] **Step 5: Create `ios/CurationApp/CurationApp.swift`**

```swift
import AVFoundation
import SwiftUI

@main
struct CurationApp: App {
    @State private var settings = AppSettings()
    @State private var selectedTab: Tab = .queue
    @State private var showSettings = false

    enum Tab: Hashable {
        case queue
        case saved
    }

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? session.setActive(true)
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                QueueView(isTabActive: selectedTab == .queue, openSettings: { showSettings = true })
                    .tabItem {
                        Label("Queue", systemImage: "rectangle.stack.fill")
                    }
                    .tag(Tab.queue)

                SavedGridView(openSettings: { showSettings = true })
                    .tabItem {
                        Label("Saved", systemImage: "heart.fill")
                    }
                    .tag(Tab.saved)
            }
            .tint(.white)
            .preferredColorScheme(.dark)
            .environment(settings)
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environment(settings)
            }
            .onAppear {
                if settings.normalizedBaseURL == nil {
                    showSettings = true
                }
            }
        }
    }
}
```

- [ ] **Step 6: Commit**

```bash
git add ios/project.yml ios/CurationApp/Resources/Info.plist ios/CurationApp/Storage/AppSettings.swift ios/CurationApp/Views/SettingsView.swift ios/CurationApp/CurationApp.swift
git commit -m "feat(ios): add XcodeGen spec, Keychain settings, and app shell"
```

---

### Task 6: High-Performance Media Pipeline (`ImagePipeline`, `VideoPlayerPool`, `PlayerLayerView`)

**Files:**
- Create: `ios/CurationApp/Media/ImagePipeline.swift`
- Create: `ios/CurationApp/Media/VideoPlayerPool.swift`
- Create: `ios/CurationApp/Media/PlayerLayerView.swift`

**Interfaces:**
- Produces:
  - `ImagePipeline.shared` (`actor`): `image(for:size:baseURL:apiToken:forceProxy:) async -> UIImage?`, `prefetch(urls:size:baseURL:apiToken:forceProxy:)`, `clearCache()`, `diskUsageBytes() -> Int`
  - `CachedAsyncImage` (`View`): SwiftUI view backed by `ImagePipeline`
  - `VideoPlayerPool` (`@Observable @MainActor`): `player(for:)`, `preload(items:baseURL:apiToken:forceProxy:)`, `activate(item:baseURL:apiToken:forceProxy:muted:playing:)`, `pauseAll()`, `seek(item:delta:)`, `seek(item:toFraction:)`, `currentTime`, `duration`, `isBuffering`, `hasFailed`, `reset()`
  - `PlayerLayerView` (`UIViewRepresentable`): renders an `AVPlayer?` with `.resizeAspect`

- [ ] **Step 1: Create `ios/CurationApp/Media/ImagePipeline.swift`**

```swift
import SwiftUI
import UIKit
import CurationCore

actor ImagePipeline {
    static let shared = ImagePipeline()

    private let cache: URLCache
    private let session: URLSession
    private let memoryCache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init() {
        let urlCache = URLCache(
            memoryCapacity: 50 * 1024 * 1024,
            diskCapacity: 300 * 1024 * 1024,
            diskPath: "curation_image_cache"
        )
        self.cache = urlCache
        let config = URLSessionConfiguration.default
        config.urlCache = urlCache
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 8
        self.session = URLSession(configuration: config)
        self.memoryCache.countLimit = 250
    }

    func image(
        for rawURL: String,
        size: String = "large",
        baseURL: URL? = nil,
        apiToken: String? = nil,
        forceProxy: Bool = false
    ) async -> UIImage? {
        let optimized = MediaURLHelper.optimizedImageURL(rawURL, size: size)
        if let cached = memoryCache.object(forKey: optimized as NSString) {
            return cached
        }
        if let existing = inFlight[optimized] {
            return await existing.value
        }

        let task = Task<UIImage?, Never> {
            let result = await self.fetchDecoded(
                optimized: optimized,
                baseURL: baseURL,
                apiToken: apiToken,
                forceProxy: forceProxy
            )
            if let result {
                self.memoryCache.setObject(result, forKey: optimized as NSString)
            }
            return result
        }
        inFlight[optimized] = task
        let img = await task.value
        inFlight.removeValue(forKey: optimized)
        return img
    }

    func prefetch(
        urls: [String],
        size: String = "large",
        baseURL: URL? = nil,
        apiToken: String? = nil,
        forceProxy: Bool = false
    ) {
        for url in urls.prefix(4) {
            Task { _ = await image(for: url, size: size, baseURL: baseURL, apiToken: apiToken, forceProxy: forceProxy) }
        }
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        cache.removeAllCachedResponses()
    }

    func diskUsageBytes() -> Int {
        cache.currentDiskUsage
    }

    private func fetchDecoded(
        optimized: String,
        baseURL: URL?,
        apiToken: String?,
        forceProxy: Bool
    ) async -> UIImage? {
        let candidates: [(URL, Bool)] = {
            var list: [(URL, Bool)] = []
            if !forceProxy, let direct = URL(string: optimized) {
                list.append((direct, false))
            }
            if let baseURL, let proxied = MediaURLHelper.proxyURL(baseURL: baseURL, target: optimized) {
                list.append((proxied, true))
            }
            return list
        }()

        for (targetURL, isProxy) in candidates {
            var req = URLRequest(url: targetURL, timeoutInterval: 15)
            req.setValue(MediaURLHelper.browserUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(MediaURLHelper.twitterReferer, forHTTPHeaderField: "Referer")
            if isProxy, let token = apiToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }

            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let decoded = UIImage(data: data) {
                return await decoded.byPreparingForDisplay() ?? decoded
            }
        }
        return nil
    }
}

struct CachedAsyncImage: View {
    @Environment(AppSettings.self) private var settings

    let urlString: String
    var size: String = "large"
    var contentMode: ContentMode = .fit

    @State private var uiImage: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if failed {
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.35))
            } else {
                ProgressView()
                    .tint(.white.opacity(0.7))
            }
        }
        .task(id: "\(urlString)|\(size)|\(settings.forceProxy)") {
            uiImage = nil
            failed = false
            let img = await ImagePipeline.shared.image(
                for: urlString,
                size: size,
                baseURL: settings.normalizedBaseURL,
                apiToken: settings.apiToken,
                forceProxy: settings.forceProxy
            )
            if let img {
                uiImage = img
            } else {
                failed = true
            }
        }
    }
}
```

- [ ] **Step 2: Create `ios/CurationApp/Media/VideoPlayerPool.swift`**

```swift
import AVFoundation
import Foundation
import Observation
import UIKit
import CurationCore

@Observable
@MainActor
final class VideoPlayerPool {
    private final class Slot {
        let player = AVPlayer()
        let item: MediaItem
        var urlIndex: Int
        var usingProxy: Bool
        var statusObserver: NSKeyValueObservation?
        var endObserver: NSObjectProtocol?

        init(item: MediaItem, urlIndex: Int, usingProxy: Bool) {
            self.item = item
            self.urlIndex = urlIndex
            self.usingProxy = usingProxy
            self.player.automaticallyWaitsToMinimizeStalling = false
            self.player.actionAtItemEnd = .none
        }

        func teardown() {
            statusObserver?.invalidate()
            statusObserver = nil
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    private var slots: [String: Slot] = [:]
    private var slotOrder: [String] = []
    private var activeID: String?
    private var timeObserver: Any?
    private weak var observedPlayer: AVPlayer?
    private var memoryWarningObserver: NSObjectProtocol?

    var currentTime: Double = 0
    var duration: Double = 0
    var isBuffering: Bool = true
    var hasFailed: Bool = false

    private let maxSlots = 3

    init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.evictInactive()
            }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    func player(for item: MediaItem) -> AVPlayer? {
        slots[item.id]?.player
    }

    func preload(items: [MediaItem], baseURL: URL?, apiToken: String?, forceProxy: Bool) {
        for item in items where item.type == .video {
            if slots[item.id] != nil { continue }
            let slot = makeSlot(for: item, urlIndex: 0, usingProxy: forceProxy, baseURL: baseURL, apiToken: apiToken)
            slot.player.isMuted = true
            slot.player.pause()
        }
        trimSlots(keepID: activeID)
    }

    func activate(
        item: MediaItem,
        baseURL: URL?,
        apiToken: String?,
        forceProxy: Bool,
        muted: Bool,
        playing: Bool
    ) {
        guard item.type == .video else {
            pauseAll()
            activeID = nil
            return
        }

        if activeID != item.id {
            removeTimeObserver()
            currentTime = 0
            duration = Double(item.durationMillis ?? 0) / 1000.0
            hasFailed = false
            isBuffering = true
        }

        activeID = item.id
        for (id, slot) in slots where id != item.id {
            slot.player.pause()
            slot.player.isMuted = true
        }

        let slot = slots[item.id] ?? makeSlot(
            for: item,
            urlIndex: 0,
            usingProxy: forceProxy,
            baseURL: baseURL,
            apiToken: apiToken
        )

        slot.player.isMuted = muted
        if slot.player.currentItem?.status == .readyToPlay {
            isBuffering = false
            if let seconds = slot.player.currentItem?.duration.seconds, seconds.isFinite, seconds > 0 {
                duration = seconds
            }
        }
        attachTimeObserver(to: slot.player)

        if playing {
            slot.player.play()
        } else {
            slot.player.pause()
        }
    }

    func updatePlayback(muted: Bool, playing: Bool) {
        guard let activeID, let slot = slots[activeID] else { return }
        slot.player.isMuted = muted
        if playing {
            slot.player.play()
        } else {
            slot.player.pause()
        }
    }

    func pauseAll() {
        for slot in slots.values {
            slot.player.pause()
        }
    }

    func seek(item: MediaItem, delta: Double) {
        guard let slot = slots[item.id] else { return }
        let target = max(0, min(duration > 0 ? duration : .greatestFiniteMagnitude, currentTime + delta))
        let cm = CMTime(seconds: target, preferredTimescale: 600)
        slot.player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = target
    }

    func seek(item: MediaItem, toFraction fraction: Double) {
        guard let slot = slots[item.id], duration > 0 else { return }
        let clamped = max(0, min(1, fraction))
        let target = clamped * duration
        let cm = CMTime(seconds: target, preferredTimescale: 600)
        slot.player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = target
    }

    func reset() {
        removeTimeObserver()
        for slot in slots.values { slot.teardown() }
        slots.removeAll()
        slotOrder.removeAll()
        activeID = nil
        currentTime = 0
        duration = 0
        isBuffering = true
        hasFailed = false
    }

    private func evictInactive() {
        let keep = activeID
        for id in Array(slots.keys) where id != keep {
            slots[id]?.teardown()
            slots.removeValue(forKey: id)
            slotOrder.removeAll { $0 == id }
        }
    }

    private func trimSlots(keepID: String?) {
        while slots.count > maxSlots {
            guard let evictID = slotOrder.first(where: { $0 != keepID }) else { break }
            slots[evictID]?.teardown()
            slots.removeValue(forKey: evictID)
            slotOrder.removeAll { $0 == evictID }
        }
    }

    private func makeSlot(
        for item: MediaItem,
        urlIndex: Int,
        usingProxy: Bool,
        baseURL: URL?,
        apiToken: String?
    ) -> Slot {
        let rawList = item.videoURLs
        let rawURL = rawList[min(urlIndex, rawList.count - 1)]
        let resolvedURL: URL? = {
            if usingProxy, let baseURL {
                return MediaURLHelper.proxyURL(baseURL: baseURL, target: rawURL)
            }
            return URL(string: rawURL)
        }()

        let slot = Slot(item: item, urlIndex: urlIndex, usingProxy: usingProxy)
        slots[item.id]?.teardown()
        slots[item.id] = slot
        slotOrder.removeAll { $0 == item.id }
        slotOrder.append(item.id)

        guard let resolvedURL else {
            if item.id == activeID {
                hasFailed = true
                isBuffering = false
            }
            return slot
        }

        var headers: [String: String] = [
            "User-Agent": MediaURLHelper.browserUserAgent,
            "Referer": MediaURLHelper.twitterReferer,
        ]
        if usingProxy, let token = apiToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            headers["Authorization"] = "Bearer \(token)"
        }

        let asset = AVURLAsset(url: resolvedURL, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let playerItem = AVPlayerItem(asset: asset)
        playerItem.preferredForwardBufferDuration = 4.0
        slot.player.replaceCurrentItem(with: playerItem)

        slot.statusObserver = playerItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard let self, self.slots[item.id] === slot else { return }
                switch observed.status {
                case .readyToPlay:
                    if self.activeID == item.id {
                        self.isBuffering = false
                        self.hasFailed = false
                        let sec = observed.duration.seconds
                        if sec.isFinite && sec > 0 { self.duration = sec }
                    }
                case .failed:
                    self.handleFailure(item: item, slot: slot, baseURL: baseURL, apiToken: apiToken)
                default:
                    break
                }
            }
        }

        slot.endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak slot] _ in
            slot?.player.seek(to: .zero)
            slot?.player.play()
        }

        trimSlots(keepID: activeID)
        return slot
    }

    private func handleFailure(item: MediaItem, slot: Slot, baseURL: URL?, apiToken: String?) {
        let wasMuted = slot.player.isMuted
        let isActive = activeID == item.id

        if !slot.usingProxy, baseURL != nil {
            let next = makeSlot(for: item, urlIndex: slot.urlIndex, usingProxy: true, baseURL: baseURL, apiToken: apiToken)
            next.player.isMuted = wasMuted
            if isActive {
                attachTimeObserver(to: next.player)
                next.player.play()
            }
        } else if slot.urlIndex + 1 < item.videoURLs.count {
            let next = makeSlot(for: item, urlIndex: slot.urlIndex + 1, usingProxy: false, baseURL: baseURL, apiToken: apiToken)
            next.player.isMuted = wasMuted
            if isActive {
                attachTimeObserver(to: next.player)
                next.player.play()
            }
        } else if isActive {
            hasFailed = true
            isBuffering = false
        }
    }

    private func attachTimeObserver(to player: AVPlayer) {
        if observedPlayer === player { return }
        removeTimeObserver()
        observedPlayer = player
        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let sec = time.seconds
                if sec.isFinite { self.currentTime = sec }
                if let total = player.currentItem?.duration.seconds, total.isFinite, total > 0 {
                    self.duration = total
                }
            }
        }
    }

    private func removeTimeObserver() {
        if let timeObserver, let observedPlayer {
            observedPlayer.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        observedPlayer = nil
    }
}
```

- [ ] **Step 3: Create `ios/CurationApp/Media/PlayerLayerView.swift`**

```swift
import AVFoundation
import SwiftUI
import UIKit

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer?
    var videoGravity: AVLayerVideoGravity = .resizeAspect

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = videoGravity
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = videoGravity
    }

    final class PlayerContainerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
```

- [ ] **Step 4: Commit**

```bash
git add ios/CurationApp/Media
git commit -m "feat(ios): add cached ImagePipeline and 3-slot AVPlayer VideoPlayerPool"
```

---

### Task 7: Swipe Curation Queue UI

**Files:**
- Create: `ios/CurationApp/ViewModels/QueueViewModel.swift`
- Create: `ios/CurationApp/Views/Queue/MediaSlideView.swift`
- Create: `ios/CurationApp/Views/Queue/QueueView.swift`

**Interfaces:**
- Consumes: `APIClient`, `ActionQueue`, `MediaItem`, `SwipeAction`, `AppSettings`, `VideoPlayerPool`, `CachedAsyncImage`, `ImagePipeline`
- Produces: `QueueView(isTabActive: Bool, openSettings: () -> Void)`

- [ ] **Step 1: Create `ios/CurationApp/ViewModels/QueueViewModel.swift`**

```swift
import Foundation
import Observation
import CurationCore

@Observable
@MainActor
final class QueueViewModel {
    struct UndoState: Identifiable {
        let id = UUID()
        let item: MediaItem
        let action: SwipeAction
    }

    var items: [MediaItem] = []
    var activeList: String = "1"
    var isLoading = false
    var errorMessage: String?
    var actionError: String?
    var undoState: UndoState?
    var isPlaying = true

    private var actionQueue: ActionQueue?
    private var configuredClient: APIClient?
    private var undoClearTask: Task<Void, Never>?
    private var hasMore = false
    private var nextOffset = 0
    private var isLoadingMore = false

    func configure(client: APIClient?) {
        configuredClient = client
        guard let client else {
            actionQueue = nil
            return
        }
        actionQueue = ActionQueue(client: client) { [weak self] msg in
            Task { @MainActor in
                self?.actionError = msg
            }
        }
    }

    func loadInitial() async {
        guard let client = configuredClient else {
            items = []
            errorMessage = nil
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let res = try await client.fetchQueue(limit: 40, offset: 0)
            items = res.queue
            activeList = res.activeList
            hasMore = res.hasMore
            nextOffset = res.queue.count
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func loadMoreIfNeeded() async {
        guard hasMore, !isLoadingMore, items.count <= 10, let client = configuredClient else { return }
        isLoadingMore = true
        do {
            let res = try await client.fetchQueue(limit: 40, offset: nextOffset)
            let existing = Set(items.map(\.tweetURL))
            let fresh = res.queue.filter { !existing.contains($0.tweetURL) }
            items.append(contentsOf: fresh)
            hasMore = res.hasMore
            nextOffset += res.queue.count
        } catch {
            actionError = error.localizedDescription
        }
        isLoadingMore = false
    }

    func perform(_ action: SwipeAction, on item: MediaItem) {
        items.removeAll { $0.tweetURL == item.tweetURL }
        isPlaying = true
        actionError = nil

        undoClearTask?.cancel()
        undoState = UndoState(item: item, action: action)
        undoClearTask = Task {
            try? await Task.sleep(for: .seconds(4.5))
            if !Task.isCancelled {
                undoState = nil
            }
        }

        if let actionQueue {
            Task { await actionQueue.enqueue(action: action, tweetURL: item.tweetURL) }
        }
        Task { await loadMoreIfNeeded() }
    }

    func undoLast() {
        guard let undoState else { return }
        undoClearTask?.cancel()
        self.undoState = nil
        items.insert(undoState.item, at: 0)
        isPlaying = true
        if let actionQueue {
            Task { await actionQueue.enqueueUndo(item: undoState.item, previousAction: undoState.action) }
        }
    }

    func switchList(to target: String) async {
        guard target != activeList, let client = configuredClient else { return }
        activeList = target
        do {
            try await client.switchList(target)
            await loadInitial()
        } catch {
            actionError = error.localizedDescription
        }
    }

    func prefetchUpcoming(using pool: VideoPlayerPool, settings: AppSettings) {
        let upcoming = Array(items.dropFirst().prefix(2))
        pool.preload(
            items: upcoming,
            baseURL: settings.normalizedBaseURL,
            apiToken: settings.apiToken,
            forceProxy: settings.forceProxy
        )
        let photoURLs = upcoming.flatMap { $0.type == .video ? [] : $0.albumURLs }
        if !photoURLs.isEmpty {
            Task {
                await ImagePipeline.shared.prefetch(
                    urls: photoURLs,
                    size: "large",
                    baseURL: settings.normalizedBaseURL,
                    apiToken: settings.apiToken,
                    forceProxy: settings.forceProxy
                )
            }
        }
    }
}
```

- [ ] **Step 2: Create `ios/CurationApp/Views/Queue/MediaSlideView.swift`**

```swift
import SwiftUI
import CurationCore

struct MediaSlideView: View {
    let item: MediaItem
    let pool: VideoPlayerPool
    let isPlaying: Bool
    @Binding var albumIndex: Int

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if item.type == .video {
                PlayerLayerView(player: pool.player(for: item))
                    .ignoresSafeArea()

                if pool.isBuffering && !pool.hasFailed {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                }

                if pool.hasFailed {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(.yellow)
                        Text("Video failed to load")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }

                if !isPlaying && !pool.isBuffering && !pool.hasFailed {
                    Image(systemName: "play.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(.white)
                        .padding(20)
                        .background(.black.opacity(0.55), in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.2), lineWidth: 1))
                }
            } else if item.isAlbum {
                TabView(selection: $albumIndex) {
                    ForEach(Array(item.albumURLs.enumerated()), id: \.offset) { idx, photoURL in
                        CachedAsyncImage(urlString: photoURL, size: "large", contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .automatic))
                .indexViewStyle(.page(backgroundDisplayMode: .interactive))
            } else {
                CachedAsyncImage(urlString: item.url, size: "large", contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(alignment: .topLeading) {
            if let badge = metadataBadge {
                Text(badge)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.6), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 1))
                    .padding(.top, 56)
                    .padding(.leading, 16)
            }
        }
    }

    private var metadataBadge: String? {
        if item.type == .video {
            let parts = [item.durationLabel, item.resolutionLabel].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " • ")
        }
        if item.isAlbum {
            return "\(albumIndex + 1)/\(item.albumURLs.count)"
        }
        return nil
    }
}
```

- [ ] **Step 3: Create `ios/CurationApp/Views/Queue/QueueView.swift`**

```swift
import SwiftUI
import UIKit
import CurationCore

struct QueueView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase

    let isTabActive: Bool
    let openSettings: () -> Void

    @State private var vm = QueueViewModel()
    @State private var pool = VideoPlayerPool()
    @State private var dragOffset: CGSize = .zero
    @State private var albumIndex = 0
    @State private var captionExpanded = false
    @State private var heartBurstID: UUID?
    @State private var seekLabel: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if settings.normalizedBaseURL == nil {
                missingServerView
            } else if vm.isLoading && vm.items.isEmpty {
                ProgressView("Loading queue…")
                    .tint(.white)
                    .foregroundStyle(.white.opacity(0.8))
            } else if let error = vm.errorMessage, vm.items.isEmpty {
                errorView(error)
            } else if let current = vm.items.first {
                activeCard(current)
            } else {
                emptyQueueView
            }

            if let undo = vm.undoState {
                undoToast(undo)
            }
        }
        .task(id: settings.configVersion) {
            pool.reset()
            vm.configure(client: settings.apiClient)
            await vm.loadInitial()
            syncCurrentVideo()
        }
        .onChange(of: vm.items.first?.id) { _, _ in
            albumIndex = 0
            captionExpanded = false
            syncCurrentVideo()
        }
        .onChange(of: isTabActive) { _, active in
            if active {
                syncCurrentVideo()
            } else {
                pool.pauseAll()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && isTabActive {
                pool.updatePlayback(muted: settings.isMuted, playing: vm.isPlaying)
            } else {
                pool.pauseAll()
            }
        }
        .onChange(of: settings.isMuted) { _, muted in
            pool.updatePlayback(muted: muted, playing: vm.isPlaying)
        }
        .onChange(of: vm.isPlaying) { _, playing in
            pool.updatePlayback(muted: settings.isMuted, playing: playing)
        }
        .alert("Action Error", isPresented: Binding(
            get: { vm.actionError != nil },
            set: { if !$0 { vm.actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(vm.actionError ?? "")
        }
    }

    @ViewBuilder
    private func activeCard(_ item: MediaItem) -> some View {
        ZStack {
            GeometryReader { geo in
                MediaSlideView(item: item, pool: pool, isPlaying: vm.isPlaying, albumIndex: $albumIndex)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { location in
                        handleDoubleTap(location: location, width: geo.size.width, item: item)
                    }
                    .onTapGesture(count: 1) {
                        guard item.type == .video else { return }
                        vm.isPlaying.toggle()
                    }
            }
            .offset(x: dragOffset.width, y: dragOffset.height * 0.2)
            .rotationEffect(.degrees(Double(dragOffset.width) * 0.04))
            // Keep horizontal swipe free for album paging; drag-to-rate applies to single photo/video.
            .gesture(swipeGesture(for: item), including: item.isAlbum ? .none : .all)

            stampOverlays

            if let seekLabel {
                Text(seekLabel)
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.75), in: Capsule())
                    .transition(.opacity)
            }

            if heartBurstID != nil {
                Image(systemName: "heart.fill")
                    .font(.system(size: 88))
                    .foregroundStyle(.pink)
                    .shadow(color: .pink.opacity(0.8), radius: 20)
                    .transition(.scale.combined(with: .opacity))
            }

            overlayControls(item)
        }
    }

    private func swipeGesture(for item: MediaItem) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                dragOffset = value.translation
            }
            .onEnded { value in
                if value.translation.width > 100 {
                    commitAction(.like, on: item)
                } else if value.translation.width < -100 {
                    commitAction(.skip, on: item)
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                        dragOffset = .zero
                    }
                }
            }
    }

    private var stampOverlays: some View {
        let loveOpacity = min(1, max(0, (dragOffset.width - 24) / 90))
        let skipOpacity = min(1, max(0, (-dragOffset.width - 24) / 90))
        return ZStack {
            if loveOpacity > 0 {
                Text("LOVE")
                    .font(.title.weight(.black))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.green, lineWidth: 4))
                    .rotationEffect(.degrees(12))
                    .opacity(loveOpacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 96)
                    .padding(.trailing, 28)
            }
            if skipOpacity > 0 {
                Text("SKIP")
                    .font(.title.weight(.black))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.red, lineWidth: 4))
                    .rotationEffect(.degrees(-12))
                    .opacity(skipOpacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 96)
                    .padding(.leading, 28)
            }
        }
        .allowsHitTesting(false)
    }

    private func overlayControls(_ item: MediaItem) -> some View {
        VStack {
            HStack {
                HStack(spacing: 4) {
                    listChip("1")
                    listChip("2")
                }
                .padding(4)
                .background(.black.opacity(0.6), in: Capsule())

                Spacer()

                Button {
                    settings.isMuted.toggle()
                } label: {
                    Image(systemName: settings.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .foregroundStyle(settings.isMuted ? .red : .green)
                        .padding(11)
                        .background(.black.opacity(0.6), in: Circle())
                }

                Button(action: openSettings) {
                    Image(systemName: "gearshape.fill")
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(11)
                        .background(.black.opacity(0.6), in: Circle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Spacer()

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        if let tweetURL = URL(string: item.tweetURL) {
                            Link(destination: tweetURL) {
                                Label(item.authorHandle, systemImage: "arrow.up.right.square")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.cyan)
                            }
                        }
                        Text("• \(vm.items.count) left")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    Text(item.text.isEmpty ? "No caption" : item.text)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(captionExpanded ? nil : 2)
                        .onTapGesture { captionExpanded.toggle() }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 16))

                if item.type == .video && pool.duration > 0 {
                    videoScrubBar(item)
                }

                HStack(spacing: 18) {
                    Button {
                        commitAction(.skip, on: item)
                    } label: {
                        Label("Skip", systemImage: "xmark")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(.red.opacity(0.88), in: Capsule())
                            .foregroundStyle(.white)
                    }

                    Button {
                        commitAction(.like, on: item)
                    } label: {
                        Label("Love", systemImage: "heart.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(.green.opacity(0.88), in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    private func listChip(_ num: String) -> some View {
        Button("List \(num)") {
            Task { await vm.switchList(to: num) }
        }
        .font(.caption.bold())
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(vm.activeList == num ? Color.white : Color.clear, in: Capsule())
        .foregroundStyle(vm.activeList == num ? Color.black : Color.white.opacity(0.75))
    }

    private func videoScrubBar(_ item: MediaItem) -> some View {
        GeometryReader { geo in
            let progress = min(1, max(0, pool.currentTime / max(0.01, pool.duration)))
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25)).frame(height: 4)
                Capsule().fill(.green).frame(width: geo.size.width * progress, height: 4)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        pool.seek(item: item, toFraction: val.location.x / max(1, geo.size.width))
                    }
            )
        }
        .frame(height: 16)
    }

    private func handleDoubleTap(location: CGPoint, width: CGFloat, item: MediaItem) {
        if item.type == .video && location.x < width * 0.3 {
            pool.seek(item: item, delta: -5)
            flashSeek("-5s")
        } else if item.type == .video && location.x > width * 0.7 {
            pool.seek(item: item, delta: 5)
            flashSeek("+5s")
        } else {
            commitAction(.like, on: item)
        }
    }

    private func commitAction(_ action: SwipeAction, on item: MediaItem) {
        UIImpactFeedbackGenerator(style: action == .like ? .medium : .light).impactOccurred()
        if action == .like {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) {
                heartBurstID = UUID()
            }
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation { heartBurstID = nil }
            }
        }
        dragOffset = .zero
        vm.perform(action, on: item)
    }

    private func flashSeek(_ label: String) {
        withAnimation { seekLabel = label }
        Task {
            try? await Task.sleep(for: .milliseconds(550))
            withAnimation { seekLabel = nil }
        }
    }

    private func syncCurrentVideo() {
        guard isTabActive, let current = vm.items.first else {
            pool.pauseAll()
            return
        }
        pool.activate(
            item: current,
            baseURL: settings.normalizedBaseURL,
            apiToken: settings.apiToken,
            forceProxy: settings.forceProxy,
            muted: settings.isMuted,
            playing: vm.isPlaying
        )
        vm.prefetchUpcoming(using: pool, settings: settings)
    }

    private func undoToast(_ undo: QueueViewModel.UndoState) -> some View {
        HStack(spacing: 12) {
            Text(undo.action == .like ? "Loved clip" : "Skipped clip")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                vm.undoLast()
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.white, in: Capsule())
                    .foregroundStyle(.black)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .frame(maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 104)
    }

    private var emptyQueueView: some View {
        VStack(spacing: 14) {
            Text("Queue All Cleared")
                .font(.title2.bold())
            Text("Run /scrape on Telegram or pull to refresh later.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Refresh") {
                Task { await vm.loadInitial() }
            }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .foregroundStyle(.black)
        }
        .padding()
    }

    private var missingServerView: some View {
        VStack(spacing: 14) {
            Image(systemName: "server.rack")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Connect Your Backend")
                .font(.title3.bold())
            Text("Enter your deployed Next.js web URL in Settings to start curating.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Open Settings", action: openSettings)
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(.black)
        }
        .padding(32)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 14) {
            Text(message)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
            Button("Retry") {
                Task { await vm.loadInitial() }
            }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .foregroundStyle(.black)
        }
        .padding(32)
    }
}
```

- [ ] **Step 4: Commit**

```bash
git add ios/CurationApp/ViewModels/QueueViewModel.swift ios/CurationApp/Views/Queue/MediaSlideView.swift ios/CurationApp/Views/Queue/QueueView.swift
git commit -m "feat(ios): add swipe curation QueueView with AVPlayer pool and undo toast"
```

---

### Task 8: Saved Likes & Collections UI

**Files:**
- Create: `ios/CurationApp/ViewModels/SavedViewModel.swift`
- Create: `ios/CurationApp/Views/Saved/SavedGridView.swift`
- Create: `ios/CurationApp/Views/Saved/CollectionsView.swift`
- Create: `ios/CurationApp/Views/Saved/SavedDetailViewer.swift`

**Interfaces:**
- Consumes: `APIClient`, `SavedItem`, `MediaCollection`, `MediaFilter`, `CachedAsyncImage`, `MediaSlideView`, `VideoPlayerPool`, `AppSettings`
- Produces: `SavedGridView(openSettings: () -> Void)`

- [ ] **Step 1: Create `ios/CurationApp/ViewModels/SavedViewModel.swift`**

```swift
import Foundation
import Observation
import CurationCore

@Observable
@MainActor
final class SavedViewModel {
    var items: [SavedItem] = []
    var collections: [MediaCollection] = []
    var totalCount = 0
    var hasMore = false
    var filter: MediaFilter = .all
    var query: String = ""
    var activeCollectionId: String?
    var isLoading = false
    var errorMessage: String?

    private var client: APIClient?

    func configure(client: APIClient?) {
        self.client = client
    }

    func reload() async {
        guard let client else {
            items = []
            collections = []
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let res = try await client.fetchSaved(
                limit: 60,
                offset: 0,
                type: filter,
                query: query,
                collectionId: activeCollectionId
            )
            items = res.items
            collections = res.collections
            totalCount = res.totalCount
            hasMore = res.hasMore
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func loadMoreIfNeeded(current item: SavedItem) async {
        guard hasMore, !isLoading, let client, items.last?.id == item.id else { return }
        do {
            let res = try await client.fetchSaved(
                limit: 60,
                offset: items.count,
                type: filter,
                query: query,
                collectionId: activeCollectionId
            )
            let existing = Set(items.map(\.tweetURL))
            items.append(contentsOf: res.items.filter { !existing.contains($0.tweetURL) })
            collections = res.collections
            totalCount = res.totalCount
            hasMore = res.hasMore
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteSaved(_ item: SavedItem) async {
        guard let client else { return }
        items.removeAll { $0.tweetURL == item.tweetURL }
        totalCount = max(0, totalCount - 1)
        do {
            try await client.deleteSaved(tweetURL: item.tweetURL)
            collections = try await client.fetchCollections()
        } catch {
            errorMessage = error.localizedDescription
            await reload()
        }
    }

    func createCollection(name: String) async {
        guard let client, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        do {
            collections = try await client.createCollection(name: name).collections
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func renameCollection(id: String, name: String) async {
        guard let client, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        do {
            collections = try await client.updateCollection(id: id, name: name)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteCollection(id: String) async {
        guard let client else { return }
        do {
            collections = try await client.deleteCollection(id: id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleMembership(collectionId: String, tweetURL: String) async {
        guard let client, let col = collections.first(where: { $0.id == collectionId }) else { return }
        let included = !col.tweetURLs.contains(tweetURL)
        do {
            collections = try await client.updateCollection(
                id: collectionId,
                tweetURL: tweetURL,
                included: included
            )
            if activeCollectionId == collectionId && !included {
                items.removeAll { $0.tweetURL == tweetURL }
                totalCount = max(0, totalCount - 1)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
```

- [ ] **Step 2: Create `ios/CurationApp/Views/Saved/SavedDetailViewer.swift`**

```swift
import SwiftUI
import CurationCore

struct SavedDetailViewer: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    let item: SavedItem
    @Bindable var vm: SavedViewModel

    @State private var pool = VideoPlayerPool()
    @State private var albumIndex = 0
    @State private var isPlaying = true
    @State private var showCollectionsSheet = false
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                MediaSlideView(
                    item: item.asMediaItem,
                    pool: pool,
                    isPlaying: isPlaying,
                    albumIndex: $albumIndex
                )
                .onTapGesture {
                    guard item.type == .video else { return }
                    isPlaying.toggle()
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(.black.opacity(0.6), for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if item.type == .video {
                        Button {
                            settings.isMuted.toggle()
                        } label: {
                            Image(systemName: settings.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        }
                    }
                    Button {
                        showCollectionsSheet = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    if let url = URL(string: item.tweetURL) {
                        Link(destination: url) {
                            Image(systemName: "arrow.up.right.square")
                        }
                    }
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
            .onAppear {
                pool.activate(
                    item: item.asMediaItem,
                    baseURL: settings.normalizedBaseURL,
                    apiToken: settings.apiToken,
                    forceProxy: settings.forceProxy,
                    muted: settings.isMuted,
                    playing: true
                )
            }
            .onDisappear { pool.reset() }
            .onChange(of: isPlaying) { _, playing in
                pool.updatePlayback(muted: settings.isMuted, playing: playing)
            }
            .onChange(of: settings.isMuted) { _, muted in
                pool.updatePlayback(muted: muted, playing: isPlaying)
            }
            .confirmationDialog("Remove from Saved?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    Task {
                        await vm.deleteSaved(item)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showCollectionsSheet) {
                collectionPickerSheet
            }
        }
    }

    private var collectionPickerSheet: some View {
        NavigationStack {
            List {
                if vm.collections.isEmpty {
                    Text("No collections yet. Create one in the Collections tab.")
                        .foregroundStyle(.secondary)
                }
                ForEach(vm.collections) { col in
                    let inCol = col.tweetURLs.contains(item.tweetURL)
                    Button {
                        Task { await vm.toggleMembership(collectionId: col.id, tweetURL: item.tweetURL) }
                    } label: {
                        HStack {
                            Text(col.name)
                            Spacer()
                            if inCol {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add to Collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showCollectionsSheet = false }
                }
            }
        }
    }
}
```

- [ ] **Step 3: Create `ios/CurationApp/Views/Saved/CollectionsView.swift`**

```swift
import SwiftUI
import CurationCore

struct CollectionsView: View {
    @Bindable var vm: SavedViewModel
    let onSelectCollection: (MediaCollection) -> Void

    @State private var showCreate = false
    @State private var newName = ""
    @State private var renaming: MediaCollection?
    @State private var renameText = ""

    var body: some View {
        List {
            if vm.collections.isEmpty {
                ContentUnavailableView(
                    "No Collections",
                    systemImage: "folder",
                    description: Text("Group your liked videos and albums into collections.")
                )
            }
            ForEach(vm.collections) { col in
                Button {
                    onSelectCollection(col)
                } label: {
                    HStack {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(.white.opacity(0.85))
                        VStack(alignment: .leading) {
                            Text(col.name)
                                .font(.headline)
                                .foregroundStyle(.white)
                            Text("\(col.tweetURLs.count) items")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        Task { await vm.deleteCollection(id: col.id) }
                    }
                    Button("Rename") {
                        renaming = col
                        renameText = col.name
                    }
                    .tint(.blue)
                }
            }
        }
        .listStyle(.plain)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newName = ""
                    showCreate = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
            }
        }
        .alert("New Collection", isPresented: $showCreate) {
            TextField("Collection name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                Task { await vm.createCollection(name: newName) }
            }
        }
        .alert("Rename Collection", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("New name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let col = renaming {
                    Task { await vm.renameCollection(id: col.id, name: renameText) }
                }
            }
        }
    }
}
```

- [ ] **Step 4: Create `ios/CurationApp/Views/Saved/SavedGridView.swift`**

```swift
import SwiftUI
import CurationCore

struct SavedGridView: View {
    @Environment(AppSettings.self) private var settings
    let openSettings: () -> Void

    enum SectionMode: String, CaseIterable, Identifiable {
        case likes = "All Likes"
        case collections = "Collections"
        var id: String { rawValue }
    }

    @State private var vm = SavedViewModel()
    @State private var mode: SectionMode = .likes
    @State private var selectedItem: SavedItem?
    @State private var searchTask: Task<Void, Never>?

    private let columns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("View", selection: $mode) {
                    ForEach(SectionMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                if mode == .collections && vm.activeCollectionId == nil {
                    CollectionsView(vm: vm) { col in
                        vm.activeCollectionId = col.id
                        mode = .likes
                        Task { await vm.reload() }
                    }
                } else {
                    filterBar
                    gridContent
                }
            }
            .background(Color.black)
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $vm.query, prompt: "Search @author or caption")
            .toolbar {
                if vm.activeCollectionId != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Collections") {
                            vm.activeCollectionId = nil
                            mode = .collections
                            Task { await vm.reload() }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: openSettings) {
                        Image(systemName: "gearshape.fill")
                    }
                }
            }
            .task(id: settings.configVersion) {
                vm.configure(client: settings.apiClient)
                await vm.reload()
            }
            .onChange(of: vm.filter) { _, _ in
                Task { await vm.reload() }
            }
            .onChange(of: vm.query) { _, _ in
                searchTask?.cancel()
                searchTask = Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    if !Task.isCancelled { await vm.reload() }
                }
            }
            .fullScreenCover(item: $selectedItem) { item in
                SavedDetailViewer(item: item, vm: vm)
                    .environment(settings)
            }
        }
    }

    private var navigationTitle: String {
        if let id = vm.activeCollectionId,
           let col = vm.collections.first(where: { $0.id == id }) {
            return col.name
        }
        return "Saved (\(vm.totalCount))"
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ForEach(MediaFilter.allCases) { f in
                Button(f.title) {
                    vm.filter = f
                }
                .font(.caption.bold())
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(vm.filter == f ? Color.white : Color.white.opacity(0.12), in: Capsule())
                .foregroundStyle(vm.filter == f ? Color.black : Color.white)
            }
            Spacer()
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var gridContent: some View {
        if vm.isLoading && vm.items.isEmpty {
            Spacer()
            ProgressView().tint(.white)
            Spacer()
        } else if let error = vm.errorMessage, vm.items.isEmpty {
            ContentUnavailableView("Couldn't Load Saved", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if vm.items.isEmpty {
            ContentUnavailableView("No Saved Items", systemImage: "heart", description: Text("Swipe right or tap Love on items in the Queue."))
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(vm.items) { item in
                        gridCell(item)
                            .onAppear {
                                Task { await vm.loadMoreIfNeeded(current: item) }
                            }
                    }
                }
            }
            .refreshable {
                await vm.reload()
            }
        }
    }

    private func gridCell(_ item: SavedItem) -> some View {
        Button {
            selectedItem = item
        } label: {
            Color.neutralTile
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    if item.type == .video {
                        ZStack {
                            Color.black
                            Image(systemName: "play.circle.fill")
                                .font(.title)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    } else {
                        CachedAsyncImage(urlString: item.url, size: "medium", contentMode: .fill)
                    }
                }
                .clipped()
                .overlay(alignment: .bottomTrailing) {
                    if item.type == .video, let dur = item.asMediaItem.durationLabel {
                        Text(dur)
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                            .padding(4)
                    } else if item.asMediaItem.isAlbum {
                        Image(systemName: "square.on.square.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                            .padding(4)
                    }
                }
        }
        .contextMenu {
            Button(role: .destructive) {
                Task { await vm.deleteSaved(item) }
            } label: {
                Label("Remove from Saved", systemImage: "trash")
            }
        }
    }
}

private extension Color {
    static let neutralTile = Color(white: 0.12)
}
```

- [ ] **Step 5: Commit**

```bash
git add ios/CurationApp/ViewModels/SavedViewModel.swift ios/CurationApp/Views/Saved
git commit -m "feat(ios): add SavedGridView, CollectionsView, and SavedDetailViewer"
```

---

### Task 9: GitHub Actions Unsigned `.ipa` Workflow, Release Tag & Sideloading Guide

**Files:**
- Create: `.github/workflows/build-ios.yml`
- Modify: `.agents/AGENTS.md` (add new codename, cap at 5)

**Note on video thumbnails in `SavedGridView`:** In Task 8, video grid cells show a clean dark play-icon tile (zero network bandwidth wasted downloading multi-MB MP4s for thumbnails). If you later want real video frame thumbnails, add a `thumbnail_url` field when scraping in `bot.py` and render it in `CachedAsyncImage` — keep v1 fast and lean.

- [ ] **Step 1: Create `.github/workflows/build-ios.yml`**

```yaml
name: Build iOS IPA

on:
  push:
    branches: [main]
    paths:
      - "ios/**"
      - ".github/workflows/build-ios.yml"
  workflow_dispatch:

jobs:
  build:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4

      - name: Run CurationCore unit tests
        working-directory: ios/CurationCore
        run: swift test

      - name: Install XcodeGen
        run: brew install xcodegen

      - name: Generate Xcode project
        working-directory: ios
        run: xcodegen generate

      - name: Build unsigned Release app
        working-directory: ios
        run: |
          xcodebuild \
            -project CurationApp.xcodeproj \
            -scheme CurationApp \
            -configuration Release \
            -sdk iphoneos \
            -derivedDataPath build \
            CODE_SIGNING_ALLOWED=NO \
            CODE_SIGNING_REQUIRED=NO \
            CODE_SIGN_IDENTITY="" \
            ONLY_ACTIVE_ARCH=NO \
            ARCHS=arm64 \
            build

      - name: Package IPA
        working-directory: ios
        run: |
          mkdir -p ipa/Payload
          cp -R build/Build/Products/Release-iphoneos/CurationApp.app ipa/Payload/
          cd ipa && zip -r ../CurationApp.ipa Payload
          unzip -l ../CurationApp.ipa | grep "Payload/CurationApp.app/CurationApp"

      - name: Upload IPA artifact
        uses: actions/upload-artifact@v4
        with:
          name: CurationApp-ipa
          path: ios/CurationApp.ipa
          if-no-files-found: error
```

- [ ] **Step 2: Run full local backend checks before pushing**

Run: `cd web && node --test src/lib/library.test.mjs && npx tsc --noEmit && npm run build && cd .. && python -m py_compile bot.py`
Expected: All Node tests PASS, `tsc` exits 0, Next.js build succeeds, `bot.py` compiles cleanly.

- [ ] **Step 3: Update `.agents/AGENTS.md` with new codename (keeping max 5) and commit/tag**

Update `.agents/AGENTS.md` by prepending:
`- **Swift-Deck** (v1.24.0): Adds native SwiftUI iOS curation app (CurationCore package, 3-slot AVPlayer pool, cached image pipeline, swipe queue, saved likes & collections), Next.js /api/saved and /api/collections routes with optional API_SECRET auth, Telegram like syncing, and GitHub Actions unsigned IPA build workflow.`
and removing the oldest entry (`Unified-Flow`) so exactly 5 codenames remain.

```bash
git add .github/workflows/build-ios.yml .agents/AGENTS.md
git commit -m "ci(ios): add GitHub Actions unsigned IPA workflow (Swift-Deck v1.24.0)"
git tag "Swift-Deck"
```

- [ ] **Step 4: Push, download IPA, and sideload**

1. Deploy `web/` to Vercel (and optionally set `API_SECRET` in Vercel Environment Variables).
2. Push to GitHub: `git push origin main --tags`.
3. Wait for **Actions → Build iOS IPA** to go green, then download the `CurationApp-ipa` artifact zip and extract `CurationApp.ipa`.
4. Sideload `CurationApp.ipa` onto your iPhone using **Sideloadly** or **AltStore** (with your Apple ID).
5. Open **Curation** on iPhone → enter your Vercel URL (and `API_SECRET` if set) → tap **Test Connection** → **Save**.
6. Smoke-test: swipe a video (check audio & seek), swipe a single photo, browse a multi-photo album + tap Love, verify it appears in **Saved → All Likes**, create a collection, add/remove the item, and test Undo on a Like.

---

## Self-Review Checklist
- Spec coverage: Swipe queue (video, photo, album, Like/Skip/Undo, List 1/2, haptics, scrub bar, preload) → Tasks 4, 6, 7. Saved likes & collections (persistence across web + Telegram bot, browse, search, filter, CRUD, fullscreen viewer, delete) → Tasks 1, 2, 3, 4, 8. Sideloadable highest-performance native iOS `.ipa` built from Windows → Tasks 5, 6, 9.
- Placeholder scan: No `TBD`, `TODO`, or omitted implementations; all files contain full code.
- Type consistency: `tweet_url`/`tweetURL`, `screen_name`/`screenName`, `duration_millis`/`durationMillis`, `source_list_num`/`sourceListNum`, `saved_at`/`savedAt`, `tweet_urls`/`tweetURLs`, `API_SECRET` Bearer auth, and `MediaFilter` values (`all`/`video`/`photo`) match identically across `web/`, `bot.py`, and `ios/`.
- Security: `API_SECRET` is optional (fail-open only if unset), compared with `timingSafeEqual`, stored in iOS Keychain, and disables `public` CDN caching whenever enabled.
