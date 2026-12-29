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
