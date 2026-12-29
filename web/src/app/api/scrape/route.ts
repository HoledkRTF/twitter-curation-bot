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
