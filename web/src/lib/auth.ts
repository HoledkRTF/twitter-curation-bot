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
