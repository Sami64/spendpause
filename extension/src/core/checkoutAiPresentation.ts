import type { ParsedPurchaseCheck } from './types';

export function checkoutAiMode(allowsCloud: boolean): string {
  return allowsCloud ? 'On-device first · Cloud fallback allowed' : 'On-device only';
}

export function checkoutModelLabel(check: ParsedPurchaseCheck): string | null {
  if (!check.modelName || check.inferenceSource === 'MANUAL') return null;
  const model = check.modelName === 'gemini-nano' ? 'Gemini Nano' : check.modelName;
  return `${model} · Firebase AI Logic`;
}
