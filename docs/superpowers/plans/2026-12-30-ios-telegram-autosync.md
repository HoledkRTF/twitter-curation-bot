# Two-Way Telegram Sync & Self-Refreshing Queue Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep the iOS app and Telegram bot seamlessly in sync with zero stale overwrites, allow the iOS app to trigger scrapes for List 1 or List 2 directly through Apify KV (no manual `/scrape` required), auto-scrape empty/low lists, and auto-refresh the iOS queue on foreground/tab switches.

**Architecture:** Use the existing shared Apify KV store (`twitter-curation-bot-storage`) as the single source of truth and command bus — zero new servers, zero new dependencies, and zero exposed bot ports. Add a `/api/scrape` Next.js route (`POST` to enqueue a `scrape_request` KV record, `GET` to read status + per-list counts). Add a `sync_with_kv_job` in `bot.py` (every 15s on the existing `job_queue`) that reconciles `active_list`, `list1_url`, `list2_url`, `queue`, and `bot_stats` from KV, executes pending `scrape_request` jobs against the requested list (re-reading fresh KV `queue` before saving so iOS swipes aren't overwritten), and marks status `done`/`error`. Upgrade `auto_scrape_job` to top up whichever list (`1` or `2`) has fewer than 15 items. On iOS, add `APIClient` `/api/scrape` calls, automatic foreground/interval silent queue sync (guarded by `ActionQueue.pendingCount == 0`), auto-trigger scrape when switching to an empty list, and live inline progress UI on `emptyQueueView`.

**Tech Stack:** Python 3.11+ (`bot.py`, `python-telegram-bot[job-queue]`), Next.js 14.2.15 App Router, TypeScript 5.4.5, Apify KV Store, Swift 5.9+, SwiftUI (iOS 17.0+), XcodeGen, GitHub Actions (`macos-latest`).

## Global Constraints

- Zero new npm, pip, or Swift dependencies.
- Reuse Apify KV store `twitter-curation-bot-storage`; protect `/api/scrape` with the existing optional `requireAuth` guard from `web/src/lib/auth.ts`.
- Never let `bot.py` overwrite iOS likes/skips with a stale in-memory `tweet_queue` — always re-read KV `queue` before persisting scraped merges or switching lists.
- Never overwrite optimistic in-flight iOS actions during a background sync — skip silent refreshes while `actionQueue.pendingCount > 0`.
- Keep the existing `Swift-Ambient` UI and `v1.26.4` behavior intact; bump iOS build to `v1.27.0 (6)` and tag `Swift-Sync`.

---

## Root Causes Diagnosed in Current Code

1. **`bot.py` never reloads Apify KV after startup (`bot.py:218`):** `active_list`, `list1_url`, `list2_url`, and `tweet_queue` are loaded once at boot. Tapping `L2` in iOS updates KV, but `bot.py` stays on `L1` in RAM. Swiping Like/Skip in iOS deletes from KV, but `bot.py` keeps the old items in RAM and resurrects them on its next `save_data(..., keys={"queue"})`.
2. **`auto_scrape_job` only checks total queue length (`bot.py:966`):** `if len(tweet_queue) >= 30: return` ignores per-list counts, so a full List 1 completely starves List 2.
3. **No remote scrape trigger from iOS:** Empty List 2 can only tell the user to open Telegram and type `/scrape`.
4. **No auto-refresh in iOS:** `QueueView` only calls `loadInitial()` on `configVersion` change or manual button tap — returning from Telegram or leaving the app open never pulls fresh items.

---

## File Structure

- Modify `web/src/lib/types.ts` — Add `ScrapeRequest` and `ScrapeStatusResponse` interfaces.
- Create `web/src/app/api/scrape/route.ts` — `GET` (current `scrape_request` + `listCounts`), `POST` (enqueue `{ list_num, target_count }` as `pending`).
- Modify `bot.py` — Add `sync_with_kv_job` (15s repeating job), helper `_merge_scraped_items_fresh_kv(list_num, target_count)`, and per-list `auto_scrape_job`.
- Modify `ios/CurationCore/Sources/CurationCore/Models.swift` — Add `ScrapeRequest`, `ScrapeStatusResponse`, `ListCounts`.
- Modify `ios/CurationCore/Sources/CurationCore/APIClient.swift` — Add `fetchScrapeStatus()` and `requestScrape(listNum:targetCount:)`.
- Modify `ios/CurationApp/ViewModels/QueueViewModel.swift` — Add silent background `refreshInBackground()`, `triggerScrape(forList:)`, scrape polling loop, `scrapeStatus`, `isScraping`, and `lastSyncedAt`.
- Modify `ios/CurationApp/Views/Queue/QueueView.swift` — Auto-refresh on foreground/tab return (stale > 30s), periodic 60s silent sync while active, auto-scrape prompt + live progress spinner + **Scrape Now** button on `emptyQueueView`.
- Modify `ios/project.yml` — Bump to `MARKETING_VERSION: "1.27.0"`, `CURRENT_PROJECT_VERSION: "6"`.
- Modify `.agents/AGENTS.md` — Add `Swift-Sync` (v1.27.0) codename (cap at 5).

---

### Task 1: Add `/api/scrape` Route and Types in `web/`

**Files:**
- Modify: `web/src/lib/types.ts`
- Create: `web/src/app/api/scrape/route.ts`

**Interfaces:**
- `POST /api/scrape` body: `{ list_num: "1" | "2", target_count?: number }` -> `202` `{ request: ScrapeRequest, listCounts: { "1": number, "2": number } }`
- `GET /api/scrape` -> `200` `{ request: ScrapeRequest | null, listCounts: { "1": number, "2": number }, active_list: string, totalCount: number }`

- [ ] **Step 1: Add `ScrapeRequest` to `web/src/lib/types.ts`**

```typescript
export interface ScrapeRequest {
  id: string;
  list_num: '1' | '2';
  target_count: number;
  status: 'pending' | 'running' | 'done' | 'error';
  requested_at: string;
  updated_at: string;
  added?: number;
  message?: string;
}
```

- [ ] **Step 2: Create `web/src/app/api/scrape/route.ts`**

```typescript
import { NextRequest, NextResponse } from 'next/server';
import { getStoreClient } from '@/lib/apify';
import { requireAuth } from '@/lib/auth';
import { MediaItem, ScrapeRequest } from '@/lib/types';

export const dynamic = 'force-dynamic';

function computeListCounts(queue: MediaItem[]): { '1': number; '2': number } {
  const counts = { '1': 0, '2': 0 };
  for (const item of queue) {
    const num = item.source_list_num === '2' ? '2' : '1';
    counts[num] += 1;
  }
  return counts;
}

export async function GET(req: NextRequest) {
  const authError = requireAuth(req);
  if (authError) return authError;

  try {
    const store = await getStoreClient();
    const [reqRec, qRec, actRec] = await Promise.all([
      store.getRecord('scrape_request'),
      store.getRecord('queue'),
      store.getRecord('active_list'),
    ]);
    const queue = (qRec?.value as unknown as MediaItem[]) || [];
    const request = (reqRec?.value as unknown as ScrapeRequest) || null;
    return NextResponse.json(
      {
        request,
        listCounts: computeListCounts(queue),
        active_list: String(actRec?.value || '1'),
        totalCount: queue.length,
      },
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
    const body = await req.json().catch(() => ({}));
    const listNum: '1' | '2' = String(body.list_num) === '2' ? '2' : '1';
    const targetCount = Math.min(50, Math.max(10, Number(body.target_count) || 30));

    const store = await getStoreClient();
    const [reqRec, qRec, l1Rec, l2Rec] = await Promise.all([
      store.getRecord('scrape_request'),
      store.getRecord('queue'),
      store.getRecord('list1_url'),
      store.getRecord('list2_url'),
    ]);

    const targetUrl = listNum === '2' ? l2Rec?.value : l1Rec?.value;
    if (!targetUrl) {
      return NextResponse.json(
        { error: `List ${listNum} URL is not configured yet.` },
        { status: 400 }
      );
    }

    const existing = reqRec?.value as unknown as ScrapeRequest | undefined;
    const nowMs = Date.now();
    const ageMs = existing?.updated_at ? nowMs - Date.parse(existing.updated_at) : Infinity;

    // Avoid piling up duplicate pending/running requests for the same list within 90s.
    if (
      existing &&
      (existing.status === 'pending' || existing.status === 'running') &&
      existing.list_num === listNum &&
      ageMs < 90_000
    ) {
      const queue = (qRec?.value as unknown as MediaItem[]) || [];
      return NextResponse.json(
        { request: existing, listCounts: computeListCounts(queue), deduplicated: true },
        { status: 202 }
      );
    }

    const now = new Date(nowMs).toISOString();
    const scrapeRequest: ScrapeRequest = {
      id: crypto.randomUUID(),
      list_num: listNum,
      target_count: targetCount,
      status: 'pending',
      requested_at: now,
      updated_at: now,
      message: `Queued scrape for List ${listNum}...`,
    };

    await Promise.all([
      store.setRecord({ key: 'scrape_request', value: scrapeRequest as any }),
      store.setRecord({ key: 'active_list', value: listNum }),
    ]);

    const queue = (qRec?.value as unknown as MediaItem[]) || [];
    return NextResponse.json(
      { request: scrapeRequest, listCounts: computeListCounts(queue) },
      { status: 202 }
    );
  } catch (err: any) {
    return NextResponse.json({ error: err.message }, { status: 500 });
  }
}
```

- [ ] **Step 3: Verify TypeScript, tests, and Next.js build**

Run: `cd web && node --test src/lib/library.test.mjs && npx tsc --noEmit && npm run build`
Expected: PASS, exit 0.

- [ ] **Step 4: Commit**

```bash
git add web/src/lib/types.ts web/src/app/api/scrape/route.ts
git commit -m "feat(web): add /api/scrape endpoint backed by Apify scrape_request record"
```

---

### Task 2: Two-Way KV Sync & Remote Scrape Execution in `bot.py`

**Files:**
- Modify: `bot.py`

**Behavior:**
- `sync_with_kv_job` runs every 15s (starting at `first=10`) inside `post_init` via `application.job_queue.run_repeating`.
- Reads `active_list`, `list1_url`, `list2_url`, `media_filter`, `queue`, and `scrape_request` from Apify KV in a thread executor (never blocking Telegram's asyncio loop).
- Reconciles in-memory `active_list`, `list1_url`, `list2_url`, `custom_list_url`, `media_filter`, and adopts KV `queue` whenever KV differs and no local scrape lock is held (preventing `bot.py` from resurrecting iOS-reviewed items!).
- If `scrape_request.status == "pending"`:
  - Immediately marks it `"running"` in KV.
  - Extracts media for `scrape_request["list_num"]` (`1` or `2`).
  - Re-reads **fresh KV `queue`** right before merging so any likes/skips made in iOS during the scrape are preserved.
  - Prepends brand-new items tagged with `source_list` and `source_list_num`, saves `queue` + `history`, and updates `scrape_request` to `"done"` (with `added` count) or `"error"` (with error string).
- Updates `auto_scrape_job` to check per-list counts (`list1_count < 15` or `list2_count < 15` if configured) and re-read fresh KV `queue` before saving.

- [ ] **Step 1: Add `_fetch_kv_keys`, `_reconcile_from_kv`, `_run_targeted_scrape`, and `sync_with_kv_job` to `bot.py`**

- [ ] **Step 2: Register `application.job_queue.run_repeating(sync_with_kv_job, interval=15, first=10)` in `post_init`**

- [ ] **Step 3: Upgrade `auto_scrape_job` to check per-list counts and use `_run_targeted_scrape`**

- [ ] **Step 4: Syntax-check `bot.py` and verify helper logic**

Run: `python -m py_compile bot.py`
Expected: exit 0.

- [ ] **Step 5: Commit**

```bash
git add bot.py
git commit -m "feat(bot): add 15s two-way Apify KV sync, remote scrape handler, and per-list auto-scrape"
```

---

### Task 3: Add `ScrapeRequest` & `/api/scrape` Calls to `CurationCore`

**Files:**
- Modify: `ios/CurationCore/Sources/CurationCore/Models.swift`
- Modify: `ios/CurationCore/Sources/CurationCore/APIClient.swift`
- Modify: `ios/CurationCore/Tests/CurationCoreTests/CurationCoreTests.swift`

- [ ] **Step 1: Add `ScrapeRequest`, `ScrapeStatusResponse`, `ScrapeTriggerResponse` to `Models.swift`**
- [ ] **Step 2: Add `fetchScrapeStatus()` and `requestScrape(listNum:targetCount:)` to `APIClient.swift`**
- [ ] **Step 3: Add decoding unit test for `ScrapeStatusResponse` in `CurationCoreTests.swift`**
- [ ] **Step 4: Commit**

```bash
git add ios/CurationCore
git commit -m "feat(ios): add scrape status and trigger API support to CurationCore"
```

---

### Task 4: Self-Refreshing `QueueViewModel` & Live Sync UI in `QueueView`

**Files:**
- Modify: `ios/CurationApp/ViewModels/QueueViewModel.swift`
- Modify: `ios/CurationApp/Views/Queue/QueueView.swift`
- Modify: `ios/project.yml`
- Modify: `.agents/AGENTS.md`

- [ ] **Step 1: Add silent sync & scrape orchestration to `QueueViewModel`**
  - `lastSyncedAt: Date?`
  - `isScraping: Bool`
  - `scrapeMessage: String?`
  - `refreshInBackground()` — skips if `isLoading`, `actionQueue` has pending actions (`await actionQueue.pendingCount > 0`), or `lastSyncedAt` < 15s ago. Diff-merges fresh `queue` without flashing a loading spinner or disturbing the currently playing item if it's still in the queue!
  - `triggerScrape(forList:)` — calls `POST /api/scrape`, polls `GET /api/scrape` every 3s up to 20 tries (60s), updates `scrapeMessage`, and calls `loadInitial()` when `status == "done"`.
- [ ] **Step 2: Wire automatic sync triggers in `QueueView`**
  - On `scenePhase == .active`: if `lastSyncedAt` is `nil` or older than 20s, run `vm.refreshInBackground()`.
  - On switching back to Queue tab (`isTabActive == true`): run `vm.refreshInBackground()`.
  - Repeating 60s task while Queue tab is active to pull any Telegram changes silently.
  - On `emptyQueueView`: replace static `"Run /scrape on Telegram"` copy with a **`Scrape List N`** button + live spinner/status message when `vm.isScraping`, and auto-trigger `vm.triggerScrape(forList:)` once when the user switches to an empty list (with a 60s per-list cooldown so it never loops!).
- [ ] **Step 3: Bump `ios/project.yml` to `1.27.0` (`6`), update `.agents/AGENTS.md` with `Swift-Sync`, commit, tag, and push**

---

### Task 5: Verify Live Deploy & Build `CurationApp-1.27.0-b6.ipa`

- [ ] Wait for Vercel auto-deploy of `/api/scrape` and verify `GET /api/scrape` returns `200 OK` with `listCounts`.
- [ ] Watch GitHub Actions **Build iOS IPA** run until green (`swift test` + `xcodebuild`).
- [ ] Download and rename to `.github-ipa-temp/CurationApp-1.27.0-b6.ipa`, reveal in Explorer.
- [ ] Note: Remind the user to make sure their deployed Telegram bot (`bot.py` on Render/Zeabur/HF) redeploys from `main` so it picks up `sync_with_kv_job`!
