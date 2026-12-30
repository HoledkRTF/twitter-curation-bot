export interface MediaItem {
  tweet_url: string;
  text: string;
  screen_name?: string;
  type: 'video' | 'photo' | 'album';
  url: string;
  urls?: string[];
  thumbnail_url?: string;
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
