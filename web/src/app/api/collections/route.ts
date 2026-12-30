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
    const { id, name, tweetUrl, tweetUrls, included } = await req.json();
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
    if (Array.isArray(tweetUrls) && typeof included === 'boolean') {
      for (const url of tweetUrls) {
        if (typeof url === 'string' && url) {
          collections = setCollectionMembership(collections, id, url, included);
        }
      }
    } else if (typeof tweetUrl === 'string' && tweetUrl && typeof included === 'boolean') {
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
