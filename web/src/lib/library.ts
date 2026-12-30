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
    thumbnail_url: item.thumbnail_url,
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
