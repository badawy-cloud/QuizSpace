/**
 * What a student sees when Cosmo fails. A provider name, a model name and a status code are diagnostics, not an
 * explanation: they belong in the log, and the person gets one clean line in their own language.
 */
const PROVIDER_DIAGNOSTIC = /(failed \(\d{3}\)|rate.?limit|too many requests|\b(429|500|502|503|504)\b|xkiro|cohere|inception|mercury|workers ai|nvidia|nim|provider)/i;

export const COSMO_BUSY_TEXT = 'كوزمو مشغول دلوقتي ومقدرتش أرد. جرّب تاني بعد دقيقة.';
export const COSMO_BUSY_TEXT_EN = 'Cosmo is busy right now and could not answer. Try again in a minute.';
export const COSMO_IMAGE_UNREADABLE_TEXT = 'مش قادر أقرأ الصورة دلوقتي. جرّب تاني بعد شوية.';
export const COSMO_IMAGE_UNREADABLE_TEXT_EN = 'I cannot read the picture right now. Try again in a little while.';
export const COSMO_GENERIC_TEXT = 'حدث خطأ أثناء معالجة الرد. اضغط إعادة المحاولة.';
export const COSMO_GENERIC_TEXT_EN = 'Something went wrong while answering. Tap retry.';

/** True when the message is the provider's own words and must not be shown. */
export const isProviderDiagnostic = (message: string): boolean => PROVIDER_DIAGNOSTIC.test(message);

export interface CosmoErrorContext {
  /** The request carried a picture or a scan and not one page of it could be transcribed. */
  imageUnreadable?: boolean;
}

/**
 * The line to put on screen: the app's own Arabic for a provider problem, the original text for a real one.
 * A picture that could not be read says so: "Cosmo is busy" would leave the person retrying the same photo
 * forever, and the thing that failed is the reading of their page, not the chat.
 */
export function cosmoErrorMessage(error: unknown, isAr: boolean, context: CosmoErrorContext = {}): string {
  const raw = error instanceof Error ? error.message.trim() : '';
  // Our own request deadline surfaces as an AbortError from fetch ("signal is aborted without reason").
  // That is the app's clock running out, not something a student should read.
  const name = error && typeof error === 'object' && 'name' in error ? String((error as { name: unknown }).name) : '';
  if (name === 'AbortError' || /^signal is aborted/i.test(raw)) return isAr ? COSMO_BUSY_TEXT : COSMO_BUSY_TEXT_EN;
  const silent = !raw || raw === 'empty' || isProviderDiagnostic(raw);
  if (silent && context.imageUnreadable) return isAr ? COSMO_IMAGE_UNREADABLE_TEXT : COSMO_IMAGE_UNREADABLE_TEXT_EN;
  if (!raw || raw === 'empty') return isAr ? COSMO_GENERIC_TEXT : COSMO_GENERIC_TEXT_EN;
  if (isProviderDiagnostic(raw)) return isAr ? COSMO_BUSY_TEXT : COSMO_BUSY_TEXT_EN;
  return raw.slice(0, 300);
}
