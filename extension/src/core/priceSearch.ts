import type { CheckoutLineItem, SearchCitation } from './types';

export interface PriceSearchDraft {
  currency: string;
  amountMinor: number | null;
  items?: CheckoutLineItem[];
}

export type PriceSearchBlock =
  | { kind: 'text'; text: string }
  | { kind: 'offer'; title: string; price: string; note: string; listingUrl?: string };

export function needsSearchProduct(title: string): boolean {
  return !title.trim() || /(?:^|\s)checkout order\s*$/i.test(title) ||
    /^(?:checkout|order summary|(?:shopping )?cart|your order|your cart)$/i.test(title.trim());
}

export function checkoutSearchTitle(title: string, pageUrl: string): string {
  const host = URL.parse(pageUrl)?.hostname.toLowerCase();
  if ((host === 'xbox.com' || host?.endsWith('.xbox.com')) && !/\bxbox\b/i.test(title)) {
    return `${title} for Xbox`;
  }
  return title;
}

export function searchSourceUrl(uri: string): URL | null {
  const url = URL.parse(uri);
  return url && (url.protocol === 'https:' || url.protocol === 'http:') && !url.username && !url.password ? url : null;
}

export function parsePriceSearchText(summary: string, citations: SearchCitation[] = []): PriceSearchBlock[] {
  const blocks: PriceSearchBlock[] = [];
  const offers: Array<{ start: number; offer: Extract<PriceSearchBlock, { kind: 'offer' }> }> = [];
  let offer: Extract<PriceSearchBlock, { kind: 'offer' }> | undefined;

  for (const match of summary.matchAll(/[^\r\n]+/g)) {
    const [raw] = match;
    const line = raw.trim();
    if (!line || /^[-*_]{3,}$/.test(line)) continue;
    const content = line.replace(/^(?:[-*+]\s+|\d+[.)]\s+)/, '');
    const text = content.replace(/^#{1,6}\s+/, '').replace(/\*\*|__|`/g, '')
      .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
      .replace(/(?:\bGH[SC]|GH[₵¢])\s*(?=\d)/gi, 'GH₵\u00a0')
      .trim();
    if (!text) continue;
    const price = text.match(/^(?:(?:typical|estimated)\s+)?price\s*:\s*(.+)$/i);
    const note = text.replace(/^(?:why it saves money|why|note):\s*/i, '');
    if (price && offer) {
      offer.price = price[1];
    } else if (/^#{2,6}\s+/.test(content) || (content !== line && /^\*\*[^*]+\*\*:?$/.test(content))) {
      offer = { kind: 'offer', title: text.replace(/:$/, ''), price: '', note: '' };
      blocks.push(offer);
      offers.push({ start: match.index, offer });
    } else if (offer) {
      offer.note = [offer.note, note].filter(Boolean).join(' ');
    } else {
      blocks.push({ kind: 'text', text });
    }
  }

  for (const [index, { start, offer }] of offers.entries()) {
    const end = offers[index + 1]?.start ?? summary.length;
    const sources = citations.flatMap(({ text, source }) => {
      const position = text ? summary.indexOf(text) : -1;
      if (position < start || position + text.length > end || summary.indexOf(text, position + 1) >= 0) return [];
      return searchSourceUrl(source.uri) ? [source] : [];
    });
    const merchant = offer.title.split(/\s+[—–-]\s+/)[0].toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
    const matching = merchant ? sources.find(({ title }) => title.toLowerCase().replace(/[^\p{L}\p{N}]/gu, '').includes(merchant)) : undefined;
    const distinct = new Set(sources.map(({ uri }) => uri));
    if (matching) offer.listingUrl = matching.uri;
    else if (distinct.size === 1) offer.listingUrl = sources[0].uri;
  }
  return blocks;
}
