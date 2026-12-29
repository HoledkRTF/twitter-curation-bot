import { NextRequest, NextResponse } from 'next/server';
import { getStoreClient } from '@/lib/apify';
import { MediaItem, BotStats, SavedItem, MediaCollection } from '@/lib/types';
import { invalidateQueueCache } from '@/lib/cache';
import { addSavedItem, removeSavedItem } from '@/lib/library';
import { requireAuth } from '@/lib/auth';

async function dispatchTelegramMedia(botToken: string, channelId: string, item: MediaItem): Promise<void> {
  const escapedText = (item.text || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .slice(0, 800);
  const caption = `${escapedText}\n\n<a href="${item.tweet_url}">@${item.screen_name || 'author'}</a>`;

  let res: Response;
  if (item.type === 'album' && item.urls && item.urls.length > 1) {
    const media = item.urls.slice(0, 10).map((photoUrl, idx) => ({
      type: 'photo',
      media: photoUrl,
      ...(idx === 0 ? { caption, parse_mode: 'HTML' } : {}),
    }));

    res = await fetch(`https://api.telegram.org/bot${botToken}/sendMediaGroup`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ chat_id: channelId, media }),
      signal: AbortSignal.timeout(15000),
    });
  } else {
    const method = item.type === 'photo' ? 'sendPhoto' : 'sendVideo';
    const mediaParam = item.type === 'photo' ? 'photo' : 'video';

    res = await fetch(`https://api.telegram.org/bot${botToken}/${method}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        chat_id: channelId,
        [mediaParam]: item.url,
        caption,
        parse_mode: 'HTML',
      }),
      signal: AbortSignal.timeout(15000),
    });
  }

  if (!res.ok) {
    const detail = await res.text().catch(() => '');
    console.error(`Telegram ${item.type} dispatch failed (${res.status}): ${detail.slice(0, 300)}`);
  }
}

export const maxDuration = 30;

export async function POST(req: NextRequest) {
  const authError = requireAuth(req);
  if (authError) return authError;

  try {
    const body = await req.json();
    const { action, tweetUrl, item: undoItem, previousAction } = body;
    if (!action) {
      return NextResponse.json({ error: 'Missing action' }, { status: 400 });
    }

    const store = await getStoreClient();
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

    if (action === 'undo') {
      if (!undoItem) {
        return NextResponse.json({ error: 'Missing item for undo' }, { status: 400 });
      }
      if (!queue.some(i => i.tweet_url === undoItem.tweet_url)) {
        queue.unshift(undoItem);
      }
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

      return NextResponse.json({ success: true, remainingCount: queue.length });
    }

    if (!tweetUrl) {
      return NextResponse.json({ error: 'Missing tweetUrl' }, { status: 400 });
    }

    const itemIndex = queue.findIndex(item => item.tweet_url === tweetUrl);
    if (itemIndex === -1) {
      return NextResponse.json({ error: 'Item not found in queue' }, { status: 404 });
    }

    const item = queue[itemIndex];

    if (action === 'like') {
      stats.loved = (stats.loved || 0) + 1;
      savedLikes = addSavedItem(savedLikes, item);

      const botToken = process.env.TELEGRAM_BOT_TOKEN;
      const channelId = process.env.TELEGRAM_CHANNEL_ID;

      if (botToken && channelId) {
        // Await dispatch: serverless functions stop un-awaited work after the response.
        try {
          await dispatchTelegramMedia(botToken, channelId, item);
        } catch (err) {
          console.error('Telegram dispatch error:', err);
        }
      }
    } else if (action === 'skip') {
      stats.skipped = (stats.skipped || 0) + 1;
    }

    queue.splice(itemIndex, 1);
    invalidateQueueCache();

    const writes = [
      store.setRecord({ key: 'queue', value: queue as any }),
      store.setRecord({ key: 'bot_stats', value: stats as any }),
    ];
    if (action === 'like') {
      writes.push(store.setRecord({ key: 'saved_likes', value: savedLikes as any }));
    }
    await Promise.all(writes);

    return NextResponse.json({ success: true, remainingCount: queue.length });
  } catch (err: any) {
    return NextResponse.json({ error: err.message }, { status: 500 });
  }
}
