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
    const tweetUrls: string[] = [];
    const queryUrl = new URL(req.url).searchParams.get('tweetUrl') || '';
    if (queryUrl) tweetUrls.push(queryUrl);
    if (req.headers.get('content-type')?.includes('application/json')) {
      const body = await req.json().catch(() => ({}));
      if (Array.isArray(body?.tweetUrls)) {
        for (const url of body.tweetUrls) {
          if (typeof url === 'string' && url) tweetUrls.push(url);
        }
      }
    }
    const uniqueUrls = Array.from(new Set(tweetUrls));
    if (uniqueUrls.length === 0) {
      return NextResponse.json({ error: 'Missing tweetUrl' }, { status: 400 });
    }

    const store = await getStoreClient();
    const [savedRec, colRec] = await Promise.all([
      store.getRecord('saved_likes'),
      store.getRecord('collections'),
    ]);

    const saved = (savedRec?.value as unknown as SavedItem[]) || [];
    const collections = (colRec?.value as unknown as MediaCollection[]) || [];
    let updated = { saved, collections };
    for (const url of uniqueUrls) {
      updated = removeSavedItem(updated.saved, updated.collections, url);
    }

    await Promise.all([
      store.setRecord({ key: 'saved_likes', value: updated.saved as any }),
      store.setRecord({ key: 'collections', value: updated.collections as any }),
    ]);

    return NextResponse.json({ success: true, totalCount: updated.saved.length });
  } catch (err: any) {
    return NextResponse.json({ error: err.message }, { status: 500 });
  }
}
