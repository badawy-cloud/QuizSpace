/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { supabase, isSupabaseConfigured } from './supabaseClient';
import { isFirstAttemptNumber } from './attemptNumber';
import { Quiz, QuizCompletion, UserStats, Question, QuestionRating, Promotion, Coupon, SubscriptionPlan, AccountCategory, CouponUsage, Season, SeasonMember, RewardsSummary, RewardLevel, RewardBadge, RewardLedgerEntry, RewardLedgerPage, PdfExportRecord, VipTier, RewardChallenge, DailyGiftStatus, WeeklyTask, WeeklyVipLeaderboardEntry, MotivationUsageSummary, MotivationUsageTab, PendingEssayReview, GlobalLeaderboardUser, PlayerCounters } from '../types';
import { calculateUserLevel } from './levelingSystem';
import { cairoDateKey } from './cairoDate';
import { summarizeCompletions, PLAYER_STATS_UPDATED } from './playerStats';
import { createSingleFlight } from './singleFlight';
import { availableBadgeTiers, availableBadgeColors, availableNameColors, normalizeBadgeColor, normalizeBadgeTier, normalizeNameColor, BadgeTier, NameColorKey, BadgeColorKey } from '../components/PremiumNameTag';
import { normalizeKnowledgeDuelPayload, normalizeLearningSeasonPayload, normalizeMotivationUsageSummary, normalizePersonalLearningImprovement, normalizeSmartReviewPayload } from './motivationData';
import { resolveProfileImageUrl } from '../constants/profileAssets';
import { isGuestIdentity } from './guestIdentity';
import { enqueueOfflineEvent, isOnline, newOfflineEventId, registerOfflineHandler } from './offlineQueue';
import { cacheEnteredQuiz, loadCachedQuiz, prefetchQuizOfflinePack } from './quizOfflinePack';
import {
  QUIZ_QUESTION_MEDIA_BUCKET,
  QUIZ_QUESTION_MEDIA_MAX_BYTES,
  fileExtensionForImageMimeType,
  isDurableQuestionImageUrl,
  parseInlineImageDataUrl,
} from './questionMedia';
import { formatChatCode } from '../utils/chatCode';
import { prepareCoverImage, type PreparedCoverImage } from './coverImage';
import { prepareAvatarImage, type PreparedAvatarImage } from './avatarImage';
import { normalizeArabicText } from './arabicText';
import { changedProfileFields } from './profileWriteGuard';
import { handleFormatError, normalizeHandle } from './handleFormat';

export { handleFormatError, normalizeHandle, RESERVED_HANDLES } from './handleFormat';
import { requestQuizClassification } from '../services/aiWorkerClient';
import type { VerificationBadgeData } from '../components/VerificationBadge';

// System/bot pseudo-accounts (AI AI, admin broadcasts). Every row in
// `users` is required to have a valid UUID `uid` — a trigger
// (sync_users_id) casts uid::uuid on every insert, so plain strings like
// 'admin-cosmo' fail with "invalid input syntax for type uuid". These fixed
// UUIDs are what the matching system user rows must be created with (see
// fix_system_users_fk.sql) — use these constants everywhere instead of the
// old literal strings.
export const COSMO_ADMIN_UID = '00000000-0000-4000-8000-000000000001';
export const COSMO_SYSTEM_UID = '00000000-0000-4000-8000-000000000002';

// Read-only catalogues (subscription plans, reward store) are asked for by several
// screens in the same minute; one shared read held for 30s serves them all. Admin
// writes below invalidate their catalogue, so an edit is never hidden by the hold.
// Coupons are deliberately NOT here: a coupon is always read live from Supabase.
const subscriptionPlansFlights = createSingleFlight<SubscriptionPlan[]>({ ttlMs: 30_000, failureBackoffMs: 5_000 });
const rewardStoreFlights = createSingleFlight<any[]>({ ttlMs: 30_000, failureBackoffMs: 5_000 });
// Polled lists (community feed, direct messages) get in-flight dedupe only
// (ttl 0): overlapping polls share one request, but the next poll after a post
// or a send always reads fresh.
const communityPostsFlights = createSingleFlight<any[]>({ ttlMs: 0, failureBackoffMs: 0 });
const directMessagesFlights = createSingleFlight<any[]>({ ttlMs: 0, failureBackoffMs: 0 });
// The bookmark list is asked for by every quiz card on a page, and the catalogue by every screen
// that draws one. Each card used to fill its own cache only after its own request came back, so a
// page of eight cards fired eight identical reads of the same list before the first one answered.
// One shared read per key serves them all; a write drops its own key so the next read is fresh.
const bookmarkFlights = createSingleFlight<string[]>({ ttlMs: 15_000, failureBackoffMs: 4_000 });
const quizCatalogFlights = createSingleFlight<Quiz[]>({ ttlMs: 10_000, failureBackoffMs: 3_000 });

// Catalogues (plans, store items, coupons) are read whole by their screens —
// a lookup by id must not miss because the row sat past a cap. They still
// read in bounded pages: keep asking until a short page says that was all.
// Feed-like lists do not use this; they page through «عرض المزيد» instead.
async function fetchAllPages<T>(
  pageSize: number,
  fetchPage: (offset: number) => PromiseLike<{ data: T[] | null; error: unknown }>,
): Promise<T[]> {
  const rows: T[] = [];
  for (let offset = 0; ; offset += pageSize) {
    const { data, error } = await fetchPage(offset);
    if (error) throw error;
    const page = data || [];
    rows.push(...page);
    if (page.length < pageSize) return rows;
  }
}

// ---------------- SUPABASE STORAGE UPLOAD HELPERS ----------------

export async function persistQuestionImageDataUrl(
  userId: string,
  imageUrl: string,
  assetId: string,
): Promise<string> {
  const normalizedUrl = imageUrl.trim();
  if (!normalizedUrl) return '';
  if (isDurableQuestionImageUrl(normalizedUrl)) return normalizedUrl;

  const parsed = parseInlineImageDataUrl(normalizedUrl);
  if (!parsed) {
    throw new Error('صيغة صورة السؤال غير مدعومة أو انتهت صلاحيتها. أعد اختيار الصورة ثم حاول مرة أخرى.');
  }
  if (parsed.bytes.byteLength > QUIZ_QUESTION_MEDIA_MAX_BYTES) {
    throw new Error('حجم صورة السؤال أكبر من 10 ميجابايت. اختر صورة أصغر للحفاظ على سرعة الاختبار.');
  }
  if (!userId || !isSupabaseConfigured) {
    throw new Error('لا يمكن حفظ صورة السؤال قبل الاتصال الآمن بالتخزين.');
  }

  const safeUserId = userId.replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 80);
  const safeAssetId = assetId.replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 100) || crypto.randomUUID();
  const extension = fileExtensionForImageMimeType(parsed.mimeType);
  const storagePath = `${safeUserId}/questions/${safeAssetId}.${extension}`;
  const fileBuffer = new ArrayBuffer(parsed.bytes.byteLength);
  new Uint8Array(fileBuffer).set(parsed.bytes);
  const { error } = await supabase.storage.from(QUIZ_QUESTION_MEDIA_BUCKET).upload(
    storagePath,
    new Blob([fileBuffer], { type: parsed.mimeType }),
    {
      contentType: parsed.mimeType,
      cacheControl: '31536000',
      upsert: true,
    },
  );
  if (error) throw new Error('تعذر حفظ صورة السؤال في التخزين الآمن. حاول مرة أخرى.');

  const { data } = supabase.storage.from(QUIZ_QUESTION_MEDIA_BUCKET).getPublicUrl(storagePath);
  if (!data?.publicUrl) throw new Error('تعذر إنشاء رابط صورة السؤال.');
  return data.publicUrl;
}

export async function persistQuestionImages(
  userId: string,
  questions: Array<{ id?: string; imageUrl?: string }>,
): Promise<void> {
  for (let index = 0; index < questions.length; index += 1) {
    const question = questions[index];
    if (!question.imageUrl || !question.imageUrl.startsWith('data:')) continue;
    question.imageUrl = await persistQuestionImageDataUrl(
      userId,
      question.imageUrl,
      question.id || `question-${index}`,
    );
  }
}

export async function uploadCoverImage(
  userId: string,
  file: File,
  prepare: (file: Blob) => Promise<PreparedCoverImage> = prepareCoverImage,
): Promise<string | null> {
  if (!isSupabaseConfigured) return null;
  try {
    // Covers used to be stored exactly as picked (a 4 MB camera photo stayed 4 MB).
    // They are shrunk and encoded as webp here so every profile read stays light.
    const prepared = await prepare(file);
    const path = `covers/${userId}_${Date.now()}.${prepared.extension}`;
    const { error } = await supabase.storage.from('avatars').upload(path, prepared.blob, {
      cacheControl: '31536000',
      upsert: true,
      contentType: prepared.contentType,
    });
    if (error) {
      console.error('Cover upload error:', error.message);
      return null;
    }
    const { data: { publicUrl } } = supabase.storage.from('avatars').getPublicUrl(path);
    if (publicUrl) {
      try {
        const { error: dbError } = await supabase
          .from('users')
          .update({ cover_url: publicUrl, updated_at: new Date().toISOString() })
          .eq('uid', userId);
        if (dbError) {
          console.warn('Cover db update warning:', dbError.message);
        }
      } catch (dbEx) {
        console.warn('Cover db update exception:', dbEx);
      }
    }
    return publicUrl;
  } catch (e) {
    console.error('Cover upload exception:', e);
    return null;
  }
}

export async function uploadAvatar(
  userId: string,
  file: File,
  prepare: (file: Blob) => Promise<PreparedAvatarImage> = prepareAvatarImage,
): Promise<string | null> {
  if (!isSupabaseConfigured) return null;
  try {
    // The avatar is drawn at 176 px at most, but the file used to be stored whole
    // and labelled webp whatever it really was. Store the small image, labelled
    // with the type actually stored.
    const prepared = await prepare(file);
    const fileName = `profile.${prepared.extension}`;
    const path = `avatars/${userId}/${fileName}`;
    const { error } = await supabase.storage.from('avatars').upload(path, prepared.blob, {
      cacheControl: '31536000',
      contentType: prepared.contentType,
      upsert: true,
    });
    if (error) {
      console.error('Avatar upload error:', error.message);
      return null;
    }
    const { data: legacyFiles } = await supabase.storage.from('avatars').list(`avatars/${userId}`);
    const stalePaths = (legacyFiles || [])
      .map((entry) => entry.name)
      .filter((name) => name && name !== fileName)
      .map((name) => `avatars/${userId}/${name}`);
    if (stalePaths.length) await supabase.storage.from('avatars').remove(stalePaths);
    const { data: { publicUrl } } = supabase.storage.from('avatars').getPublicUrl(path);
    return `${publicUrl}?v=${Date.now()}`;
  } catch (e) {
    console.error('Avatar upload exception:', e);
    return null;
  }
}

export async function clearAvatar(userId: string): Promise<void> {
  if (!isSupabaseConfigured || !userId) return;
  await supabase.storage.from('avatars').remove([`avatars/${userId}/profile.webp`]);
  const { error } = await supabase.from('users').update({ photo_url: '' }).eq('uid', userId);
  if (error) throw error;
}

/** Matches the avatars bucket limit (10 MB) so failures surface before upload. */
export const VERIFICATION_BADGE_MAX_BYTES = 10 * 1024 * 1024;

export async function uploadVerificationBadgeImage(adminId: string, file: File): Promise<string | null> {
  if (!isSupabaseConfigured || !adminId) return null;
  if (!file.type.startsWith('image/')) throw new Error('invalid-type');
  if (file.size > VERIFICATION_BADGE_MAX_BYTES) throw new Error('too-large');
  const ext = file.name.split('.').pop()?.toLowerCase().replace(/[^a-z0-9]/g, '') || 'png';
  const path = `verification-badges/${adminId}/${crypto.randomUUID()}.${ext}`;
  const { error } = await supabase.storage.from('avatars').upload(path, file, {
    cacheControl: '31536000', upsert: false, contentType: file.type,
  });
  if (error) throw error;
  return supabase.storage.from('avatars').getPublicUrl(path).data.publicUrl || null;
}

function mapVerificationBadge(row: any): VerificationBadgeData {
  return { id: String(row.id), name: String(row.name || ''), nameAr: String(row.name_ar || row.name || ''), imageUrl: String(row.image_url || ''), description: String(row.description || ''), descriptionAr: String(row.description_ar || '') };
}

const BADGE_CACHE_TTL_MS = 10 * 60 * 1000;
const BADGE_CACHE_KEY = 'qs.verificationBadges.v1';
const badgeCache = new Map<string, { at: number; badges: VerificationBadgeData[] }>();
const badgeInflight = new Map<string, Promise<VerificationBadgeData[]>>();

function readBadgeCache(key: string): { at: number; badges: VerificationBadgeData[] } | null {
  const mem = badgeCache.get(key);
  if (mem) return mem;
  try {
    const raw = localStorage.getItem(`${BADGE_CACHE_KEY}.${key}`);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as { at: number; badges: VerificationBadgeData[] };
    if (typeof parsed?.at === 'number' && Array.isArray(parsed.badges)) { badgeCache.set(key, parsed); return parsed; }
  } catch { /* storage unavailable or corrupt: ignore */ }
  return null;
}

export function clearVerificationBadgeCache(): void {
  badgeCache.clear();
  try { for (const k of ['all', 'active']) localStorage.removeItem(`${BADGE_CACHE_KEY}.${k}`); } catch { /* ignore */ }
}

/**
 * Ids of the verification badges this account may actually wear. The server decides, using the same
 * predicate set_active_verification_badge enforces, so the picker cannot offer a badge the save refuses.
 */
export async function getSelectableVerificationBadgeIds(): Promise<Set<string>> {
  if (!isSupabaseConfigured) return new Set();
  try {
    const { data, error } = await supabase.rpc('get_selectable_verification_badges');
    if (error) return new Set();
    const rows = Array.isArray(data) ? data : [];
    return new Set(rows.map((row: any) => String(typeof row === 'string' ? row : (row?.id ?? ''))).filter(Boolean));
  } catch {
    return new Set();
  }
}

async function fetchVerificationBadges(includeInactive: boolean): Promise<VerificationBadgeData[]> {
  let query = supabase.from('verification_badges').select('id, name, name_ar, image_url, description, description_ar, is_active, sort_order').order('sort_order', { ascending: true }).order('created_at', { ascending: true });
  if (!includeInactive) query = query.eq('is_active', true);
  const { data, error } = await query;
  if (error) throw error;
  // The profile picker uses the complete active catalog, including the violet check.
  return (data || []).map(mapVerificationBadge);
}

/**
 * Catalog read with a 10 minute cache (memory + localStorage). A cached copy is returned at once and,
 * once it is older than the TTL, refreshed in the background (stale-while-revalidate). Concurrent callers
 * share one request, so a burst of components mounting together makes a single Supabase call.
 */
export async function getVerificationBadges(includeInactive = false): Promise<VerificationBadgeData[]> {
  if (!isSupabaseConfigured) return [];
  const key = includeInactive ? 'all' : 'active';
  const refresh = (): Promise<VerificationBadgeData[]> => {
    const running = badgeInflight.get(key);
    if (running) return running;
    const job = fetchVerificationBadges(includeInactive)
      .then((badges) => {
        const entry = { at: Date.now(), badges };
        badgeCache.set(key, entry);
        try { localStorage.setItem(`${BADGE_CACHE_KEY}.${key}`, JSON.stringify(entry)); } catch { /* quota: ignore */ }
        return badges;
      })
      .finally(() => { badgeInflight.delete(key); });
    badgeInflight.set(key, job);
    return job;
  };
  const cached = readBadgeCache(key);
  if (cached) {
    if (Date.now() - cached.at > BADGE_CACHE_TTL_MS) void refresh().catch(() => undefined);
    return cached.badges;
  }
  return refresh();
}

export async function getPublicVerificationBadge(userId: string): Promise<VerificationBadgeData | null> {
  if (!isSupabaseConfigured || !userId) return null;
  const { data, error } = await supabase.rpc('get_public_verification_badge', { p_user_id: userId });
  if (error) return null;
  const row = Array.isArray(data) ? data[0] : data;
  return row ? mapVerificationBadge(row) : null;
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function setActiveVerificationBadge(badgeId: string | null): Promise<void> {
  // Guard: the column/RPC are UUID-typed; never send a non-UUID id to Postgres.
  if (badgeId && !UUID_RE.test(badgeId)) throw new Error('Verification mark is not available right now.');
  const { error } = await supabase.rpc('set_active_verification_badge', { p_badge_id: badgeId || null });
  if (error) throw error;
}

/**
 * Admin support path: set or clear the verification badge on any account, subscriber or not.
 * Subscribers use setActiveVerificationBadge; this one is refused for anyone who is not an admin,
 * and every call is written to the admin audit log with the acting admin, the target and both values.
 */
export async function adminSetUserVerificationBadge(
  targetUid: string,
  badgeId: string | null,
): Promise<{ ok: boolean; previousBadgeId: string | null }> {
  const target = (targetUid || '').trim();
  if (!UUID_RE.test(target)) throw new Error('Enter the account id (a UUID) of the user who needs the badge.');
  if (badgeId && !UUID_RE.test(badgeId)) throw new Error('Verification mark is not available right now.');
  const { data, error } = await supabase.rpc('admin_set_user_verification_badge', {
    p_target_uid: target,
    p_badge_id: badgeId || null,
  });
  if (error) throw error;
  const row = Array.isArray(data) ? data[0] : data;
  return { ok: row?.ok === true, previousBadgeId: row?.previous_badge_id ?? null };
}

/**
 * Telegram-style single mark: a user shows either the purple check (badge_tier
 * 'premium') OR one image badge from the catalog, never both. Only the parts
 * that actually change are written.
 */
export async function setProfileMark(
  userId: string,
  next: { tier: BadgeTier; badgeId: string | null },
  current: { tier: BadgeTier; badgeId: string | null },
  nameColor: NameColorKey,
  badgeColor: BadgeColorKey
): Promise<void> {
  const nextTier: BadgeTier = next.badgeId ? 'none' : next.tier;
  const nextBadgeId = nextTier === 'premium' ? null : next.badgeId;
  if (nextTier !== current.tier) {
    await updateBadgeAndNameColor(userId, nextTier, nameColor, nextTier === 'premium' ? 'purple' : badgeColor);
  }
  if (nextBadgeId !== (current.badgeId || null)) {
    await setActiveVerificationBadge(nextBadgeId);
  }
}

export async function createVerificationBadge(payload: { name: string; nameAr: string; imageUrl: string; description?: string; descriptionAr?: string }): Promise<VerificationBadgeData> {
  const { data, error } = await supabase.from('verification_badges').insert({ name: payload.name.trim(), name_ar: payload.nameAr.trim(), image_url: payload.imageUrl, description: payload.description?.trim() || '', description_ar: payload.descriptionAr?.trim() || '' }).select('id, name, name_ar, image_url, description, description_ar').single();
  if (error) throw error;
  clearVerificationBadgeCache();
  return mapVerificationBadge(data);
}

export async function deleteVerificationBadge(id: string): Promise<void> {
  const { error } = await supabase.from('verification_badges').delete().eq('id', id);
  if (error) throw error;
  clearVerificationBadgeCache();
}

const PDF_EXPORT_BUCKET = 'quiz-pdf-exports';
const PDF_EXPORT_MAX_BYTES = 5 * 1024 * 1024;

function mapPdfExportRecord(row: any): PdfExportRecord {
  return {
    id: String(row.id),
    quizId: row.quiz_id ? String(row.quiz_id) : undefined,
    quizTitle: String(row.quiz_title || 'اختبار Quiz Space'),
    questionCount: Number(row.question_count || 0),
    fileName: String(row.file_name || 'quiz.pdf'),
    storagePath: String(row.storage_path),
    fileSizeBytes: Number(row.file_size_bytes || 0),
    createdAt: String(row.created_at),
  };
}

export async function savePdfExport(
  userId: string,
  quiz: Quiz,
  bytes: Uint8Array,
  fileName: string,
): Promise<PdfExportRecord> {
  if (!userId || !isSupabaseConfigured) throw new Error('PDF export history is unavailable.');
  if (!bytes.byteLength || bytes.byteLength > PDF_EXPORT_MAX_BYTES) {
    throw new Error('PDF export must be smaller than 5 MB to be saved.');
  }

  const exportId = crypto.randomUUID();
  const storagePath = `${userId}/${exportId}.pdf`;
  const safeFileName = fileName.replace(/[\\/:*?"<>|\n\r]+/g, '_').slice(0, 180) || 'quiz.pdf';
  const pdfBuffer = new ArrayBuffer(bytes.byteLength);
  new Uint8Array(pdfBuffer).set(bytes);
  const { error: uploadError } = await supabase.storage.from(PDF_EXPORT_BUCKET).upload(
    storagePath,
    new Blob([pdfBuffer], { type: 'application/pdf' }),
    { contentType: 'application/pdf', cacheControl: '31536000', upsert: false },
  );
  if (uploadError) throw uploadError;

  const { data, error } = await supabase.from('pdf_export_history').insert({
    id: exportId,
    user_id: userId,
    quiz_id: quiz.id || null,
    quiz_title: String(quiz.title || 'اختبار Quiz Space').slice(0, 500),
    question_count: quiz.questions.length,
    file_name: safeFileName,
    storage_path: storagePath,
    file_size_bytes: bytes.byteLength,
  }).select('id, quiz_id, quiz_title, question_count, file_name, storage_path, file_size_bytes, created_at').single();

  if (error) {
    await supabase.storage.from(PDF_EXPORT_BUCKET).remove([storagePath]);
    throw error;
  }
  return mapPdfExportRecord(data);
}

export async function getPdfExportHistory(userId: string, limit = 30): Promise<PdfExportRecord[]> {
  if (!userId || !isSupabaseConfigured) return [];
  const safeLimit = Math.min(50, Math.max(1, limit));
  const { data, error } = await supabase
    .from('pdf_export_history')
    .select('id, quiz_id, quiz_title, question_count, file_name, storage_path, file_size_bytes, created_at')
    .eq('user_id', userId)
    .order('created_at', { ascending: false })
    .limit(safeLimit);
  if (error) throw error;
  return (data || []).map(mapPdfExportRecord);
}

export async function getPdfExportSignedUrl(userId: string, record: PdfExportRecord): Promise<string> {
  if (!userId || !isSupabaseConfigured || !record.storagePath.startsWith(`${userId}/`)) {
    throw new Error('This PDF download is not available for the current account.');
  }
  const { data, error } = await supabase.storage.from(PDF_EXPORT_BUCKET).createSignedUrl(record.storagePath, 120);
  if (error || !data?.signedUrl) throw error || new Error('PDF download link could not be created.');
  return data.signedUrl;
}

// ---------------- LOCAL STORAGE FALLBACK HELPERS ----------------
// NOTE: the previous local user mock (MOCK_PROFILES / getLocalUsers / saveLocalUsers)
// was removed. It seeded is_premium:true into localStorage for an "admin" profile and
// checkUserPremiumStatus() read it before ever touching Supabase, which meant premium
// status could be spoofed entirely client-side via devtools. Users are now sourced from
// Supabase exclusively; see checkUserPremiumStatus, getUserProfileStats, getAllProfiles.

// NOTE: seed rows (welcome community post, welcome notification, demo coupons)
// now live in Supabase migrations instead of client-side localStorage fallbacks.
// See 20260725_seed_welcome_community_post.sql and 20260727_seed_welcome_notification.sql.

// ---------------- VERIFIED BADGE / NAME COLOR (SUPABASE DIRECT) ----------------
// Deliberately separate from saveUserProfile: the allowed badge_tier/name_color
// values depend on the user's *current, server-verified* plan, not on anything
// the client claims. We re-read is_premium/plan_name from the DB here rather
// than trusting a prop passed in, so a client can't request a Diamond badge
// while actually on a Free plan.
function planNameToTier(planName: string | null | undefined): 'Free' | 'Silver' | 'Gold' | 'Diamond' {
  const p = (planName || '').toLowerCase();
  if (p.includes('diamond') || p.includes('ماس')) return 'Diamond';
  if (p.includes('gold') || p.includes('ذهب')) return 'Gold';
  if (p.includes('silver') || p.includes('فض')) return 'Silver';
  return 'Free';
}

export async function updateBadgeAndNameColor(
  userId: string,
  badgeTier: BadgeTier,
  nameColor: NameColorKey,
  badgeColor: BadgeColorKey = 'blue'
): Promise<void> {
  if (!userId) return;
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; cannot update badge/name color.');

  const { data: userRow, error: fetchError } = await supabase.from('users').select('is_premium, plan_name').eq('uid', userId).single();
  if (fetchError) {
    console.error('Error verifying plan before badge update:', fetchError);
    throw fetchError;
  }
  if (!userRow?.is_premium) {
    throw new Error('This feature requires an active premium subscription.');
  }

  const plan = planNameToTier(userRow.plan_name);
  if (!availableBadgeTiers(plan).includes(badgeTier)) {
    throw new Error(`Badge tier "${badgeTier}" is not available on the ${plan} plan.`);
  }
  if (!availableNameColors(plan).includes(nameColor)) {
    throw new Error(`Name color "${nameColor}" is not available on the ${plan} plan.`);
  }
  if (!availableBadgeColors(plan).includes(badgeColor)) {
    throw new Error(`Badge color "${badgeColor}" is not available on the ${plan} plan.`);
  }

  // IMPORTANT: this MUST go through the RPC, not a plain
  // supabase.from('users').update(...). A raw client-side update to
  // badge_tier/name_color hits the protect_privileged_user_columns trigger,
  // which silently reverts those two columns back to their old values for
  // any non-admin caller — so the save looked successful but never actually
  // took effect. The RPC sets a transaction-local flag right before its own
  // UPDATE that tells the trigger to let this specific, already-validated
  // write through.
  const { error } = await supabase.rpc('update_badge_and_name_color', {
    p_badge_tier: badgeTier,
    p_name_color: nameColor,
    p_badge_color: badgeColor,
  });
  if (error) {
    console.error('Error updating badge/name color:', error);
    throw error;
  }
}


// Replaces the old global (non-user-scoped!) 'quiz_bookmarks_list' localStorage key.

export async function getBookmarkedQuizIds(userId: string): Promise<string[]> {
  if (!userId || !isSupabaseConfigured) return [];
  return bookmarkFlights.get(userId, async () => {
    const { data, error } = await supabase.from('bookmarks').select('quiz_id').eq('user_id', userId);
    if (error) {
      console.error('Error loading bookmarks:', error);
      return [];
    }
    return (data || []).map((r: any) => r.quiz_id);
  });
}

/** Drop a member's shared bookmark read, so the screen after a save or a removal reads it again. */
export function invalidateBookmarkedQuizIds(userId?: string): void {
  if (userId) bookmarkFlights.invalidate(userId);
  else bookmarkFlights.invalidateAll();
}

export async function addBookmark(userId: string, quizId: string): Promise<void> {
  if (!userId || !isSupabaseConfigured) throw new Error('Supabase is not configured; cannot bookmark.');
  // Offline or a dead road mid-send: the intent queues and the outbox
  // lands it in the background. Insert-or-already-there is idempotent.
  const queue = () =>
    enqueueOfflineEvent('bookmark_add', { user_id: userId, quiz_id: quizId, dedupe_key: `bookmark_add_${userId}_${quizId}` });
  if (!isOnline()) { queue(); invalidateBookmarkedQuizIds(userId); return; }
  try {
    const { error } = await supabase.from('bookmarks').insert({ id: crypto.randomUUID(), user_id: userId, quiz_id: quizId });
    if (error && error.code !== '23505') { // ignore unique-violation (already bookmarked)
      console.error('Error adding bookmark:', error.message);
      queue();
    }
  } catch { queue(); }
  invalidateBookmarkedQuizIds(userId);
}

export async function removeBookmark(userId: string, quizId: string): Promise<void> {
  if (!userId || !isSupabaseConfigured) throw new Error('Supabase is not configured; cannot remove bookmark.');
  const queue = () =>
    enqueueOfflineEvent('bookmark_remove', { user_id: userId, quiz_id: quizId, dedupe_key: `bookmark_remove_${userId}_${quizId}` });
  if (!isOnline()) { queue(); invalidateBookmarkedQuizIds(userId); return; }
  try {
    const { error } = await supabase.from('bookmarks').delete().eq('user_id', userId).eq('quiz_id', quizId);
    if (error) {
      console.error('Error removing bookmark:', error.message);
      queue();
    }
  } catch { queue(); }
  invalidateBookmarkedQuizIds(userId);
}

// ---------------- SOCIAL FOLLOWS HANDLERS ----------------

export async function getFollowersCount(userId: string): Promise<number> {
  if (!userId || !isSupabaseConfigured) return 0;
  try {
    const { count, error } = await supabase
      .from('follows')
      .select('id', { count: 'exact', head: true })
      .eq('following_id', userId);
    if (error) {
      console.warn('getFollowersCount error:', error.message);
      return 0;
    }
    return count || 0;
  } catch {
    return 0;
  }
}

export async function getFollowingCount(userId: string): Promise<number> {
  if (!userId || !isSupabaseConfigured) return 0;
  try {
    const { count, error } = await supabase
      .from('follows')
      .select('id', { count: 'exact', head: true })
      .eq('follower_id', userId);
    if (error) {
      console.warn('getFollowingCount error:', error.message);
      return 0;
    }
    return count || 0;
  } catch {
    return 0;
  }
}

export async function isFollowingUser(followerId: string, followingId: string): Promise<boolean> {
  if (!isSupabaseConfigured || !followerId || !followingId || followerId === followingId) return false;
  try {
    const { data, error } = await supabase
      .from('follows')
      .select('id')
      .eq('follower_id', followerId)
      .eq('following_id', followingId)
      .maybeSingle();
    if (error) return false;
    return Boolean(data);
  } catch {
    return false;
  }
}

export async function toggleFollowUser(
  followerId: string,
  followingId: string
): Promise<{ isFollowing: boolean; newFollowersCount: number }> {
  if (!isSupabaseConfigured || !followerId || !followingId || followerId === followingId) {
    return { isFollowing: false, newFollowersCount: 0 };
  }
  try {
    const already = await isFollowingUser(followerId, followingId);
    if (already) {
      const { error } = await supabase
        .from('follows')
        .delete()
        .eq('follower_id', followerId)
        .eq('following_id', followingId);
      if (error) console.warn('unfollow error:', error.message);
      const count = await getFollowersCount(followingId);
      return { isFollowing: false, newFollowersCount: count };
    } else {
      const id = `flw_${followerId.slice(0, 10)}_${followingId.slice(0, 10)}_${Date.now()}`;
      const { error } = await supabase
        .from('follows')
        .insert({ id, follower_id: followerId, following_id: followingId });
      if (error && error.code !== '23505') console.warn('follow error:', error.message);
      const count = await getFollowersCount(followingId);
      return { isFollowing: true, newFollowersCount: count };
    }
  } catch (e) {
    console.error('toggleFollowUser error:', e);
    const count = await getFollowersCount(followingId);
    return { isFollowing: false, newFollowersCount: count };
  }
}

/**
 * Public profile fields for other members. The users table itself is
 * self-or-admin (20270101060000_roles_hardening.sql): email/phone/birthdate
 * must never be readable cross-user, so cross-user reads go through
 * get_public_profiles_by_ids, which returns only public columns. Until that
 * migration lands the RPC is missing, so fall back to the old direct read of
 * the same public columns; after it lands the direct read returns nothing
 * for other members and the RPC is the only path that works.
 */
async function getPublicProfilesByIds(ids: string[]): Promise<any[] | null> {
  const clean = [...new Set(ids.filter((id) => typeof id === 'string' && id.length > 0))].slice(0, 100);
  if (clean.length === 0) return [];
  try {
    const { data, error } = await supabase.rpc('get_public_profiles_by_ids', { p_ids: clean });
    if (!error && Array.isArray(data)) return data;
  } catch {
    // RPC not deployed yet; direct-read fallback below.
  }
  const publicColumns = 'uid, custom_id, name, photo_url, is_premium, plan_name, bio, location, cover_url, active_frame_id, active_quiz_frame_id, frame_photo_pan, badge_tier, name_color, badge_color, badge_symbol, xp, created_at, renewal_date, is_lifetime, is_founder';
  const byUid = await supabase.from('users').select(publicColumns).in('uid', clean);
  if (byUid.error) return null;
  if (byUid.data && byUid.data.length > 0) return byUid.data;
  // A profile URL may carry the @handle instead of the uid.
  const byHandle = await supabase.from('users').select(publicColumns).in('custom_id', clean);
  if (byHandle.error || !byHandle.data) return null;
  return byHandle.data;
}

export async function getFollowersList(userId: string): Promise<Array<{ id: string; name: string; photoURL: string; customId?: string }>> {
  if (!isSupabaseConfigured || !userId) return [];
  try {
    const { data: followRows, error } = await supabase
      .from('follows')
      .select('follower_id')
      .eq('following_id', userId)
      .limit(60);
    if (error || !followRows || followRows.length === 0) return [];
    const ids = followRows.map((r: any) => r.follower_id);
    const users = await getPublicProfilesByIds(ids);
    if (!users) return [];
    return users.map((u: any) => ({
      id: u.uid,
      name: u.name || 'Member',
      photoURL: u.photo_url || '',
      customId: u.custom_id,
    }));
  } catch {
    return [];
  }
}

export async function getFollowingList(userId: string): Promise<Array<{ id: string; name: string; photoURL: string; customId?: string }>> {
  if (!isSupabaseConfigured || !userId) return [];
  try {
    const { data: followRows, error } = await supabase
      .from('follows')
      .select('following_id')
      .eq('follower_id', userId)
      .limit(60);
    if (error || !followRows || followRows.length === 0) return [];
    const ids = followRows.map((r: any) => r.following_id);
    const users = await getPublicProfilesByIds(ids);
    if (!users) return [];
    return users.map((u: any) => ({
      id: u.uid,
      name: u.name || 'Member',
      photoURL: u.photo_url || '',
      customId: u.custom_id,
    }));
  } catch {
    return [];
  }
}

// ---------------- QUIZ HANDLERS (SUPABASE DIRECT - replaces the old Express REST calls) ----------------
// Reads/writes go straight to Postgres via the Supabase client. Authorization is enforced by
// the RLS policies in supabase/migrations/0001_init.sql (e.g. "only owner or admin can update"),
// not by a manual getAuthenticatedUser() check like the Express version had.

function mapQuizQuestions(raw: any): Question[] {
  const rawQuestions = Array.isArray(raw)
    ? raw
    : typeof raw === 'string'
      ? (() => {
          try {
            const parsed = JSON.parse(raw);
            return Array.isArray(parsed) ? parsed : [];
          } catch {
            return [];
          }
        })()
      : [];
  return rawQuestions.map((question: any, index: number) => ({
    ...question,
    id: question?.id || `q-${index + 1}`,
    type: question?.type === 'essay' || question?.type === 'tf' ? question.type : 'mcq',
    text: normalizeArabicText(question?.text),
    options: Array.isArray(question?.options) ? question.options.map((option: unknown) => normalizeArabicText(option)) : [],
    correctIndex: Number.isInteger(question?.correctIndex) ? question.correctIndex : -1,
    correctAnswer: question?.correctAnswer == null ? '' : normalizeArabicText(question.correctAnswer),
    explanation: question?.explanation == null ? '' : normalizeArabicText(question.explanation),
  }));
}

function mapQuizRow(row: any): Quiz {
  const questions = mapQuizQuestions(row.questions);
  return {
    id: row.id,
    title: row.title,
    description: row.description,
    creatorId: row.creator_id,
    creatorName: row.creator_name,
    creatorPhotoURL: row.creator_photo_url ? resolveProfileImageUrl(row.creator_photo_url) : '',
    creatorBadgeTier: row.creator_badge_tier || 'none',
    creatorBadgeColor: row.creator_badge_color || 'blue',
    creatorNameColor: row.creator_name_color || 'default',
    creatorQuizFrameId: row.creator_quiz_frame_id || '',
    creatorIsPremium: row.creator_is_premium === true,
    questions,
    // The list query asks for the stored generated column instead of the whole
    // questions array; detail reads still carry the array itself.
    questionCount: row.question_count == null ? undefined : Number(row.question_count),
    totalPlays: row.total_plays,
    avgRating: row.avg_rating,
    ratingsCount: row.ratings_count,
    timeLimit: row.time_limit,
    createdAt: row.created_at,
    category: row.category,
    tags: Array.isArray(row.tags) ? row.tags : [],
    classroomId: row.classroom_id || undefined,
    essayGradingMode: row.essay_grading_mode || 'manual',
  } as Quiz;
}

export const SAMPLE_QUIZZES: Quiz[] = [
  {
    id: 'quiz-ai-intro',
    title: 'اختبار تاريخ الذكاء الاصطناعي والابتكار ',
    description: 'اختبار رائع وممتع لتقييم معرفتك بنشأة الذكاء الاصطناعي وتطوره عبر التاريخ الحديث.',
    creatorId: 'admin-quizspace',
    creatorName: 'فريق QuizSpace',
    totalPlays: 0,
    avgRating: 0,
    ratingsCount: 0,
    timeLimit: 60,
    createdAt: new Date().toISOString(),
    category: 'ذكاء اصطناعي',
    questions: [
      {
        id: 'q1',
        text: 'من هو العالم الذي صاغ اختبار التورينج (Turing Test) الشهير للذكاء الاصطناعي؟',
        type: 'mcq',
        options: ['آلان تورينج (Alan Turing)', 'جون ماكارتي', 'إيلون ماسك', 'ستيف جوبز'],
        correctIndex: 0,
        explanation: 'قدم آلان تورينج عام 1950 فكرة اختبار التورينج لقياس قدرة الآلة على التفكير والتفكير البشري.'
      },
      {
        id: 'q2',
        text: 'ما معنى مصطلح LLM في مجالات الذكاء الاصطناعي الحالية؟',
        type: 'mcq',
        options: ['Large Language Model (نموذج لغوي ضخم)', 'Light Logic Machine', 'Linear Learning Method', 'Long Memory Matrix'],
        correctIndex: 0,
        explanation: 'LLM تشير إلى Large Language Model وهي نماذج مدربة على كميات ضخمة من البيانات اللغوية.'
      },
      {
        id: 'q3',
        text: 'أي عام تم فيه إطلاق نموذج ChatGPT لأول مرة للعامة؟',
        type: 'mcq',
        options: ['أواخر عام 2022', 'عام 2020', 'عام 2018', 'عام 2024'],
        correctIndex: 0,
        explanation: 'تم إطلاق ChatGPT بواسطة OpenAI في نوفمبر 2022 وحقق انتشاراً هائلاً على مستوى العالم.'
      }
    ]
  },
  {
    id: 'quiz-web-tech',
    title: 'تحدي البرمجة وتقنيات الويب الحديثة ',
    description: 'اختبار شامل حول أحدث تقنيات React, TypeScript و HTML5 للبرمجيات.',
    creatorId: 'admin-quizspace',
    creatorName: 'أكاديمية المطورين',
    totalPlays: 0,
    avgRating: 0,
    ratingsCount: 0,
    timeLimit: 90,
    createdAt: new Date().toISOString(),
    category: 'برمجة وتقنية',
    questions: [
      {
        id: 'qw1',
        text: 'ما هي الفائدة الرئيسية لاستخدام TypeScript بدلاً من JavaScript العادية؟',
        type: 'mcq',
        options: ['إضافة الأنواع (Static Typing) واكتشاف الأخطاء مبكراً', 'تسريع تشغيل الكود في المتصفح 10 مرات', 'استبدال ملفات HTML', 'إلغاء الحاجة للسيرفر'],
        correctIndex: 0,
        explanation: 'يوفر TypeScript نظام أنواع ثابت يشخص الأخطاء البرمجية قبل تشغيل الكود.'
      },
      {
        id: 'qw2',
        text: 'في مكتبة React، ما المفهوم المستخدم لإدارة التأثيرات الجانبية (Side Effects)؟',
        type: 'mcq',
        options: ['Hook (useEffect)', 'useState', 'useContext', 'useRef'],
        correctIndex: 0,
        explanation: 'يُستخدم Hook الإيعاز useEffect للتعامل مع العمليات الجانبية مثل جلب البيانات والتنصت على الأحداث.'
      }
    ]
  }
];

// Creator branding comes from the public profile roster, which is the same list for
// every visitor. Explore remounts often, and each remount used to pull the whole roster
// again, so it is held here for a few minutes instead of being refetched each time.
const PUBLIC_PROFILE_TTL_MS = 5 * 60 * 1000;
let publicProfileCache: { at: number; rows: any[] } | null = null;

async function getPublicProfileRoster(): Promise<any[]> {
  const now = Date.now();
  if (publicProfileCache && now - publicProfileCache.at < PUBLIC_PROFILE_TTL_MS) {
    return publicProfileCache.rows;
  }
  const { data, error } = await supabase.rpc('get_public_profiles');
  if (error) {
    console.warn('Could not enrich quiz creator avatars:', error.message);
    return publicProfileCache ? publicProfileCache.rows : [];
  }
  const rows = Array.isArray(data) ? data : [];
  publicProfileCache = { at: now, rows };
  return rows;
}

// Every column a card draws, and nothing it does not. The questions array is the
// whole payload (348 KB compressed for 87 quizzes) while a card only prints a
// count, so the list asks for the stored generated count instead; a card that
// really needs the questions fetches them with getQuizQuestions when it opens.
const QUIZ_LIST_COLUMNS = [
  'id',
  'title',
  'description',
  'creator_id',
  'creator_name',
  'creator_badge_tier',
  'creator_badge_color',
  'creator_name_color',
  'question_count',
  'total_plays',
  'avg_rating',
  'ratings_count',
  'time_limit',
  'created_at',
  'category',
  'tags',
  'classroom_id',
  'essay_grading_mode',
].join(',');

/**
 * How many catalog rows one list read may return.
 *
 * The catalog read was unbounded, ordered by created_at, and it runs on every open page: the list
 * draws the newest quizzes, so a table that grows forever must not mean a read that grows forever.
 * This is well above the whole catalog today, so nothing on screen changes; it is a ceiling, not a
 * page size.
 */
export const QUIZ_CATALOG_LIMIT = 500;

async function fetchQuizCatalog(columns: string, limit: number = QUIZ_CATALOG_LIMIT): Promise<Quiz[]> {
  let dbQuizzes: Quiz[] = [];

  if (isSupabaseConfigured) {
    const { data, error } = await supabase
      .from('quizzes')
      .select(columns)
      // The catalog is the public feed: a row created unlisted (a draft, a test
      // row) stays out of it and is still readable by its own id.
      .eq('visibility', 'public')
      .order('created_at', { ascending: false })
      .limit(limit);
    if (error) {
      // Surface the failure. Returning the sample quizzes as a successful read
      // cached that empty catalog as fresh for the single-flight TTL and
      // replaced the member's real catalog on screen, so home stats read
      // 0/0/0/0 until a later navigation refetched. Callers keep the catalog
      // they already hold when this throws.
      throw error;
    } else {
      dbQuizzes = (data || []).map(mapQuizRow);

      // Keep creator branding current without reading the protected users table.
      const creatorIds = Array.from(new Set(dbQuizzes.map((quiz) => quiz.creatorId).filter(Boolean)));
      if (creatorIds.length > 0) {
        const allProfiles = await getPublicProfileRoster();
        const profiles = allProfiles.filter((profile: any) => creatorIds.includes(profile.uid));
        const profileById = new Map<string, any>(
          profiles.map((profile: any) => [profile.uid, profile]),
        );
        dbQuizzes = dbQuizzes.map((quiz) => ({
          ...quiz,
          creatorPhotoURL: resolveProfileImageUrl(profileById.get(quiz.creatorId)?.photo_url) || quiz.creatorPhotoURL || '',
          creatorQuizFrameId: profileById.get(quiz.creatorId)?.active_quiz_frame_id || '',
          creatorIsPremium: profileById.get(quiz.creatorId)?.is_premium === true,
        }));
      }
    }
  }

  // Sample quizzes are static demo content, not user data, so they still merge in.
  const map = new Map<string, Quiz>();
  SAMPLE_QUIZZES.forEach(q => map.set(q.id, q));
  dbQuizzes.forEach(q => map.set(q.id, q));

  return Array.from(map.values());
}

export async function getQuizzes(): Promise<Quiz[]> {
  // Screens that mount together (home, explore, bookmarks, the player's catalogue) ask for the same
  // catalogue in the same tick. They share one read; a catalogue write is visible again within the
  // short hold, and a page that opens later reads fresh.
  return quizCatalogFlights.get(QUIZ_LIST_COLUMNS, () => fetchQuizCatalog(QUIZ_LIST_COLUMNS));
}

/**
 * The mock exam is dealt and scored on the server, like the app's: the
 * pool is every public quiz's questions, and no client read may carry
 * that (it carried every answer with it). Subjects are counted
 * server-side, the dealt questions arrive keyless, and the correct
 * indices are released only by the score call at the finish.
 */
export interface MockExamSubjectOption {
  subject: string;
  quizCount: number;
  questionCount: number;
}

export interface ServerMockExamQuestion {
  key: string;
  quizId: string;
  quizTitle: string;
  text: string;
  type: 'mcq' | 'tf';
  options: string[];
}

export interface ServerMockExamResult {
  total: number;
  correct: number;
  wrong: number;
  unanswered: number;
  percent: number;
  review: Array<{
    correct: boolean;
    pickedIndex: number;
    correctIndex: number | null;
    explanation: string;
  }>;
}

export async function fetchMockExamSubjects(): Promise<{
  subjects: MockExamSubjectOption[];
  allQuestionCount: number;
}> {
  if (!isSupabaseConfigured) return { subjects: [], allQuestionCount: 0 };
  const { data, error } = await supabase.rpc('mock_exam_subjects');
  if (error) throw error;
  const payload = (Array.isArray(data) ? data[0] : data) || {};
  const subjects = (Array.isArray(payload.subjects) ? payload.subjects : [])
    .map((row: any) => ({
      subject: String(row?.subject ?? ''),
      quizCount: Number(row?.quiz_count) || 0,
      questionCount: Number(row?.question_count) || 0,
    }))
    .filter((row: MockExamSubjectOption) => row.subject && row.questionCount > 0);
  return { subjects, allQuestionCount: Number(payload.all_question_count) || 0 };
}

export async function startServerMockExam(
  subject: string,
  count: number,
): Promise<{ sessionId: string; questions: ServerMockExamQuestion[] }> {
  if (!isSupabaseConfigured) throw new Error('Mock exam is unavailable.');
  const { data, error } = await supabase.rpc('mock_exam_start', {
    p_subject: subject,
    p_count: count,
  });
  if (error) throw error;
  const payload = (Array.isArray(data) ? data[0] : data) || {};
  const questions = (Array.isArray(payload.questions) ? payload.questions : [])
    .map((row: any) => ({
      key: String(row?.key ?? ''),
      quizId: String(row?.quiz_id ?? ''),
      quizTitle: String(row?.quiz_title ?? ''),
      text: String(row?.text ?? ''),
      type: row?.type === 'tf' ? 'tf' as const : 'mcq' as const,
      options: Array.isArray(row?.options) ? row.options.map((o: unknown) => String(o)) : [],
    }))
    .filter((row: ServerMockExamQuestion) => row.key && row.text && row.options.length >= 2);
  if (!payload.session_id || questions.length === 0) {
    throw new Error('mock_pool_empty');
  }
  return { sessionId: String(payload.session_id), questions };
}

export async function scoreServerMockExam(
  sessionId: string,
  answers: Array<number | null>,
): Promise<ServerMockExamResult> {
  if (!isSupabaseConfigured) throw new Error('Mock exam is unavailable.');
  const { data, error } = await supabase.rpc('mock_exam_score', {
    p_session_id: sessionId,
    p_answers: answers,
  });
  if (error) throw error;
  const payload = (Array.isArray(data) ? data[0] : data) || {};
  return {
    total: Number(payload.total) || 0,
    correct: Number(payload.correct) || 0,
    wrong: Number(payload.wrong) || 0,
    unanswered: Number(payload.unanswered) || 0,
    percent: Number(payload.percent) || 0,
    review: (Array.isArray(payload.review) ? payload.review : []).map((row: any) => ({
      correct: row?.correct === true,
      pickedIndex: Number.isInteger(row?.picked_index) ? row.picked_index : -1,
      correctIndex: Number.isInteger(row?.correct_index) ? row.correct_index : null,
      explanation: String(row?.explanation ?? ''),
    })),
  };
}

/** One quiz's questions, for a card panel that needs them (preview, PDF, attempts). */
export async function getQuizQuestions(quizId: string, options?: { play?: boolean }): Promise<Question[]> {
  if (!quizId) return [];
  if (!isSupabaseConfigured) return SAMPLE_QUIZZES.find(q => q.id === quizId)?.questions || [];
  // Nobody reads the questions column directly any more: it is not
  // granted to members, and the stored payload carries no answers.
  // The owner/admin RPC serves the key; the entry RPC serves everyone
  // else the keyless payload for the one quiz they may enter
  // (public, or their classroom's). A quiz the caller may not enter
  // answers like a missing one: no questions.
  void options;
  const served = await getPlayerQuiz(quizId);
  return served ? served.questions : [];
}

/**
 * The quiz as a player is served it: the same row, with the answers taken out on the
 * server. A guest has no session and must not receive the key, and this is the only way
 * to send the questions without it, because the answers live inside the questions column.
 * Returns null when the endpoint is absent or refuses the quiz, so the caller can fall back.
 */
export async function getQuizPlay(id: string): Promise<Quiz | null> {
  if (!id || !isSupabaseConfigured) return null;
  const { data, error } = await supabase.rpc('get_quiz_play', { p_quiz_id: id });
  if (error || !data) return null;
  return mapQuizRow(Array.isArray(data) ? data[0] : data);
}

/**
 * The quiz as a player is served it, without the answer key. The owner is answered by the
 * owner-checked RPC, because an owner editing or exporting their own quiz needs the key;
 * everyone else is answered by the entry RPC, which checks who may enter this one quiz
 * (public, classroom member, maker, admin) and strips the key for a solver. Both are
 * SECURITY DEFINER, so neither reads the questions column on the caller's behalf.
 * Returns null when the caller may not enter the quiz.
 */
export async function getPlayerQuiz(id: string): Promise<Quiz | null> {
  if (!id || !isSupabaseConfigured) return null;
  const { data: owned, error: ownedError } = await supabase.rpc('get_owned_quiz_with_answers', {
    p_quiz_id: id,
  });
  if (!ownedError && owned) return mapQuizRow(Array.isArray(owned) ? owned[0] : owned);
  // The entry RPC is the member-scoped door: public for anyone, a
  // classroom quiz for its students, private for nobody but its maker.
  // get_quiz_play stays as the public-only fallback for a database that
  // has not taken the answers cutover yet.
  const { data: entered, error: entryError } = await supabase.rpc('get_quiz_entry', {
    p_quiz_id: id,
  });
  if (!entryError && entered) return mapQuizRow(Array.isArray(entered) ? entered[0] : entered);
  if (entryError) return getQuizPlay(id);
  return null;
}

// A quiz route knows its quiz id the moment the URL is read, but the player component cannot mount
// until AuthContext has a userId - and that only exists after the security gate has answered
// (register_device_session, measured at 3.3 s on 22 Dec). So the player's own read started ~5 s
// after the first request, behind a gate it does not depend on.
//
// The fetch is started as soon as the id is known and the result is handed to the player when it
// mounts. The gate still decides whether anything is drawn.
//
// What the gate is and is not: it is what stops a revoked session being *shown* a quiz. It is not
// what stops that session *reading* one - Supabase revocation revokes the refresh token, so an
// access token already issued stays signature-valid until it expires (up to an hour) and PostgREST
// will serve it. Starting this read earlier therefore changes nothing about what a dead session may
// read; that is a token-lifetime question on the Supabase side, not a client one.
const prefetchedPlayerQuizzes = new Map<string, Quiz>();
const playerQuizPrefetchFlights = createSingleFlight<Quiz | null>({ ttlMs: 10_000, failureBackoffMs: 2_000 });

/** Start the player's read now, for a component that cannot mount yet. */
export function prefetchPlayerQuiz(id: string): void {
  if (!id || !isSupabaseConfigured) return;
  void playerQuizPrefetchFlights.get(id, async () => {
    const quiz = await getQuizById(id, { play: true });
    if (quiz) prefetchedPlayerQuizzes.set(id, quiz);
    return quiz;
  }).catch(() => {});
}

export async function getQuizById(id: string, options?: { play?: boolean }): Promise<Quiz | null> {
  if (!id) return null;

  // Offline, an entered quiz opens from its on-device pack — questions
  // and answers together, so solving and checking both work with no
  // connection. A quiz never entered online has nothing to open.
  if (options?.play && !isOnline() && !String(id).startsWith('daily-')) {
    const cached = loadCachedQuiz(id);
    if (cached) return cached;
  }

  // Daily quizzes are private payloads. Never query public.quizzes for a daily id,
  // otherwise an old published row can win before the current session snapshot.
  const isPrivateDailyQuiz = String(id).startsWith('daily-');
  if (isSupabaseConfigured && !isPrivateDailyQuiz) {
    // A player who is not the owner gets the server's entry payload, which carries no
    // answer: the owner RPC first, then the visibility-checked entry RPC. The questions
    // column is never read directly.
    if (options?.play) {
      // A read started before this component could mount: hand it over instead of asking again.
      const prefetched = prefetchedPlayerQuizzes.get(id);
      if (prefetched) {
        prefetchedPlayerQuizzes.delete(id);
        cacheEnteredQuiz(prefetched);
        return prefetched;
      }
      const served = await getPlayerQuiz(id);
      if (served) {
        // Entering the quiz pulls it onto the device at once, answers
        // included, so it can be solved later or offline (Youssef,
        // 2026-12-20). The copy being solved stays keyless online.
        cacheEnteredQuiz(served);
        void prefetchQuizOfflinePack(served);
        return served;
      }
    }
    // Owners and admins receive the answer key through the owner-checked
    // RPC; everyone else gets the entry payload for a quiz they may enter.
    const served = await getPlayerQuiz(id);
    if (served) return served;
  }

  const sample = SAMPLE_QUIZZES.find(q => q.id === id);
  if (sample) return sample;
  if (typeof window !== 'undefined') {
    try {
      // Daily payloads are private and intentionally restored only from the
      // current tab snapshot; public rows are never a source for daily ids.
      const stored = JSON.parse(window.sessionStorage.getItem(`quizspace-daily-${id}`) || 'null');
      if (stored && stored.id === id && String(stored.id).startsWith('daily-')) {
        return stored as Quiz;
      }
      if (stored && stored.id === id && !String(id).startsWith('daily-')) return stored as Quiz;
    } catch (e) { console.warn('Could not restore private daily quiz:', e); }
  }
  return null;
}

export async function getOwnedQuizWithAnswers(quizId: string): Promise<Quiz> {
  if (!quizId || !isSupabaseConfigured) throw new Error('Quiz editing is unavailable.');
  const { data, error } = await supabase.rpc('get_owned_quiz_with_answers', { p_quiz_id: quizId });
  if (!error && data) return mapQuizRow(Array.isArray(data) ? data[0] : data);
  throw error || new Error('Quiz not found or not owned.');
}

export interface QuizAnswerReviewPayload {
  answers: any[];
  // The written answers the server stored with the attempt, keyed by question
  // index. Browser state only survives the tab that typed it; this is what a
  // restored attempt or another device has to show.
  essayAnswers: Record<string, string>;
}

function normalizeStoredEssayAnswers(raw: any): Record<string, string> {
  const out: Record<string, string> = {};
  if (!raw) return out;
  const read = (value: unknown): string => (typeof value === 'string' ? value.trim() : '');
  if (Array.isArray(raw)) {
    raw.forEach((value, index) => {
      const text = read(value);
      if (text) out[String(index)] = text;
    });
    return out;
  }
  if (typeof raw === 'object') {
    Object.entries(raw as Record<string, unknown>).forEach(([key, value]) => {
      const text = read(value);
      if (text) out[String(key)] = text;
    });
  }
  return out;
}

export async function getQuizAnswerReview(quizId: string, completionId: string): Promise<QuizAnswerReviewPayload> {
  if (!quizId || !completionId || !isSupabaseConfigured) return { answers: [], essayAnswers: {} };
  const { data, error } = await supabase.rpc('get_quiz_answer_review', {
    p_quiz_id: quizId,
    p_completion_id: completionId,
  });
  if (error) throw error;
  return {
    answers: Array.isArray(data?.answers) ? data.answers : [],
    essayAnswers: normalizeStoredEssayAnswers(data?.essay_answers),
  };
}

export async function getGuestQuizAnswerReview(
  quizId: string,
  attemptId: string,
  clientAttemptKey: string,
): Promise<QuizAnswerReviewPayload> {
  if (!quizId || !attemptId || !clientAttemptKey || !isSupabaseConfigured) return { answers: [], essayAnswers: {} };
  const { data, error } = await supabase.rpc('get_guest_quiz_answer_review', {
    p_quiz_id: quizId,
    p_attempt_id: attemptId,
    p_client_attempt_key: clientAttemptKey,
  });
  if (error) throw error;
  return {
    answers: Array.isArray(data?.answers) ? data.answers : [],
    essayAnswers: normalizeStoredEssayAnswers(data?.essay_answers),
  };
}

export async function createQuiz(quiz: Omit<Quiz, 'id' | 'createdAt' | 'totalPlays' | 'avgRating' | 'ratingsCount'> & { id?: string; timeLimit?: number }): Promise<Quiz> {
  if (!isSupabaseConfigured) {
    throw new Error('Supabase is not configured; cannot create a quiz.');
  }

  const { data: { user } } = await supabase.auth.getUser();
  const finalId = quiz.id || 'quiz-' + Math.random().toString(36).substring(2, 11);
  const creatorId = user?.id || quiz.creatorId || 'user-guest';
  const creatorName = quiz.creatorName || user?.user_metadata?.name || 'صانع متميز';

  // Snapshot the creator's current badge/name-color choice onto the quiz
  // itself (same pattern already used for community_posts), so the badge
  // set in the profile actually shows up next to the creator's name on
  // every quiz card without an extra join at render time.
  let creatorBadgeTier = 'none';
  let creatorBadgeColor = 'blue';
  let creatorNameColor = 'default';
  if (creatorId) {
    try {
      const { data: creatorRow } = await supabase
        .from('users')
        .select('badge_tier, badge_color, name_color, is_premium')
        .eq('uid', creatorId)
        .maybeSingle();
      if (creatorRow?.is_premium) {
        creatorBadgeTier = creatorRow.badge_tier || 'none';
        creatorBadgeColor = creatorRow.badge_color || 'blue';
        creatorNameColor = creatorRow.name_color || 'default';
      }
    } catch (e) {
      console.warn('Could not fetch creator badge info for new quiz:', e);
    }
  }

  const { data, error } = await supabase.from('quizzes').insert({
    id: finalId,
    title: quiz.title,
    description: quiz.description,
    questions: quiz.questions,
    creator_id: creatorId,
    creator_name: creatorName,
    creator_badge_tier: creatorBadgeTier,
    creator_badge_color: creatorBadgeColor,
    creator_name_color: creatorNameColor,
    time_limit: quiz.timeLimit || 0,
    category: quiz.category || 'عام',
    tags: Array.isArray(quiz.tags) ? quiz.tags.slice(0, 6) : [],
    classroom_id: quiz.classroomId || null,
    distribution_routing: quiz.classroomId ? 'classroom' : 'public',
    essay_grading_mode: quiz.essayGradingMode || 'manual',
    // The questions column is not readable back (answers cutover): the
    // returning row carries the card columns, and the questions the
    // maker just wrote are merged back in below from the local copy.
  }).select(QUIZ_LIST_COLUMNS).single();

  if (error) {
    console.error('Error creating quiz:', error);
    throw error;
  }
  if (quiz.classroomId) {
    void sendPushEvent({
      title: ' كويز جديد في فصلك',
      body: `${creatorName} نشر كويزاً جديداً: ${quiz.title}`.slice(0, 180),
      url: `https://www.quiz-space.live/#/classrooms`,
      category: 'quiz',
      classId: quiz.classroomId,
    });
  }

  // Notify every follower of the creator about the newly published quiz.
  // Followers get a targeted notification row; the creator never receives one.
  void notifyFollowersAboutNewQuiz(finalId, creatorId, creatorName, quiz.title);

  // File it under a subject now instead of waiting for the next sweep. The sweep
  // still runs, so a failure here costs a few minutes and nothing else.
  void requestQuizClassification(finalId);

  // The catalogue hold is ten seconds, but a creator who lands on the home screen right after
  // saving has to see the quiz: drop the shared read instead of waiting the hold out.
  quizCatalogFlights.invalidateAll();
  return mapQuizRow({ ...data, questions: quiz.questions });
}

// A notification can outlive the quiz it points at: the creator deletes the quiz and the row
// stays behind with a resource_id that no longer resolves. Answer false only when the quiz is
// really gone; a failed check must not hide a notification that still has a live target.
export async function quizStillExists(quizId: string): Promise<boolean> {
  if (!quizId || !isSupabaseConfigured) return false;
  try {
    const { data, error } = await supabase.from('quizzes').select('id').eq('id', quizId).maybeSingle();
    if (error) return true;
    return Boolean(data);
  } catch {
    return true;
  }
}

async function notifyFollowersAboutNewQuiz(
  quizId: string,
  _creatorId: string,
  _creatorName: string,
  quizTitle: string,
): Promise<void> {
  try {
    if (!isSupabaseConfigured) return;
    const { error } = await supabase.rpc('notify_followers_about_quiz', {
      p_quiz_id: quizId,
      p_quiz_title: quizTitle,
    });
    if (error) console.warn('Could not create follower quiz notifications:', error);
  } catch (e) {
    console.warn('Follower notification failed:', e);
  }
}

function isArabicContext(): boolean {
  try {
    const stored = typeof localStorage !== 'undefined' ? localStorage.getItem('quiz-space-lang') : null;
    return stored === 'ar' || (!stored && /ar/.test(typeof navigator !== 'undefined' ? navigator.language || 'en' : 'en'));
  } catch (e) {
    return true;
  }
}

export async function updateQuiz(quizId: string, updatedQuiz: Partial<Quiz>): Promise<void> {
  if (!quizId) return;
  if (!isSupabaseConfigured) {
    throw new Error('Supabase is not configured; cannot update quiz.');
  }

  const { error } = await supabase.from('quizzes').update({
    title: updatedQuiz.title,
    description: updatedQuiz.description,
    questions: updatedQuiz.questions,
    time_limit: updatedQuiz.timeLimit,
    category: updatedQuiz.category,
    ...(updatedQuiz.essayGradingMode !== undefined ? {
      essay_grading_mode: updatedQuiz.essayGradingMode,
    } : {}),
    ...(updatedQuiz.classroomId !== undefined ? {
      classroom_id: updatedQuiz.classroomId || null,
      distribution_routing: updatedQuiz.classroomId ? 'classroom' : 'public',
    } : {}),
  }).eq('id', quizId);
  if (error) {
    console.error('Error updating quiz:', error.message);
    throw error;
  }
  quizCatalogFlights.invalidateAll();
}

export async function deleteQuiz(quizId: string): Promise<void> {
  if (!quizId) return;
  if (!isSupabaseConfigured) {
    throw new Error('Supabase is not configured; cannot delete quiz.');
  }

  const { data, error } = await supabase.rpc('delete_owned_quiz', { p_quiz_id: quizId });
  if (error) {
    console.error('Error deleting quiz:', error.message);
    throw error;
  }
  if (data !== true) {
    throw new Error('Quiz was not deleted. You may not own this quiz or it no longer exists.');
  }
  quizCatalogFlights.invalidateAll();
}

export async function submitGuestQuizAttempt(
  quizId: string,
  data: {
    guestId: string;
    guestName: string;
    score: number;
    clientAttemptKey: string;
    rating?: number;
    feedback?: string;
    essayAnswers?: any;
    answers: Array<number | null>;
  }
): Promise<any> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; quiz progress cannot be saved.');
  const { data: result, error } = await supabase.rpc('submit_guest_quiz_attempt_v2', {
    p_quiz_id: quizId,
    p_guest_id: data.guestId,
    p_guest_name: data.guestName,
    p_answers: data.answers,
    p_client_attempt_key: data.clientAttemptKey,
    p_rating: data.rating ?? null,
    p_feedback: data.feedback || '',
    p_essay_answers: data.essayAnswers ?? null,
  });
  if (error) {
    console.error('submit_guest_quiz_attempt RPC failed:', error);
    throw new Error('تعذر تسجيل نتيجة الاختبار حالياً. حاول مرة أخرى.');
  }
  const completionRow = Array.isArray(result) ? result[0] : result;
  if (!completionRow?.id) throw new Error('تعذر تأكيد تسجيل نتيجة الاختبار. حاول مرة أخرى.');
  if (data.rating !== undefined && Number(completionRow.rating) !== data.rating) {
    throw new Error('تم تسجيل النتيجة، لكن تعذر تأكيد حفظ تقييم الاختبار. حاول مرة أخرى.');
  }
  return result;
}



export async function updateGuestQuizAttemptReview(
  completionId: string,
  guestId: string,
  clientAttemptKey: string,
  rating: number,
  feedback = '',
): Promise<boolean> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; quiz review cannot be saved.');
  const { data, error } = await supabase.rpc('update_guest_quiz_attempt_review_v2', {
    p_completion_id: completionId,
    p_guest_id: guestId,
    p_client_attempt_key: clientAttemptKey,
    p_rating: rating,
    p_feedback: feedback,
  });
  if (error) {
    console.error('update_guest_quiz_attempt_review RPC failed:', error);
    throw new Error('تعذر حفظ تقييم الاختبار حالياً. حاول مرة أخرى.');
  }
  if (data !== true) throw new Error('تعذر تأكيد حفظ تقييم الاختبار. حاول مرة أخرى.');
  return true;
}

export async function submitQuizAttempt(
  quizId: string,
  data: {
    takerId: string;
    takerName: string;
    score: number;
    rating?: number;
    feedback?: string;
    clientAttemptKey?: string;
    totalQuestions?: number;
    essayAnswers?: any;
    answers: Array<number | null>;
  }
): Promise<any> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; quiz progress cannot be saved.');
  if (!isOnline()) {
    // Solved offline: the attempt queues with its idempotency key and
    // the server grades the same answers when the connection returns.
    // The row handed back now is provisional — the score the page
    // counted from the entered quiz's pack — and says so.
    const attemptKey = data.clientAttemptKey || `attempt-${Date.now()}`;
    enqueueOfflineEvent('quiz_attempt', {
      quizId,
      data: { ...data, clientAttemptKey: attemptKey },
      dedupe_key: `quiz_attempt_${attemptKey}`,
    });
    return [{
      id: `offline-queued-${attemptKey}`,
      score: data.score,
      total_questions: data.totalQuestions ?? data.answers.length,
      queued_offline: true,
    }];
  }
  // Guest labels are local-only identities, never Supabase auth.uid values.
  // Route them before resolving the authenticated session so a stale render
  // cannot send a guest attempt to the authenticated RPC.
  if (isGuestIdentity(data.takerId)) {
    if (!data.clientAttemptKey) throw new Error('Guest attempt key is missing.');
    return submitGuestQuizAttempt(quizId, {
      guestId: data.takerId,
      guestName: data.takerName,
      score: data.score,
      answers: data.answers,
      clientAttemptKey: data.clientAttemptKey,
      rating: data.rating,
      feedback: data.feedback,
      essayAnswers: data.essayAnswers,
    });
  }
  // Profile state can lag one render behind the Auth session after login or a
  // token refresh. The RPC rejects anonymous and any uid other than auth.uid(),
  // so resolve the authoritative id at the write boundary.
  let authenticatedTakerId = data.takerId;
  if (typeof supabase.auth?.getUser === 'function') {
    let { data: authData, error: authError } = await supabase.auth.getUser();
    if (authError || !authData.user?.id) {
      try {
        const refreshRes = await supabase.auth.refreshSession();
        if (refreshRes?.data?.user?.id) {
          authData = refreshRes.data;
          authError = null;
        }
      } catch (error) { console.debug('Handled non-fatal exception:', error); }
    }
    if (authError || !authData.user?.id) throw authError || new Error('Your authenticated session is not ready.');
    authenticatedTakerId = authData.user.id;
  }
  // Daily challenges are private payloads and intentionally do not exist in quizzes.
  // Use their dedicated RPC so solving them still records XP and completion.
  if (quizId.startsWith('daily-')) {
    const { data: dailyResult, error: dailyError } = await supabase.rpc('submit_user_daily_quiz_attempt_v2', {
      p_quiz_id: quizId,
      p_taker_id: authenticatedTakerId,
      p_taker_name: data.takerName,
      p_answers: data.answers ?? [],
      p_rating: data.rating ?? null,
      p_feedback: data.feedback || '',
    });
    if (dailyError) throw dailyError;
    const dailyRow = Array.isArray(dailyResult) ? dailyResult[0] : dailyResult;
    if (!dailyRow?.id) throw new Error('Daily quiz completion was not recorded.');
    if (data.rating !== undefined && Number(dailyRow.rating) !== data.rating) {
      throw new Error('تم تسجيل النتيجة اليومية، لكن تعذر تأكيد حفظ التقييم. حاول مرة أخرى.');
    }
    // The daily RPC writes the private completion, ledger, balance, and slot
    // atomically because daily quiz IDs do not exist in public.quizzes.
    invalidateProfileStats();
    if (typeof window !== 'undefined') window.dispatchEvent(new CustomEvent('quizspace-rewards-updated'));
    return dailyResult;
  }

  const { data: result, error } = await supabase.rpc('submit_quiz_attempt_v2', {
    p_quiz_id: quizId,
    p_taker_id: authenticatedTakerId,
    p_taker_name: data.takerName,
    p_answers: data.answers,
    p_rating: data.rating ?? null,
    p_feedback: data.feedback || '',
    p_essay_answers: data.essayAnswers ?? null,
    // The RPC is idempotent on this key, so a repeated save of one attempt cannot
    // create a second completion or award the points twice.
    p_client_attempt_key: data.clientAttemptKey ?? null,
  });
  if (!error) {
    const completionRow = Array.isArray(result) ? result[0] : result;
    if (!completionRow?.id) throw new Error('Quiz completion was not recorded.');
    if (data.rating !== undefined && Number(completionRow.rating) !== data.rating) {
      throw new Error('Quiz result was recorded, but the rating could not be confirmed.');
    }
    // The v2 scoring RPC records the completion and reward ledger atomically.
    if (completionRow?.id && typeof window !== 'undefined') {
      invalidateProfileStats();
      window.dispatchEvent(new CustomEvent('quizspace-rewards-updated'));

      // Asynchronously notify the quiz creator about the completion
      void (async () => {
        try {
          const { data: quizRow } = await supabase
            .from('quizzes')
            .select('title, creator_id')
            .eq('id', quizId)
            .maybeSingle();

          // One notification per solver per quiz: a retake is the same person coming back, not a new solver.
          // Fail closed: only a first attempt (exactly 1) notifies. A missing
          // attempt_number used to compare as NaN against "> 1" and notified
          // on every retake instead.
          const isFirstAttempt = isFirstAttemptNumber((completionRow as any).attempt_number);
          if (quizRow && quizRow.creator_id && quizRow.creator_id !== authenticatedTakerId && isFirstAttempt) {
            const takerName = data.takerName || 'أحد الطلاب';
            const scorePercent = typeof completionRow.percentage === 'number'
              ? Math.round(completionRow.percentage)
              : null;
            const scoreMsg = scorePercent !== null ? ` بنتيجة ${scorePercent}%` : '';

            await supabase.rpc('send_app_notification', {
              p_user_id: quizRow.creator_id,
              p_type: 'quiz',
              p_title: `حل جديد لاختبارك: ${quizRow.title}`,
              p_body: `قام ${takerName} بحل الاختبار "${quizRow.title}"${scoreMsg}. يمكنك الاطلاع على تفاصيل النتيجة الآن.`,
              p_sender_name: takerName,
            });
          }
        } catch (notifErr) {
          console.debug('Handled non-fatal completion notification error:', notifErr);
        }
      })();
    }
    return result;
  }

  // Online send failed (timeout, dropped connection, server hiccup): queue
  // the attempt under its idempotency key instead of losing the result.
  // The background queue retries with backoff; the RPC dedupes on the key,
  // so a send that actually landed cannot double-award. Never fall back to
  // direct completion/XP writes — the RPC stays the atomic source of truth.
  const attemptKey = data.clientAttemptKey || `attempt-${Date.now()}`;
  enqueueOfflineEvent('quiz_attempt', {
    quizId,
    data: { ...data, takerId: authenticatedTakerId, clientAttemptKey: attemptKey },
    dedupe_key: `quiz_attempt_${attemptKey}`,
  });
  console.error('submit_quiz_attempt RPC failed; attempt queued for background sync:', {
    message: error.message,
    code: error.code,
    details: error.details,
    hint: error.hint,
    quizId,
    takerId: authenticatedTakerId,
  });
  return [{
    id: `offline-queued-${attemptKey}`,
    score: data.score,
    total_questions: data.totalQuestions ?? data.answers.length,
    queued_offline: true,
  }];
}

export async function getRewardsSummary(userId: string): Promise<RewardsSummary> {
  const empty: RewardsSummary = { points: 0, coins: 0, level: 1, dailyStreak: 0, vipTier: 'none', badges: [], recentEntries: [], dailyChallenges: [] };
  if (!userId || !isSupabaseConfigured) return empty;
  try {
    const today = new Date().toISOString().slice(0, 10);
    // The daily gift is stored on the member's Cairo calendar day, so the row has to be
    // looked up by that day. The challenge keys below stay on the UTC date they were
    // written with; only the gift moved.
    const cairoToday = cairoDateKey();
    const [balanceRes, levelsRes, badgesRes, earnedRes, ledgerRes, vipRes, challengeRes, giftRes] = await Promise.all([
      supabase.from('user_reward_balances').select('points, coins, level, daily_streak, last_daily_claim, vip_tier').eq('user_id', userId).maybeSingle(),
      supabase.from('reward_levels').select('level, name, name_ar, min_points').order('level'),
      supabase.from('reward_badges').select('id, name, name_ar, description, description_ar, icon, sort_order').order('sort_order'),
      supabase.from('user_reward_badges').select('badge_id, earned_at').eq('user_id', userId).order('earned_at', { ascending: false }),
      supabase.from('reward_points_ledger').select('id, points, coins, event_type, event_key, reference_id, metadata, created_at').eq('user_id', userId).order('created_at', { ascending: false }).limit(12),
      supabase.from('vip_tiers').select('id, name, name_ar, min_points, points_multiplier, daily_coin_bonus, challenge_slots, color, sort_order').order('min_points'),
      supabase.from('reward_challenge_templates').select('id, name, name_ar, description, description_ar, event_type, target, points_reward, coins_reward, icon, sort_order, is_active').eq('is_active', true).order('sort_order'),
      supabase.from('daily_gift_claims').select('claim_date, day_number, points_reward, coins_reward').eq('user_id', userId).eq('claim_date', cairoToday).maybeSingle(),
    ]);
    if (balanceRes.error && balanceRes.error.code !== 'PGRST205') throw balanceRes.error;
    let points = Number(balanceRes.data?.points || 0);
    let coins = Number(balanceRes.data?.coins || 0);
    let level = Number(balanceRes.data?.level || 1);

    // If balances returned 0 or null due to visitor RLS, fallback to get_enhanced_public_profile
    if (points === 0 && coins === 0) {
      try {
        const { data: enh } = await supabase.rpc('get_enhanced_public_profile', { p_user_id: userId });
        const row = Array.isArray(enh) ? enh[0] : enh;
        if (row && (row.points || row.coins)) {
          points = Number(row.points || 0);
          coins = Number(row.coins || 0);
          level = Number(row.reward_level || 1);
        }
      } catch {
        // ignore fallback errors
      }
    }
    const levels: RewardLevel[] = (levelsRes.data || []).map((r: any) => ({ level: r.level, name: r.name, nameAr: r.name_ar, minPoints: r.min_points }));
    const vipTiers: VipTier[] = (vipRes.data || []).map((r: any) => ({ id: r.id, name: r.name, nameAr: r.name_ar, minPoints: Number(r.min_points), pointsMultiplier: Number(r.points_multiplier), dailyCoinBonus: Number(r.daily_coin_bonus), challengeSlots: Number(r.challenge_slots), color: r.color, sortOrder: Number(r.sort_order) }));
    const currentVip = vipTiers.find((v) => v.id === (balanceRes.data?.vip_tier || 'none')) || vipTiers.filter((v) => v.minPoints <= points).at(-1);
    const earnedMap = new Map((earnedRes.data || []).map((r: any) => [r.badge_id, r.earned_at]));
    const badges: RewardBadge[] = (badgesRes.data || []).map((r: any) => ({ id: r.id, name: r.name, nameAr: r.name_ar, description: r.description, descriptionAr: r.description_ar, icon: r.icon, sortOrder: r.sort_order, earnedAt: earnedMap.get(r.id) }));
    const recentEntries: RewardLedgerEntry[] = (ledgerRes.data || []).map((r: any) => ({ id: r.id, points: r.points, coins: Number(r.coins || 0), eventType: r.event_type, eventKey: r.event_key, referenceId: r.reference_id, metadata: r.metadata, createdAt: r.created_at }));
    const claimedKeys = new Set(recentEntries.filter((e) => e.eventType === 'daily_challenge' && e.createdAt.slice(0, 10) === today).map((e) => e.referenceId));
    const dailyChallenges: RewardChallenge[] = (challengeRes.data || []).slice(0, currentVip?.challengeSlots || 3).map((r: any) => ({ id: r.id, name: r.name, nameAr: r.name_ar, description: r.description, descriptionAr: r.description_ar, eventType: r.event_type, target: Number(r.target), pointsReward: Number(r.points_reward), coinsReward: Number(r.coins_reward), icon: r.icon, sortOrder: Number(r.sort_order), isActive: r.is_active, claimed: claimedKeys.has(r.id) }));
    // The claim row can be hidden from the client by RLS, while the balance row is
    // always readable and carries last_daily_claim. Trust either signal so a
    // claimed gift never re-opens on refresh.
    const lastDailyClaim = String(balanceRes.data?.last_daily_claim || '').slice(0, 10);
    const giftLedgerToday = recentEntries.find((e) => {
      if (e.eventType !== 'daily_gift') return false;
      const stamp = String(e.createdAt || '').slice(0, 10);
      return stamp === cairoToday || stamp === today;
    });
    const giftClaimedToday = Boolean(giftRes.data) || lastDailyClaim === cairoToday || Boolean(giftLedgerToday);
    const dailyGift: DailyGiftStatus = {
      claimed: giftClaimedToday,
      claimDate: giftRes.data?.claim_date || (giftClaimedToday ? cairoToday : undefined),
      dayNumber: giftRes.data?.day_number,
      streak: Number(balanceRes.data?.daily_streak || 0),
      points: giftRes.data?.points_reward ?? giftLedgerToday?.points,
      coins: giftRes.data?.coins_reward ?? giftLedgerToday?.coins,
    };
    // The computed coins, not the raw row: when the balance row is hidden and the fallback RPC
    // supplied both numbers, re-reading the row here dropped the coins and printed a real points
    // total next to a zero coin balance.
    return { points, coins, level, dailyStreak: Number(balanceRes.data?.daily_streak || 0), lastDailyClaim: balanceRes.data?.last_daily_claim, vipTier: currentVip?.id || 'none', currentLevel: levels.find((l) => l.level === level), nextLevel: levels.find((l) => l.minPoints > points), currentVip, nextVip: vipTiers.find((v) => v.minPoints > points), badges, recentEntries, dailyGift, dailyChallenges };
  } catch (error) {
    console.warn('Rewards are not available yet:', error);
    // A failed read is not a zero balance. The caller has to be able to tell the two
    // apart, or it prints 0 next to a real number on another screen.
    return { ...empty, loadFailed: true };
  }
}

export async function getRewardLedger(userId: string, offset = 0, pageSize = 20): Promise<RewardLedgerPage> {
  if (!userId || !isSupabaseConfigured) return { entries: [], hasMore: false };
  const safeOffset = Math.max(0, offset);
  const safePageSize = Math.min(50, Math.max(1, pageSize));
  const { data, error } = await supabase
    .from('reward_points_ledger')
    .select('id, points, coins, event_type, event_key, reference_id, metadata, created_at')
    .eq('user_id', userId)
    .order('created_at', { ascending: false })
    .range(safeOffset, safeOffset + safePageSize);

  if (error) throw error;
  const rows = data || [];
  return {
    entries: rows.slice(0, safePageSize).map((row: any) => ({
      id: row.id,
      points: Number(row.points || 0),
      coins: Number(row.coins || 0),
      eventType: row.event_type,
      eventKey: row.event_key,
      referenceId: row.reference_id || undefined,
      metadata: row.metadata || {},
      createdAt: row.created_at,
    })),
    hasMore: rows.length > safePageSize,
  };
}

export async function getCurrentWeeklyTasks(): Promise<WeeklyTask[]> {
  const { data, error } = await supabase.rpc('get_current_weekly_tasks');
  if (error) throw error;
  return (data || []).map((row: any) => ({
    id: String(row.id),
    name: String(row.name || ''),
    nameAr: String(row.name_ar || row.name || ''),
    description: String(row.description || ''),
    descriptionAr: String(row.description_ar || row.description || ''),
    eventType: String(row.event_type || ''),
    target: Number(row.target || 0),
    pointsReward: Number(row.points_reward || 0),
    coinsReward: Number(row.coins_reward || 0),
    icon: String(row.icon || 'target'),
    sortOrder: Number(row.sort_order || 0),
    progress: Number(row.progress || 0),
    completedAt: row.completed_at || undefined,
    claimedAt: row.claimed_at || undefined,
  }));
}

export async function claimWeeklyTask(taskId: string): Promise<{ claimed: boolean; reason?: string; points?: number; coins?: number; totalPoints?: number }> {
  const { data, error } = await supabase.rpc('claim_weekly_task', { p_task_id: taskId });
  if (error) throw error;
  // A task that paid moved points or coins; every cached copy of the profile is now wrong.
  if (data?.claimed) invalidateProfileStats();
  if (typeof window !== 'undefined' && data?.claimed) {
    window.dispatchEvent(new CustomEvent('quizspace-rewards-updated'));
  }
  return {
    claimed: Boolean(data?.claimed),
    reason: data?.reason || undefined,
    points: Number(data?.points || 0),
    coins: Number(data?.coins || 0),
    totalPoints: Number(data?.total_points || 0),
  };
}

export async function getWeeklyVipLeaderboard(): Promise<WeeklyVipLeaderboardEntry[]> {
  if (!isSupabaseConfigured) return [];
  const { data, error } = await supabase.rpc('get_weekly_vip_leaderboard');
  if (error) throw error;
  return (data || []).map((row: any) => ({
    leaderboardRank: Number(row.leaderboard_rank || 0),
    userId: String(row.user_id || ''),
    displayName: String(row.display_name || 'Quiz Space Player'),
    photoUrl: row.photo_url || undefined,
    vipTier: String(row.vip_tier || 'none'),
    weeklyPoints: Number(row.weekly_points || 0),
    isMe: Boolean(row.is_me),
  }));
}

export async function claimDailyGift(): Promise<DailyGiftStatus> {
  const { data, error } = await supabase.rpc('claim_daily_gift');
  if (error) throw error;
  // The claim changed the balance, so the cached profile read is out of date by definition.
  invalidateProfileStats();
  return { claimed: Boolean(data?.claimed), claimDate: data?.claim_date, dayNumber: data?.day_number, streak: Number(data?.streak || 0), points: Number(data?.points || 0), coins: Number(data?.coins || 0) };
}

// ---------------- DAILY REWARD BOX ----------------

export type RewardRarity = 'ordinary' | 'gold' | 'diamond';

export interface DailyRewardBoxPrize {
  id: string;
  type: 'coins' | 'points' | 'frame' | 'membership';
  points: number;
  coins: number;
  itemId?: string | null;
  itemName?: string | null;
  durationDays?: number | null;
  label: string;
}

export interface DailyRewardBoxStatus {
  claimedToday: boolean;
  claimedEver?: boolean;
  streak: number;
  planId?: string;
  nextAvailableAt?: string;
  rarity?: RewardRarity | null;
  prize?: Partial<DailyRewardBoxPrize> | null;
}

export interface DailyRewardBoxClaim {
  claimed: boolean;
  streak: number;
  dayNumber?: number;
  rarity?: RewardRarity;
  prize?: DailyRewardBoxPrize | null;
  balance?: { points: number; coins: number; level: number };
  nextAvailableAt?: string;
}

const toPrize = (raw: any): DailyRewardBoxPrize | null => {
  if (!raw || typeof raw !== 'object') return null;
  return {
    id: String(raw.id || ''),
    type: String(raw.type || 'points') as DailyRewardBoxPrize['type'],
    points: Number(raw.points || 0),
    coins: Number(raw.coins || 0),
    itemId: raw.item_id ?? null,
    itemName: raw.item_name ?? null,
    durationDays: raw.duration_days ?? null,
    label: String(raw.label || ''),
  };
};

/**
 * Today's box, as the database sees it: whether it is spent, what it paid, and
 * when the next one opens. The countdown on a fresh visit reads this, not the
 * clock in the browser, so a phone with the wrong date cannot open a box early.
 */
export async function getDailyRewardBoxStatus(): Promise<DailyRewardBoxStatus> {
  const { data, error } = await supabase.rpc('daily_reward_box_status');
  if (error) throw error;
  const prize = (data?.prize || null) as any;
  return {
    claimedToday: Boolean(data?.claimed_today),
    claimedEver: Boolean(data?.claimed_ever ?? data?.claimed_today),
    streak: Number(data?.streak || 0),
    planId: data?.plan_id || undefined,
    nextAvailableAt: data?.next_available_at || undefined,
    rarity: (prize?.rarity || null) as RewardRarity | null,
    prize: prize
      ? {
          points: Number(prize.points || 0),
          coins: Number(prize.coins || 0),
          itemId: prize.item_id ?? null,
          durationDays: prize.duration_days ?? null,
        }
      : null,
  };
}

/**
 * The draw. The prize is whatever the database rolled; nothing here chooses it,
 * and a refusal is the database saying today is spent.
 */
export async function claimDailyRewardBox(): Promise<DailyRewardBoxClaim> {
  const { data, error } = await supabase.rpc('claim_daily_reward_box');
  if (error) {
    // Once-ever guard race: the box is done, not an error to retry.
    if (/already_claimed_ever|one_shot_claims/i.test(error.message || '')) {
      return { claimed: false, streak: 0 };
    }
    throw error;
  }
  // The claim changed the balance, so the cached profile read is out of date by definition.
  invalidateProfileStats();
  const balance = data?.balance || null;
  return {
    claimed: Boolean(data?.claimed),
    streak: Number(data?.streak || 0),
    dayNumber: data?.day_number,
    rarity: (data?.rarity || undefined) as RewardRarity | undefined,
    prize: toPrize(data?.prize),
    balance: balance
      ? { points: Number(balance.points || 0), coins: Number(balance.coins || 0), level: Number(balance.level || 1) }
      : undefined,
    nextAvailableAt: data?.next_available_at || undefined,
  };
}

export interface DailyRewardBoxOdds {
  rarities: { rarity: RewardRarity; percent: number }[];
  prizes: { id: string; rarity: RewardRarity; type: string; percent: number }[];
}

/**
 * The odds the box prints, computed by the database from the same weights the
 * draw rolls. Nothing in the UI types a percentage of its own.
 */
export async function getDailyRewardBoxOdds(): Promise<DailyRewardBoxOdds> {
  const { data, error } = await supabase.rpc('daily_reward_box_odds');
  if (error) throw error;
  return {
    rarities: ((data?.rarities || []) as any[]).map((row) => ({
      rarity: String(row.rarity) as RewardRarity,
      percent: Number(row.percent || 0),
    })),
    prizes: ((data?.prizes || []) as any[]).map((row) => ({
      id: String(row.id || ''),
      rarity: String(row.rarity) as RewardRarity,
      type: String(row.type || ''),
      percent: Number(row.percent || 0),
    })),
  };
}

/**
 * Drops rentals that have run out and clears a frame or a plan that came from a
 * box and has expired. Safe to call on every load; a failure here must never
 * block the page, so it is swallowed.
 */
export async function syncRewardEntitlements(): Promise<void> {
  try {
    await supabase.rpc('sync_my_frame_entitlements');
    await supabase.rpc('sync_my_membership_entitlements');
  } catch (error) {
    console.warn('Reward entitlement sync skipped:', error);
  }
}

export async function claimDailyChallenge(challengeId: string): Promise<{ claimed: boolean; points?: number; coins?: number; totalPoints?: number }> {
  const { data, error } = await supabase.rpc('claim_daily_challenge', { p_challenge_id: challengeId });
  if (error) throw error;
  invalidateProfileStats();
  return { claimed: Boolean(data?.claimed), points: Number(data?.points || 0), coins: Number(data?.coins || 0), totalPoints: Number(data?.total_points || 0) };
}

// ---------------- SECRET WORD STARS ----------------

/**
 * Stars for a cleared كلمة السر level. Returns null when the stars function is
 * not on the database yet, so the game can show the stars it computed and skip
 * the exchange instead of offering something that cannot work.
 */
/** The player's star balance. Null when the stars column or the row is missing. */
export async function getSecretWordStars(userId: string): Promise<number | null> {
  if (!userId || userId.startsWith('user-') || !isSupabaseConfigured) return null;
  const { data, error } = await supabase
    .from('user_reward_balances')
    .select('stars')
    .eq('user_id', userId)
    .maybeSingle();
  if (error) return null;
  return data ? Number(data.stars || 0) : 0;
}

/**
 * Where the account left off in a game.
 *
 * A cleared level already pays stars that are stored on the account per game
 * and level; this reads them back, so a member picks up at the next level on
 * any device instead of opening at level one every visit. Null when the
 * function is not on the database yet, and the game then opens at level one.
 */
export async function getGameProgress(game: string): Promise<{ clearedLevels: number; stars: number } | null> {
  if (!isSupabaseConfigured) return null;
  const { data, error } = await supabase.rpc('my_game_progress', { p_game: game });
  if (error) return null;
  return {
    clearedLevels: Number(data?.cleared_levels || 0),
    stars: Number(data?.stars || 0),
  };
}

/**
 * Stars from any arcade game. One shared bank: the same column the secret-word
 * stars land in. Null when the function is not deployed, so a game still plays.
 */
export async function awardGameStars(
  game: string,
  level: number,
  stars: number,
  options: { fromQueue?: boolean; clientEventKey?: string } = {},
): Promise<{ starsAwarded: number; totalStars: number; duplicate?: boolean } | null> {
  if (!isSupabaseConfigured) return null;
  // The award's idempotency key is minted before the first send and rides
  // every retry — offline queue, background sync, a response lost after the
  // server paid — so the same completion can never pay its stars twice.
  // Level games stay uncapped: a fresh completion mints a fresh key and pays.
  const clientEventKey = options.clientEventKey || newOfflineEventId();
  const queue = () => {
    if (!options.fromQueue) {
      enqueueOfflineEvent(
        'game_stars',
        { game, level, stars, client_event_key: clientEventKey, dedupe_key: clientEventKey },
        { id: clientEventKey },
      );
    }
  };
  if (!isOnline()) {
    queue();
    return null;
  }
  let data: any;
  try {
    let result = await supabase.rpc('award_game_stars', {
      p_game: game,
      p_level: level,
      p_stars: stars,
      p_client_event_key: clientEventKey,
    });
    if (result.error && (result.error.code === 'PGRST202' || /p_client_event_key/.test(result.error.message || ''))) {
      // The idempotency migration is not applied yet: the old award still
      // pays; only the replay guard waits.
      result = await supabase.rpc('award_game_stars', {
        p_game: game,
        p_level: level,
        p_stars: stars,
      });
    }
    if (result.error) { queue(); return null; }
    data = result.data;
  } catch { queue(); return null; }
  // Stars live on the same balance row the profile read caches.
  invalidateProfileStats();
  return {
    starsAwarded: Number(data?.stars_awarded || 0),
    totalStars: Number(data?.total_stars || 0),
    duplicate: data?.duplicate === true,
  };
}

export type LuckyWheelClaim =
  | {
      ok: true;
      segmentIndex: number;
      prizeLabel: string;
      prizeType: string;
      prizeAmount: number;
      coinsAwarded: number;
      pointsAwarded: number;
      coins: number;
      points: number;
      level: number;
      stars: number;
    }
  | { ok: false; reason: 'already_claimed' | 'unauthenticated' | 'unavailable' };

/**
 * The daily lucky wheel, claimed on the server. The server rolls the prize,
 * writes the grant and returns the wedge index plus the player's real new
 * balances; the wheel animates to that index and shows those numbers. A second
 * claim the same UTC day is refused, and the refusal is not a prize.
 */
export async function claimLuckyWheel(): Promise<LuckyWheelClaim> {
  if (!isSupabaseConfigured) return { ok: false, reason: 'unavailable' };
  const { data, error } = await supabase.rpc('claim_lucky_wheel');
  if (error) {
    const message = `${error.message || ''} ${error.details || ''}`;
    if (/already_claimed_today|already_claimed_ever/i.test(message)) return { ok: false, reason: 'already_claimed' };
    if (/Authentication required|JWT|not authenticated|401/i.test(message)) {
      return { ok: false, reason: 'unauthenticated' };
    }
    return { ok: false, reason: 'unavailable' };
  }
  const row = data as Record<string, unknown> | null;
  if (!row || row.claimed !== true) return { ok: false, reason: 'unavailable' };
  // The wheel paid coins or points, so the cached profile read is out of date by definition.
  invalidateProfileStats();
  const prize = (row.prize || {}) as Record<string, unknown>;
  return {
    ok: true,
    segmentIndex: Number(row.segment_index ?? 0),
    prizeLabel: String(prize.label ?? ''),
    prizeType: String(prize.type ?? 'coins'),
    prizeAmount: Number(prize.amount ?? 0),
    coinsAwarded: Number(row.coins_awarded ?? 0),
    pointsAwarded: Number(row.points_awarded ?? 0),
    coins: Number(row.coins ?? 0),
    points: Number(row.points ?? 0),
    level: Number(row.level ?? 1),
    stars: Number(row.stars ?? 0),
  };
}

/** Whether today's wheel has been claimed, and the player's real balances. */
export async function luckyWheelStatus(): Promise<{
  claimedToday: boolean;
  claimedEver: boolean;
  segmentIndex: number | null;
  coins: number;
  points: number;
  level: number;
  stars: number;
} | null> {
  if (!isSupabaseConfigured) return null;
  const { data, error } = await supabase.rpc('lucky_wheel_status');
  if (error || !data) return null;
  const row = data as Record<string, unknown>;
  return {
    claimedToday: row.claimed_today === true,
    claimedEver: row.claimed_ever === true || row.claimed_today === true,
    segmentIndex: row.segment_index === null || row.segment_index === undefined ? null : Number(row.segment_index),
    coins: Number(row.coins ?? 0),
    points: Number(row.points ?? 0),
    level: Number(row.level ?? 1),
    stars: Number(row.stars ?? 0),
  };
}

export async function awardSecretWordStars(
  level: number,
  stars: number,
  options: { clientEventKey?: string } = {},
): Promise<{ starsAwarded: number; totalStars: number; duplicate?: boolean } | null> {
  // Same per-award key as every level game: a retry of this award presents
  // the same key and reads the original result back instead of paying twice.
  const clientEventKey = options.clientEventKey || newOfflineEventId();
  let { data, error } = await supabase.rpc('award_secret_word_stars', {
    p_level: level,
    p_stars: stars,
    p_client_event_key: clientEventKey,
  });
  if (error && (error.code === 'PGRST202' || /p_client_event_key/.test(error.message || ''))) {
    ({ data, error } = await supabase.rpc('award_secret_word_stars', {
      p_level: level,
      p_stars: stars,
    }));
  }
  if (error) return null;
  // Stars live on the same balance row the profile read caches.
  invalidateProfileStats();
  return {
    starsAwarded: Number(data?.stars_awarded || 0),
    totalStars: Number(data?.total_stars || 0),
    duplicate: data?.duplicate === true,
  };
}

/** Spends stars on coins at the store's fixed rate. Null when unavailable. */
export async function exchangeStarsForCoins(
  stars: number,
): Promise<{ coinsAwarded: number; totalCoins: number; starsLeft: number } | null> {
  const { data, error } = await supabase.rpc('exchange_stars_for_coins', { p_stars: stars });
  if (error) return null;
  // Stars live on the same balance row the profile read caches.
  invalidateProfileStats();
  return {
    coinsAwarded: Number(data?.coins_awarded || 0),
    totalCoins: Number(data?.total_coins || 0),
    starsLeft: Number(data?.stars_left || 0),
  };
}

// ---------------- PROFILE STATS & MANAGEMENT HANDLERS ----------------

// The profile screen (and the shell around it) asks for the same profile row from several
// places at once; on a slow link each copy costs tens of seconds and they all block the
// first paint. Share one read per user id.
//
// Freshness is measured from when a read settled, not from when it started. A chain on this
// site takes five to nine seconds, so an entry that expired while it was still running made
// the next caller start a second full chain - which is how one page load ended up asking for
// the enhanced profile four times and the membership status five times.
const PROFILE_STATS_TTL_MS = 8_000;

/**
 * How long the next read is refused after one failed.
 *
 * A healthy read answers in well under a second, so a failure means the network or the session is
 * in trouble; asking again faster than every few seconds adds requests without adding information.
 * Three seconds keeps a broken page to at most about twenty reads a minute from this path while
 * still recovering on the first attempt after a blip. It is deliberately shorter than the success
 * TTL: a failure should not be held as long as a good answer.
 */
const PROFILE_STATS_FAILURE_BACKOFF_MS = 3_000;

const profileStatsFlights = createSingleFlight<UserStats>({
  ttlMs: PROFILE_STATS_TTL_MS,
  failureBackoffMs: PROFILE_STATS_FAILURE_BACKOFF_MS,
});
const membershipReads = new Map<string, { at: number; promise: Promise<{ data: any; error: any }> }>();

export function clearProfileStatsCache(userId?: string): void {
  // A read that is still running is never stale, and dropping it does not make anything fresher:
  // the caller that asked for it would just start the same bundle a second time. It is kept, and
  // it stops counting as fresh the moment it settles, so the next caller after that window reads
  // again. This is what a profile save used to do to every open profile on the page.
  const dropRead = <T extends { at: number }>(map: Map<string, T>, key: string) => {
    const entry = map.get(key);
    if (!entry || entry.at !== 0) map.delete(key);
  };
  const dropAll = <T extends { at: number }>(map: Map<string, T>) => {
    Array.from(map.keys()).forEach((key) => dropRead(map, key));
  };
  if (userId) {
    profileStatsFlights.invalidate(userId);
    dropRead(membershipReads, userId);
  } else {
    profileStatsFlights.invalidateAll();
    dropAll(membershipReads);
  }
}

/**
 * The membership RPC is asked for from four different places on one page load - the profile
 * chain, the auth bootstrap, the premium check and the billing screen - and they all want the
 * same row for the same signed-in user. One read serves them all, with the same rule as the
 * profile read: a read that is still running is never stale, and freshness counts from when
 * it settled.
 */
export function readMembershipOnce(userId: string): Promise<{ data: any; error: any }> {
  const key = userId || 'signed-out';
  const existing = membershipReads.get(key);
  if (existing && (existing.at === 0 || Date.now() - existing.at < PROFILE_STATS_TTL_MS)) {
    return existing.promise;
  }
  const entry: { at: number; promise: Promise<{ data: any; error: any }> } = {
    at: 0,
    promise: Promise.resolve({ data: null, error: null }),
  };
  entry.promise = Promise.resolve(supabase.rpc('get_my_membership_status'))
    .then((res: any) => {
      entry.at = Date.now();
      return { data: res?.data ?? null, error: res?.error ?? null };
    })
    .catch((err: any) => {
      // A failed read is not shared: the next caller gets its own try.
      if (membershipReads.get(key) === entry) membershipReads.delete(key);
      return { data: null, error: err };
    });
  membershipReads.set(key, entry);
  return entry.promise;
}

const PROFILE_CACHE_PREFIX = 'quiz_profileStats:';

/**
 * Forget the cached profile read for one member, so the next read is a real one.
 *
 * The profile read is single-flighted and held for PROFILE_STATS_TTL_MS, which is right for a
 * page that reads it once, and wrong the moment a write changes the balance: after a daily chest
 * claim the HUD asked for the profile again, got the copy from before the claim, and kept showing
 * the old points and coins for the rest of the window (measured live: the read is swallowed for
 * the first 8 seconds and only fires after that). A write that changes a balance invalidates.
 */
export function invalidateProfileStats(userId?: string): void {
  try {
    if (userId) {
      // A write is the one caller that must not be served a running read: the read in flight was
      // started before the balance changed. Drop it outright.
      profileStatsFlights.delete(userId);
      localStorage.removeItem(PROFILE_CACHE_PREFIX + userId);
    } else {
      profileStatsFlights.clear();
    }
  } catch { /* storage unavailable: the in-memory entry is already gone */ }
}

/** The last profile we painted for this user, so a cold load can paint before the row arrives. */
export function readCachedProfileStats(userId: string): UserStats | null {
  if (!userId) return null;
  try {
    const raw = localStorage.getItem(PROFILE_CACHE_PREFIX + userId);
    if (!raw) return null;
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === 'object' ? (parsed as UserStats) : null;
  } catch { return null; }
}

/** Drops every cached profile on this device. Called on sign-out so a shared device keeps nothing. */
export function clearCachedProfileStats(): void {
  try {
    const keys: string[] = [];
    for (let i = 0; i < localStorage.length; i += 1) {
      const k = localStorage.key(i);
      if (k && k.indexOf(PROFILE_CACHE_PREFIX) === 0) keys.push(k);
    }
    keys.forEach((k) => localStorage.removeItem(k));
  } catch { /* storage unavailable: nothing to clear */ }
}

function writeCachedProfileStats(userId: string, stats: UserStats): void {
  if (!userId || !stats) return;
  try { localStorage.setItem(PROFILE_CACHE_PREFIX + userId, JSON.stringify(stats)); } catch { /* quota: not worth failing a read over */ }
}

export function getUserProfileStats(userId: string): Promise<UserStats> {
  // One read per member, shared by every caller, including a failure: the callers that arrive
  // while it is running or inside the failure backoff get that same result instead of each
  // paying for the whole bundle again (enhanced profile, membership, badge, quizzes, completions,
  // follows). A success is held for the TTL; a failure only for the shorter backoff.
  return profileStatsFlights.get(userId, async () => {
    const stats = await getUserProfileStatsUncached(userId);
    writeCachedProfileStats(userId, stats);
    return stats;
  });
}

const COMPLETIONS_PAGE_SIZE = 500;
const COMPLETIONS_MAX_PAGES = 40;

/**
 * Every attempt this player recorded, read in pages so no single request has to carry the whole
 * history. A failure part-way keeps the pages already read instead of throwing the list away.
 */
async function fetchOwnCompletionsPaged(userId: string): Promise<any[]> {
  const rows: any[] = [];
  for (let page = 0; page < COMPLETIONS_MAX_PAGES; page += 1) {
    const from = page * COMPLETIONS_PAGE_SIZE;
    const { data, error } = await supabase
      .from('completions')
      .select('id, quiz_id, quiz_title, taker_id, taker_name, score, total_questions, rating, feedback, essay_answers, attempt_number, created_at')
      .eq('taker_id', userId)
      .order('created_at', { ascending: false })
      .range(from, from + COMPLETIONS_PAGE_SIZE - 1);
    if (error) {
      if (rows.length === 0) throw error;
      break;
    }
    const batch = data || [];
    rows.push(...batch);
    if (batch.length < COMPLETIONS_PAGE_SIZE) break;
  }
  return rows;
}

async function getUserProfileStatsUncached(userId: string): Promise<UserStats> {
  const empty: UserStats = {
    userId: userId || '',
    name: '',
    email: '',
    photoURL: '',
    isPremium: false,
    planName: 'Free',
    planId: undefined,
    renewalDate: undefined,
    isLifetime: false,
    isFounder: false,
    isSuspended: false,
    categoryId: undefined,
    bio: '',
    location: '',
    createdQuizzes: [],
    completions: []
  } as UserStats;
  if (!userId || !isSupabaseConfigured) return empty;

  try {
    // Read the session from storage instead of asking the auth server who we are.
    // On a long-haul connection that round trip is one of the slowest things on first
    // paint, and the id it returns is already in the session we hold locally.
    const { data: { session: localSession } } = await supabase.auth.getSession();
    const authUser = localSession?.user ?? null;
    const profileColumns = 'uid, custom_id, name, email, photo_url, is_premium, plan_name, plan_id, renewal_date, is_lifetime, is_founder, is_suspended, category_id, bio, location, cover_url, phone, active_frame_id, active_quiz_frame_id, frame_photo_pan, is_admin, badge_tier, name_color, badge_color, xp, created_at';
    let userRow: any = null;
    let userError: any = null;

    // Everything below is keyed by this user's id and needs nothing else, so on the user's own row it
    // goes out together with the profile read instead of queueing behind it: the boot path drops from
    // 6-8 round trips to 2. Anyone else's profile keeps its created quizzes and completions after the
    // row, because those are keyed by the resolved id, which a custom_id in the URL can change.
    // settle() keeps a promise that ends up unused from becoming an unhandled rejection.
    const settle = <T,>(work: PromiseLike<T> | null): Promise<T> | null =>
      (work ? Promise.resolve(work).catch(() => ({ data: null, error: null } as unknown as T)) : null);
    const isOwnProfileRequest = Boolean(authUser && authUser.id === userId);
    const earlyOwnRow = isOwnProfileRequest
      ? settle(supabase.from('users').select(profileColumns).or(`uid.eq.${userId},custom_id.eq.${userId}`).maybeSingle())
      : null;
    const earlyCreatedQuizzes = isOwnProfileRequest
      ? settle(supabase.from('quizzes').select(QUIZ_LIST_COLUMNS).eq('creator_id', userId).order('created_at', { ascending: false }))
      : null;
    const earlyMembership = isOwnProfileRequest ? settle(readMembershipOnce(userId)) : null;
    const earlyBadge = isOwnProfileRequest ? getPublicVerificationBadge(userId) : null;

    // 1. First priority: Call get_enhanced_public_profile which has SECURITY DEFINER and returns true stats, xp, points, coins, frame for any user
    try {
      const { data: enhancedData, error: enhancedErr } = await supabase.rpc('get_enhanced_public_profile', { p_user_id: userId });
      if (enhancedData) {
        userRow = Array.isArray(enhancedData) ? enhancedData[0] : enhancedData;
      } else if (enhancedErr) {
        userError = enhancedErr;
      }
    } catch (e) {
      // fallback if enhanced rpc is unavailable
    }

    // 2. If current session matches requested userId, merge with direct users table (for private fields like email/phone)
    if (authUser && (authUser.id === userId || (userRow && authUser.id === userRow.uid))) {
      const ownProfile = earlyOwnRow
        ? await earlyOwnRow
        : await supabase
          .from('users')
          .select(profileColumns)
          .or(`uid.eq.${userId},custom_id.eq.${userId}`)
          .maybeSingle();
      if (ownProfile.data) {
        userRow = { ...userRow, ...ownProfile.data };
        userError = ownProfile.error || userError;
      } else if (ownProfile.error) {
        // One unreadable column must not hide the admin flag: re-read the essentials alone.
        const essentials = await supabase.from('users').select('uid, email, phone, is_admin').eq('uid', authUser.id).maybeSingle();
        if (essentials.data) userRow = { ...userRow, ...essentials.data };
      }
    }

    // 3. Fallback: call get_public_profile RPC if still not found
    if (!userRow) {
      const publicProfile = await supabase.rpc('get_public_profile', { p_user_id: userId });
      userRow = Array.isArray(publicProfile.data) ? publicProfile.data[0] : publicProfile.data;
      userError = publicProfile.error;
    }

    // 4. Fallback: public columns only, via get_public_profiles_by_ids
    // (the users table itself is self-or-admin; see getPublicProfilesByIds).
    if (!userRow) {
      const publicRows = await getPublicProfilesByIds([userId]);
      if (publicRows && publicRows.length > 0) {
        userRow = publicRows[0];
      }
    }

    // The public profile RPC returns a fixed column set and does not know about the frame's photo
    // placement, so a visitor would read a centred photo while the owner sees their own. One column,
    // read only when a frame is actually worn.
    if (userRow && userRow.active_frame_id && userRow.frame_photo_pan === undefined) {
      const panRows = await getPublicProfilesByIds([userRow.uid]);
      if (panRows && panRows.length > 0) userRow.frame_photo_pan = panRows[0].frame_photo_pan ?? null;
    }

    // The public profile RPC does not return the membership dates. Another member's card needs to know whether the plan
    // is still live, so read just those columns (readable for signed-in visitors); on failure leave them unset.
    if (userRow?.uid && !('renewal_date' in userRow)) {
      try {
        const dateRows = await getPublicProfilesByIds([userRow.uid]);
        if (dateRows && dateRows.length > 0) {
          const { renewal_date, is_lifetime, is_founder } = dateRows[0];
          userRow = { ...userRow, renewal_date, is_lifetime, is_founder };
        }
      } catch {
        // keep the public row as is
      }
    }

    if (userError) console.error(`Error loading profile for ${userId}:`, userError.message);

    const resolvedUserId = userRow?.uid || userId;
    const isOwnProfile = authUser?.id === resolvedUserId;
    const verificationBadge = earlyBadge ? await earlyBadge : await getPublicVerificationBadge(resolvedUserId);

    if (isOwnProfile && !userError) {
      const { data: membershipData } = earlyMembership
        ? await earlyMembership
        : await readMembershipOnce(resolvedUserId);
      const membership = Array.isArray(membershipData) ? membershipData[0] : membershipData;
      if (membership) {
        userRow = { ...userRow, is_premium: membership.is_premium, plan_name: membership.plan_name, membership_status: membership.membership_status, is_membership_expired: membership.is_expired };
      }
    }

    // A profile only lists titles and counts; the questions array would be the
    // whole payload for every quiz that person made.
    const { data: createdQuizzes } = earlyCreatedQuizzes
      ? await earlyCreatedQuizzes
      : await supabase
        .from('quizzes')
        .select(QUIZ_LIST_COLUMNS)
        .eq('creator_id', resolvedUserId)
        .order('created_at', { ascending: false });

    // The whole attempt history in bounded pages. One unbounded select('*') over a few thousand
    // attempts was the request that could fail outright, and when it did every counter on the
    // profile fell back to zero next to a header that was still showing the real numbers.
    let completions: any[] = [];
    if (isOwnProfile) {
      // Paged and bounded: one unbounded select('*') here was the request that could fail outright.
      // It stays sequential rather than joining the batch above, because its cost is now a few
      // bounded pages rather than one heavy read, and the paging has to start after the id is known.
      const ownCompletions = await fetchOwnCompletionsPaged(resolvedUserId);
      completions = ownCompletions.map(mapCompletionRow);
    } else {
      const publicCompletions = await supabase.rpc('get_public_completions_by_user', { p_user_id: resolvedUserId });
      if (publicCompletions.data && (publicCompletions.data as any[]).length > 0) {
        completions = (publicCompletions.data as any[]).map(mapCompletionRow);
      } else {
        const directCompletions = await supabase
          .from('completions')
          .select('id, quiz_id, quiz_title, taker_id, taker_name, score, total_questions, rating, feedback, essay_answers, attempt_number, created_at')
          .eq('taker_id', resolvedUserId)
          .order('created_at', { ascending: false })
          .limit(100);
        completions = (directCompletions.data || []).map(mapCompletionRow);
      }
    }

    let followersCount = 0;
    let followingCount = 0;
    try {
      const [followersRes, followingRes] = await Promise.all([
        supabase.from('follows').select('id', { count: 'exact', head: true }).eq('following_id', resolvedUserId),
        supabase.from('follows').select('id', { count: 'exact', head: true }).eq('follower_id', resolvedUserId),
      ]);
      followersCount = followersRes.count || 0;
      followingCount = followingRes.count || 0;
    } catch {
      // safe fallback if follows query fails
    }

    const profile = {
      userId: resolvedUserId,
      customId: userRow?.custom_id || '',
      name: userRow?.name || '',
      email: isOwnProfile ? (userRow?.email || '') : '',
      photoURL: userRow?.photo_url ? resolveProfileImageUrl(userRow.photo_url) : '',
      isPremium: Boolean(userRow?.is_premium),
      planName: userRow?.plan_name || 'Free',
      planId: userRow?.plan_id || undefined,
      renewalDate: userRow?.renewal_date || undefined,
      isLifetime: userRow?.is_lifetime || false,
      isFounder: userRow?.is_founder || false,
      isSuspended: userRow?.is_suspended || false,
      categoryId: userRow?.category_id || undefined,
      bio: userRow?.bio || '',
      location: userRow?.location || '',
      coverUrl: userRow?.cover_url || '',
      followersCount,
      followingCount,
      phone: isOwnProfile ? (userRow?.phone || '') : '',
      activeFrameId: userRow?.active_frame_id || '',
      activeQuizFrameId: userRow?.active_quiz_frame_id || '',
      framePhotoPan: (userRow?.frame_photo_pan as { x?: number; y?: number } | null) || undefined,
      isAdmin: userRow?.is_admin || false,
      // Never surface a badge/color for a non-premium user, even if the row
      // still has a stale value from a lapsed subscription.
      badgeTier: userRow?.is_premium ? normalizeBadgeTier(userRow?.badge_tier) : 'none',
      nameColor: userRow?.is_premium ? normalizeNameColor(userRow?.name_color) : 'default',
      badgeColor: userRow?.is_premium ? normalizeBadgeColor(userRow?.badge_color) : 'blue',
      verificationBadge,
      xp: Number(userRow?.xp || 0),
      points: Number(userRow?.points || 0),
      coins: Number(userRow?.coins || 0),
      rewardLevel: Number(userRow?.reward_level || 1),
      joinedDate: userRow?.created_at ? new Date(userRow.created_at).toISOString() : undefined,
      createdQuizzes: (createdQuizzes || []).map((quiz: any) => ({ ...mapQuizRow(quiz), creatorQuizFrameId: userRow?.active_quiz_frame_id || '', creatorIsPremium: userRow?.is_premium === true })),
      completions: completions || [],
    } as UserStats;
    // Whole-history counters from the database, when public.get_player_stats is deployed. The
    // list above can be one page of a longer history (a visitor gets one page), and the profile
    // must not count a different population from the board.
    const serverCounters = await fetchPlayerCounters(resolvedUserId);
    if (serverCounters) profile.counters = serverCounters;
    return profile;
  } catch (e) {
    console.error('Error loading user profile stats:', e);
    return { ...empty, loadFailed: true };
  }
}

// The board is one call to public.get_leaderboard: it ranks on the same users.xp the
// profile and every submit path write, and it returns each user's real accuracy and
// solved count from their own completions - never invented, never assembled client-side.
const LEADERBOARD_CACHE_KEY = 'quiz_space_leaderboard_v2';
// Short: one cheap call, so the board can be fresh instead of ten minutes stale.
const LEADERBOARD_CACHE_TTL = 60 * 1000;

// A balance, an XP award or a finished attempt invalidates the cached board. Otherwise the board
// can keep serving an accuracy from before the change while the profile shows the new one, which
// is the same two-numbers-one-person problem the board exists to avoid.
if (typeof window !== 'undefined') {
  window.addEventListener(PLAYER_STATS_UPDATED, () => {
    try { sessionStorage.removeItem(LEADERBOARD_CACHE_KEY); } catch { /* cache is best effort */ }
  });
}

/**
 * Whole-history counters for one player, from public.get_player_stats.
 *
 * The profile used to compute solved and accuracy from the attempt rows it had loaded, which for
 * anyone but the owner is one page of a longer history, so it counted a different population
 * from the board. This asks the database for the same aggregate the board uses. Returns null
 * when the function is not deployed yet, so the caller keeps its local computation as a fallback.
 */
export async function fetchPlayerCounters(userId: string): Promise<PlayerCounters | null> {
  if (!userId || !isSupabaseConfigured) return null;
  try {
    const { data, error } = await supabase.rpc('get_player_stats', { p_user_id: userId });
    if (error || !data) return null;
    const row: any = Array.isArray(data) ? data[0] : data;
    if (!row) return null;
    const num = (value: unknown) => (Number.isFinite(Number(value)) ? Number(value) : 0);
    return {
      xp: num(row.xp),
      attempts: num(row.attempts),
      quizzesSolved: num(row.quizzes_solved),
      quizzesCreated: num(row.quizzes_created),
      accuracy: row.accuracy === null || row.accuracy === undefined ? null : Number(row.accuracy),
      perfect: num(row.perfect_attempts),
      best: num(row.best_accuracy),
    };
  } catch {
    return null;
  }
}

export async function getGlobalLeaderboard(limitCount = 25): Promise<GlobalLeaderboardUser[]> {
  if (!isSupabaseConfigured) return [];
  try {
    const safeLimit = Math.min(50, Math.max(5, limitCount));

    try {
      const cached = sessionStorage.getItem(LEADERBOARD_CACHE_KEY);
      if (cached) {
        const parsed = JSON.parse(cached);
        if (parsed?.at && Date.now() - parsed.at < LEADERBOARD_CACHE_TTL && Array.isArray(parsed.users) && parsed.users.length) {
          return parsed.users.slice(0, safeLimit) as GlobalLeaderboardUser[];
        }
      }
    } catch { /* cache is best effort */ }

    // One call returns the whole board, already ranked by the database, with the same
    // per-user numbers this page used to assemble from a roster call plus one profile
    // call and one completions call for every user on the platform.
    const { data: boardData, error: boardError } = await supabase.rpc('get_leaderboard', { p_limit: safeLimit });
    if (boardError) throw boardError;
    const board: any[] = (boardData as any[]) || [];

    if (board.length === 0) {
      const recent = (await getRecentCompletions(safeLimit)) as any[];
      return recent.map((c, i) => {
        const xp = Math.max(0, Number(c.score || 0)) * 15;
        const summary = summarizeCompletions([c]);
        return {
          userId: c.takerId || `user-${i}`,
          customId: '',
          name: c.takerName || 'طالب متميز',
          photoUrl: '',
          xp,
          level: calculateUserLevel(xp),
          accuracy: summary.accuracy,
          quizzesSolved: summary.solved,
          quizzesCreated: 0,
          isPremium: false,
          badgeTier: 'none',
          activeFrameId: '',
          rank: i + 1,
        };
      });
    }

    const users: GlobalLeaderboardUser[] = board.map((row, index) => {
      const xp = Math.max(0, Number(row.xp ?? 0) || 0);
      const photo = row.photo_url || '';
      return {
        userId: row.uid,
        customId: row.custom_id || '',
        name: row.name || 'طالب متميز',
        photoUrl: photo ? resolveProfileImageUrl(photo) : '',
        xp,
        level: calculateUserLevel(xp),
        accuracy: row.accuracy === null || row.accuracy === undefined ? null : Number(row.accuracy),
        quizzesSolved: row.quizzes_solved === null || row.quizzes_solved === undefined ? null : Number(row.quizzes_solved),
        quizzesCreated: 0,
        isPremium: Boolean(row.is_premium),
        badgeTier: row.badge_tier || 'none',
        activeFrameId: row.active_frame_id || '',
        coverUrl: row.cover_url || '',
        rank: Number(row.rank) || index + 1,
      };
    });

    try {
      sessionStorage.setItem(LEADERBOARD_CACHE_KEY, JSON.stringify({ at: Date.now(), users }));
    } catch { /* cache is best effort */ }

    return users.slice(0, safeLimit);
  } catch (e) {
    console.error('Error fetching global leaderboard:', e);
    return [];
  }
}

export interface SaveUserProfileOptions {
  userId: string;
  name?: string;
  photoURL?: string;
  email?: string;
  bio?: string;
  location?: string;
  coverUrl?: string;
  badgeSymbol?: string;
  badgeColor?: string;
  customId?: string;
  planId?: string;
  isPremium?: boolean;
  planName?: string;
  isLifetime?: boolean;
  isFounder?: boolean;
  isSuspended?: boolean;
  categoryId?: string;
  renewalDate?: string;
  phone?: string;
  gender?: 'male' | 'female';
  birthdate?: string;
  onboarded?: boolean;
  activeFrameId?: string;
  activeQuizFrameId?: string;
}

export async function saveUserProfile(
  userIdOrOptions: string | SaveUserProfileOptions,
  name?: string,
  photoURL?: string,
  email?: string,
  bio?: string,
  location?: string,
  badgeSymbol?: string,
  badgeColor?: string,
  customId?: string,
  planId?: string,
  isPremium?: boolean,
  planName?: string,
  isLifetime?: boolean,
  isFounder?: boolean,
  isSuspended?: boolean,
  categoryId?: string,
  renewalDate?: string,
  phone?: string,
  gender?: 'male' | 'female',
  birthdate?: string,
  onboarded?: boolean,
  activeFrameId?: string,
  activeQuizFrameId?: string,
): Promise<void> {
  let userId = '';
  let coverUrl: string | undefined = undefined;
  if (typeof userIdOrOptions === 'object' && userIdOrOptions !== null) {
    userId = userIdOrOptions.userId;
    name = userIdOrOptions.name ?? name;
    photoURL = userIdOrOptions.photoURL;
    email = userIdOrOptions.email;
    bio = userIdOrOptions.bio;
    location = userIdOrOptions.location;
    coverUrl = userIdOrOptions.coverUrl;
    badgeSymbol = userIdOrOptions.badgeSymbol;
    badgeColor = userIdOrOptions.badgeColor;
    customId = userIdOrOptions.customId;
    planId = userIdOrOptions.planId;
    isPremium = userIdOrOptions.isPremium;
    planName = userIdOrOptions.planName;
    isLifetime = userIdOrOptions.isLifetime;
    isFounder = userIdOrOptions.isFounder;
    isSuspended = userIdOrOptions.isSuspended;
    categoryId = userIdOrOptions.categoryId;
    renewalDate = userIdOrOptions.renewalDate;
    phone = userIdOrOptions.phone;
    gender = userIdOrOptions.gender;
    birthdate = userIdOrOptions.birthdate;
    onboarded = userIdOrOptions.onboarded;
    activeFrameId = userIdOrOptions.activeFrameId;
    activeQuizFrameId = userIdOrOptions.activeQuizFrameId;
  } else {
    userId = String(userIdOrOptions || '');
  }

  if (!userId) return;
  if (!isSupabaseConfigured) {
    throw new Error('Supabase is not configured; cannot save user profile.');
  }

  const updatedUser: any = {
    uid: userId,
    id: userId,
    name,
    badge_symbol: badgeSymbol !== undefined ? badgeSymbol : undefined,
    badge_color: badgeColor !== undefined ? badgeColor : undefined,
    custom_id: customId !== undefined ? customId : undefined,
    active_frame_id: activeFrameId !== undefined ? activeFrameId : undefined,
    active_quiz_frame_id: activeQuizFrameId !== undefined ? activeQuizFrameId : undefined,
    updated_at: new Date().toISOString(),
  };

  if (email !== undefined) updatedUser.email = email;
  if (bio !== undefined) updatedUser.bio = bio;
  if (location !== undefined) updatedUser.location = location;

  if (coverUrl !== undefined) {
    updatedUser.cover_url = coverUrl || null;
  } else if (location !== undefined && location.includes('||customBg:')) {
    const match = location.match(/\|\|customBg:([^|]*)/);
    updatedUser.cover_url = match?.[1]?.trim() || null;
  }

  if (onboarded !== undefined) updatedUser.onboarded = onboarded;
  if (planId !== undefined) updatedUser.plan_id = planId;
  if (isPremium !== undefined) updatedUser.is_premium = isPremium;
  if (planName !== undefined) updatedUser.plan_name = planName;
  if (isLifetime !== undefined) updatedUser.is_lifetime = isLifetime;
  if (isFounder !== undefined) updatedUser.is_founder = isFounder;
  if (isSuspended !== undefined) updatedUser.is_suspended = isSuspended;
  if (categoryId !== undefined) updatedUser.category_id = categoryId;
  if (renewalDate !== undefined) updatedUser.renewal_date = renewalDate;
  if (phone !== undefined) updatedUser.phone = phone;
  if (gender !== undefined) updatedUser.gender = gender;
  if (birthdate !== undefined) updatedUser.birthdate = birthdate;
  if (onboarded !== undefined) updatedUser.onboarded = onboarded;

  // Preserve server-side entitlement fields when a generic profile save is made.
  // A broad upsert from an old/stale client payload can otherwise overwrite a
  // freshly redeemed subscription with Free/default values.
  // A save that carries the values the row already has is not a change. The cached profile is
  // enough to answer that for the common case, so an idle page settles it without a request.
  const cachedProfile = readCachedProfileStats(userId) as unknown as Record<string, unknown> | null;
  if (cachedProfile) {
    const cachedExisting: Record<string, unknown> = {
      name: cachedProfile.name,
      photo_url: cachedProfile.photoURL,
      bio: cachedProfile.bio,
      location: cachedProfile.location,
      cover_url: cachedProfile.coverUrl,
      custom_id: cachedProfile.customId,
      is_premium: cachedProfile.isPremium,
      plan_name: cachedProfile.planName,
      email: cachedProfile.email,
    };
    if (Object.keys(changedProfileFields(updatedUser, cachedExisting)).length === 0) return;
  }

  const { data: existingProfile, error: lookupError } = await supabase
    .from('users')
    .select('uid, name, photo_url, bio, location, cover_url, badge_symbol, badge_color, custom_id, email, onboarded, plan_id, is_premium, plan_name, is_lifetime, is_founder, is_suspended, category_id, renewal_date, phone, gender, birthdate, active_frame_id, active_quiz_frame_id')
    .eq('uid', userId)
    .maybeSingle();
  if (lookupError) {
    console.error(`Error checking existing user profile for ${userId}:`, lookupError.message);
    throw lookupError;
  }

  // A new or changed @handle must fit the server rule before it is sent, so
  // the member reads the Arabic reason here instead of a database refusal.
  // The handle already on the row is exempt: legacy values keep working.
  if (customId !== undefined) {
    const handleError = handleFormatError(customId, existingProfile?.custom_id);
    if (handleError) throw new Error(handleError);
    updatedUser.custom_id = normalizeHandle(customId) || null;
  }

  // Apply photo_url logic: preserve existing photo unless caller provides new one
  if (existingProfile) {
    if (photoURL !== undefined && photoURL !== '') {
      updatedUser.photo_url = photoURL;
    } else if (existingProfile.photo_url) {
      updatedUser.photo_url = existingProfile.photo_url;
    } else {
      updatedUser.photo_url = photoURL || '';
    }
  } else {
    updatedUser.photo_url = photoURL || '';
  }

  // Only what actually differs goes on the wire. When nothing does, nothing is sent: no update,
  // no updated_at bump, and no cache to invalidate for a save that changed nothing.
  const changed = changedProfileFields(updatedUser, existingProfile as Record<string, unknown> | null);
  if (existingProfile && Object.keys(changed).length === 0) return;
  // Only the profile that was saved is stale. Clearing every entry turned one save on the profile
  // screen into a fresh read for whoever the page had already loaded, and the read is the expensive
  // one: enhanced profile, membership, badge, quizzes, completions and follows.
  clearProfileStatsCache(userId);
  const payload = existingProfile
    ? { ...changed, uid: userId, id: userId, updated_at: new Date().toISOString() }
    : updatedUser;
  const { error } = existingProfile
    ? await supabase.from('users').update(payload).eq('uid', userId)
    : await supabase.from('users').insert(payload);
  if (error) {
    console.error(`Error saving user profile for ${userId}:`, error.message);
    throw error;
  }
}

// ---------------------------------------------------------------------------
// AI chat history — persisted per-user in Supabase so the conversation
// survives clearing the browser or logging in from another device. Only
// text is stored (not raw image bytes, to avoid bloating the table); a
// message that had an image attached is flagged with had_image.
// ---------------------------------------------------------------------------
export interface AIMessageRow {
  id: string;
  role: 'user' | 'cosmo';
  text: string;
  hadImage: boolean;
  createdAt: string;
  clientMessageId?: string | null;
  status?: 'pending' | 'sent' | 'failed' | 'deleted';
  mode?: string;
  conversationId?: string | null;
  serverSequence?: number | null;
  metadata?: Record<string, unknown> | null;
}

export interface AIChatConversation {
  id: string;
  title: string;
  createdAt: string;
  updatedAt: string;
  archivedAt?: string | null;
  deletedAt?: string | null;
  lastMessageAt?: string | null;
  revision?: number;
  titleSource?: 'default' | 'ai' | 'user';
  code?: string;
}

export async function getAIChatConversations(userId: string): Promise<AIChatConversation[]> {
  if (!userId || !isSupabaseConfigured) return [];
  const { data, error } = await supabase
    .from('cosmo_conversations')
    .select('id, title, created_at, updated_at, archived_at, deleted_at, last_message_at, revision, title_source')
    .eq('user_id', userId)
    .is('deleted_at', null)
    .order('updated_at', { ascending: false });
  if (error) {
    console.error('Error loading AI conversations:', error.message);
    return [];
  }
  return (data || []).map((row: any) => ({
    id: row.id,
    title: row.title,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
    archivedAt: row.archived_at,
    deletedAt: row.deleted_at,
    lastMessageAt: row.last_message_at,
    revision: Number(row.revision || 1),
    titleSource: row.title_source || 'default',
    code: formatChatCode(row.id),
  }));
}

export async function createAIChatConversation(userId: string, title?: string): Promise<AIChatConversation | null> {
  if (!userId || !isSupabaseConfigured) return null;
  const id = 'conv-' + Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  const { data, error } = await supabase
    .from('cosmo_conversations')
    .insert({ id, user_id: userId, title: title || 'محادثة جديدة', title_source: title ? 'user' : 'default' })
    .select('id, title, created_at, updated_at, archived_at, deleted_at, last_message_at, revision, title_source')
    .single();
  if (error) {
    console.error('Error creating AI conversation:', error.message);
    return null;
  }
  return {
    id: data.id,
    title: data.title,
    createdAt: data.created_at,
    updatedAt: data.updated_at,
    archivedAt: data.archived_at,
    deletedAt: data.deleted_at,
    lastMessageAt: data.last_message_at,
    revision: Number(data.revision || 1),
    titleSource: data.title_source || 'default',
    code: formatChatCode(data.id),
  };
}

export async function renameAIChatConversation(conversationId: string, title: string): Promise<void> {
  if (!isSupabaseConfigured) return;
  const { error } = await supabase.from('cosmo_conversations').update({ title, title_source: 'user' }).eq('id', conversationId);
  if (error) throw new Error('تعذر إعادة تسمية المحادثة حالياً.');
}

export async function deleteAIChatConversation(conversationId: string): Promise<void> {
  if (!isSupabaseConfigured) return;
  const { error } = await supabase
    .from('cosmo_conversations')
    .update({ deleted_at: new Date().toISOString() })
    .eq('id', conversationId)
    .is('deleted_at', null);
  if (error) throw new Error('تعذر حذف المحادثة حالياً.');
}

export async function archiveAIChatConversation(conversationId: string, archived: boolean): Promise<void> {
  if (!isSupabaseConfigured) return;
  const { error } = await supabase
    .from('cosmo_conversations')
    .update({ archived_at: archived ? new Date().toISOString() : null })
    .eq('id', conversationId)
    .is('deleted_at', null);
  if (error) throw new Error('تعذر تحديث أرشيف المحادثة حالياً.');
}

export async function getAIChatHistory(userId: string, conversationId?: string, limit = 200): Promise<AIMessageRow[]> {
  if (!userId || !isSupabaseConfigured) return [];
  let query = supabase
    .from('cosmo_messages')
    .select('id, role, text, had_image, created_at, client_message_id, status, mode, conversation_id, server_sequence, metadata')
    .eq('user_id', userId);
  query = conversationId ? query.eq('conversation_id', conversationId) : query.is('conversation_id', null);
  const { data, error } = await query.order('created_at', { ascending: true }).limit(limit);
  if (error) {
    console.error('Error loading AI history:', error.message);
    return [];
  }
  return (data || []).map((row: any) => ({
    id: row.id,
    role: row.role,
    text: row.text,
    hadImage: !!row.had_image,
    createdAt: row.created_at,
    clientMessageId: row.client_message_id,
    status: row.status || 'sent',
    mode: row.mode || 'instant',
    conversationId: row.conversation_id,
    serverSequence: row.server_sequence == null ? null : Number(row.server_sequence),
    metadata: row.metadata && typeof row.metadata === 'object' ? row.metadata : null,
  }));
}

export async function saveAIChatMessage(
  userId: string,
  role: 'user' | 'cosmo',
  text: string,
  hadImage = false,
  conversationId?: string,
  options?: { clientMessageId?: string; status?: 'pending' | 'sent' | 'failed' | 'deleted'; mode?: string; metadata?: Record<string, unknown> },
): Promise<AIMessageRow | null> {
  if (!userId || !isSupabaseConfigured) return null;
  const payload = {
    user_id: userId,
    role,
    text,
    had_image: hadImage,
    conversation_id: conversationId || null,
    client_message_id: options?.clientMessageId || null,
    status: options?.status || 'sent',
    mode: options?.mode || 'instant',
    metadata: options?.metadata || {},
  };
  // The unique index on (user_id, conversation_id, client_message_id) is partial (WHERE client_message_id IS NOT NULL),
  // and PostgREST cannot use a partial index as an ON CONFLICT target (42P10), so an upsert always failed.
  // Plain insert instead; a retry of the same client message hits the index (23505) and reads the stored row back.
  const columns = 'id, role, text, had_image, created_at, client_message_id, status, mode, conversation_id, server_sequence';
  let { data, error } = await supabase.from('cosmo_messages').insert(payload).select(columns).maybeSingle();
  if (error && (error as { code?: string }).code === '23505' && options?.clientMessageId) {
    let existing = supabase.from('cosmo_messages').select(columns)
      .eq('user_id', userId).eq('client_message_id', options.clientMessageId);
    existing = conversationId ? existing.eq('conversation_id', conversationId) : existing.is('conversation_id', null);
    const reread = await existing.maybeSingle();
    data = reread.data;
    error = reread.error;
  }
  if (error) {
    console.error('Cosmo message save failed:', (error as { code?: string }).code, error.message);
    throw new Error('تعذر حفظ رسالة المحادثة حالياً.');
  }
  if (!data) return null;
  return {
    id: data.id,
    role: data.role,
    text: data.text,
    hadImage: !!data.had_image,
    createdAt: data.created_at,
    clientMessageId: data.client_message_id,
    status: data.status,
    mode: data.mode,
    conversationId: data.conversation_id,
    serverSequence: data.server_sequence == null ? null : Number(data.server_sequence),
  };
}

export async function clearAIChatHistory(userId: string): Promise<void> {
  if (!userId || !isSupabaseConfigured) return;
  const { error } = await supabase.from('cosmo_messages').delete().eq('user_id', userId);
  if (error) {
    console.error('Error clearing AI history:', error.message);
  }
}

export interface CosmoSearchResult {
  resultType: 'message';
  resultId: string;
  conversationId: string | null;
  title: string;
  snippet: string;
  createdAt: string;
}

export async function searchAIChatContent(query: string, limit = 30): Promise<CosmoSearchResult[]> {
  if (!query.trim() || !isSupabaseConfigured) return [];
  const { data, error } = await supabase.rpc('search_cosmo_content', {
    p_query: query.trim().slice(0, 200),
    p_limit: Math.min(Math.max(limit, 1), 100),
  });
  if (error) {
    console.error('Error searching AI content:', error.message);
    return [];
  }
  return (data || []).map((row: any) => ({
    resultType: row.result_type,
    resultId: row.result_id,
    conversationId: row.conversation_id,
    title: row.title || 'محادثة',
    snippet: row.snippet || '',
    createdAt: row.created_at,
  }));
}

export interface CosmoMemorySettings {
  userId: string;
  enabled: boolean;
  autoCaptureEnabled: boolean;
  sensitiveCaptureDisabled: boolean;
  retentionDays: number | null;
  updatedAt: string;
}

export async function getCosmoMemorySettings(userId: string): Promise<CosmoMemorySettings> {
  const defaults: CosmoMemorySettings = { userId, enabled: false, autoCaptureEnabled: false, sensitiveCaptureDisabled: true, retentionDays: null, updatedAt: new Date(0).toISOString() };
  if (!userId || !isSupabaseConfigured) return defaults;
  const { data, error } = await supabase.from('cosmo_memory_settings').select('user_id, enabled, auto_capture_enabled, sensitive_capture_disabled, retention_days, updated_at').eq('user_id', userId).maybeSingle();
  if (error || !data) return defaults;
  return { userId: data.user_id, enabled: !!data.enabled, autoCaptureEnabled: !!data.auto_capture_enabled, sensitiveCaptureDisabled: data.sensitive_capture_disabled !== false, retentionDays: data.retention_days == null ? null : Number(data.retention_days), updatedAt: data.updated_at };
}

export async function updateCosmoMemorySettings(userId: string, settings: Partial<Pick<CosmoMemorySettings, 'enabled' | 'autoCaptureEnabled' | 'sensitiveCaptureDisabled' | 'retentionDays'>>): Promise<CosmoMemorySettings> {
  if (!userId || !isSupabaseConfigured) return getCosmoMemorySettings(userId);
  const { data, error } = await supabase.from('cosmo_memory_settings').upsert({
    user_id: userId,
    enabled: settings.enabled ?? false,
    auto_capture_enabled: settings.autoCaptureEnabled ?? false,
    sensitive_capture_disabled: settings.sensitiveCaptureDisabled ?? true,
    retention_days: settings.retentionDays ?? null,
    updated_at: new Date().toISOString(),
  }).select('user_id, enabled, auto_capture_enabled, sensitive_capture_disabled, retention_days, updated_at').single();
  if (error) throw new Error('تعذر حفظ إعدادات الذاكرة حالياً.');
  return { userId: data.user_id, enabled: !!data.enabled, autoCaptureEnabled: !!data.auto_capture_enabled, sensitiveCaptureDisabled: data.sensitive_capture_disabled !== false, retentionDays: data.retention_days == null ? null : Number(data.retention_days), updatedAt: data.updated_at };
}

export interface CosmoMemoryItem {
  id: string;
  userId: string;
  category: 'preference' | 'goal' | 'learning' | 'profile' | 'custom';
  content: string;
  sourceMessageId: string | null;
  status: 'active' | 'deleted';
  confidence: number | null;
  createdAt: string;
  updatedAt: string;
}

export async function listCosmoMemoryItems(userId: string): Promise<CosmoMemoryItem[]> {
  if (!userId || !isSupabaseConfigured) return [];
  let data: any[];
  try {
    data = await fetchAllPages(100, (offset) => supabase.from('cosmo_memory_items').select('id, user_id, category, content, source_message_id, status, confidence, created_at, updated_at').eq('user_id', userId).eq('status', 'active').order('updated_at', { ascending: false }).range(offset, offset + 99));
  } catch { return []; }
  return (data || []).map((row: any) => ({ id: row.id, userId: row.user_id, category: row.category, content: row.content, sourceMessageId: row.source_message_id, status: row.status, confidence: row.confidence == null ? null : Number(row.confidence), createdAt: row.created_at, updatedAt: row.updated_at }));
}

export async function deleteCosmoMemoryItem(userId: string, memoryId: string): Promise<void> {
  if (!userId || !isSupabaseConfigured) return;
  const { error } = await supabase.from('cosmo_memory_items').update({ status: 'deleted', deleted_at: new Date().toISOString() }).eq('id', memoryId).eq('user_id', userId);
  if (error) throw new Error('تعذر حذف الذاكرة حالياً.');
}

// ---------------------------------------------------------------------------
// Daily quiz — one shared, auto-regenerating quiz per subscription tier.
// Diamond refreshes every minute, Gold every hour, Free every 24 hours.
// ---------------------------------------------------------------------------
export type DailyQuizTier = 'free' | 'gold' | 'diamond';

export interface DailyQuizSlot {
  quizId: string | null;
  quizPayload?: Quiz | null;
  refreshing: boolean;
  refreshedAt: string | null;
  refreshIntervalSeconds: number;
  secondsUntilRefresh: number;
  answered: boolean;
}

export function planNameToDailyQuizTier(planName?: string, isPremium?: boolean): DailyQuizTier {
  const p = (planName || '').toLowerCase();
  if (p.includes('diamond') || p.includes('الماسي') || p.includes('الماسية')) return 'diamond';
  if (p.includes('gold') || p.includes('الذهبي') || p.includes('الذهبية')) return 'gold';
  // Some older profiles only have isPremium=true and no plan_name. Treat
  // those paid profiles as Gold instead of silently giving them the free timer.
  if (isPremium) return 'gold';
  return 'free';
}

export interface DailyQuizSlotRead {
  slot: DailyQuizSlot | null;
  /** The RPC answered successfully but this account has no slot row for its
   *  resolved tier yet. That is a first-visit state, not a service failure: the
   *  claim RPC is what creates the row, so the caller has to claim before it
   *  reports anything to the user. */
  empty: boolean;
}

export async function readUserDailyQuizSlot(userId: string, tier: DailyQuizTier): Promise<DailyQuizSlotRead> {
  if (!userId || !isSupabaseConfigured) return { slot: null, empty: false };

  // The RPC validates auth.uid() against p_user_id. Resolve the current
  // Supabase session first so a stale profile id can never produce a false
  // "service unavailable" state.
  const { data: authData, error: authError } = await supabase.auth.getUser();
  const authenticatedUserId = authData.user?.id;
  if (authError || !authenticatedUserId) {
    console.error('Daily quiz requires an authenticated Supabase session:', authError?.message || 'No session');
    return { slot: null, empty: false };
  }
  const effectiveUserId = authenticatedUserId === userId ? userId : authenticatedUserId;
  const { data, error } = await supabase.rpc('get_user_daily_quiz_slot_v2', { p_user_id: effectiveUserId, p_tier: tier });
  if (error) {
    console.error('Error loading user daily quiz slot:', {
      message: error?.message,
      code: error?.code,
      details: error?.details,
      hint: error?.hint,
      tier,
    });
    return { slot: null, empty: false };
  }
  const rows = Array.isArray(data) ? data : data ? [data] : [];
  const row: any = rows[0];
  if (!row) return { slot: null, empty: true };
  const nextAvailableMs = row.next_available_at ? new Date(row.next_available_at).getTime() : 0;
  const calculatedSeconds = nextAvailableMs > Date.now()
    ? Math.ceil((nextAvailableMs - Date.now()) / 1000)
    : 0;
  const rawSeconds = Number(row.seconds_until_refresh);
  return {
    empty: false,
    slot: {
      quizId: row.quiz_id || row.quiz_payload?.id || null,
      quizPayload: row.quiz_payload || null,
      refreshing: !!row.refreshing,
      refreshedAt: row.generated_at || null,
      refreshIntervalSeconds: Number(row.refresh_interval_seconds) || 86400,
      secondsUntilRefresh: Number.isFinite(rawSeconds) && rawSeconds > 0 ? rawSeconds : calculatedSeconds,
      answered: !!row.answered_at,
    },
  };
}

export async function getUserDailyQuizSlot(userId: string, tier: DailyQuizTier): Promise<DailyQuizSlot | null> {
  return (await readUserDailyQuizSlot(userId, tier)).slot;
}

export async function resetLegacyDailyQuizSlot(userId: string, tier: DailyQuizTier): Promise<boolean> {
  if (!userId || !isSupabaseConfigured) return false;
  const { data: authData } = await supabase.auth.getUser();
  const effectiveUserId = authData.user?.id || userId;
  const { data, error } = await supabase.rpc('reset_legacy_daily_quiz_slot', { p_user_id: effectiveUserId, p_tier: tier });
  if (error) { console.error('Error resetting legacy daily quiz slot:', error.message); return false; }
  return !!data;
}

export async function claimUserDailyQuizRefresh(userId: string, tier: DailyQuizTier): Promise<boolean> {
  if (!userId || !isSupabaseConfigured) return false;
  const { data: authData } = await supabase.auth.getUser();
  const effectiveUserId = authData.user?.id || userId;
  const { data, error } = await supabase.rpc('claim_user_daily_quiz_refresh', { p_user_id: effectiveUserId, p_tier: tier });
  if (error) { console.error('Error claiming user daily quiz refresh:', error.message); return false; }
  // A refresh can be paid for out of the balance, so the cached profile read may be wrong now.
  if (data) invalidateProfileStats();
  return !!data;
}

export async function finalizeUserDailyQuizRefresh(
  userId: string,
  tier: DailyQuizTier,
  request: { id: string; lang: 'ar' | 'en' },
): Promise<Quiz> {
  if (!userId || !isSupabaseConfigured) throw new Error('Daily quiz is unavailable.');
  const { data: authData, error: authError } = await supabase.auth.getUser();
  const effectiveUserId = authData.user?.id || userId;
  if (authError || !effectiveUserId || effectiveUserId !== userId) {
    throw authError || new Error('Daily quiz requires the signed-in account.');
  }
  const { data, error } = await supabase.rpc('finalize_user_daily_quiz_refresh_v2', {
    p_user_id: effectiveUserId,
    p_tier: tier,
    p_quiz_request: request,
  });
  if (error) throw error;
  const payload = Array.isArray(data) ? data[0] : data;
  if (!payload?.id || !Array.isArray(payload.questions) || payload.questions.length === 0) {
    throw new Error('The server did not return a valid daily quiz.');
  }
  return payload as Quiz;
}

export async function releaseUserDailyQuizRefresh(userId: string, tier: DailyQuizTier): Promise<void> {
  if (!userId || !isSupabaseConfigured) return;
  const { data: authData } = await supabase.auth.getUser();
  const effectiveUserId = authData.user?.id || userId;
  const { error } = await supabase.rpc('release_user_daily_quiz_refresh', { p_user_id: effectiveUserId, p_tier: tier });
  if (error) console.error('Error releasing user daily quiz refresh:', error.message);
}
export async function completeUserDailyQuiz(userId: string, quizId: string): Promise<boolean> {
  if (!userId || !quizId || !isSupabaseConfigured) return false;
  const { data: authData } = await supabase.auth.getUser();
  const effectiveUserId = authData.user?.id || userId;
  const { data, error } = await supabase.rpc('complete_user_daily_quiz', { p_user_id: effectiveUserId, p_quiz_id: quizId });
  if (error) {
    console.error('Error completing user daily quiz:', { message: error.message, code: error.code, details: error.details, quizId });
    return false;
  }
  if (!data) console.warn('Daily quiz completion did not match an open private slot:', quizId);
  return !!data;
}

export async function getDailyQuizSlot(tier: DailyQuizTier): Promise<DailyQuizSlot | null> {
  if (!isSupabaseConfigured) return null;
  const { data, error } = await supabase.rpc('get_user_daily_quiz_slot', { p_tier: tier }).maybeSingle();
  if (error || !data) {
    console.error('Error loading daily quiz slot:', error?.message);
    return null;
  }
  return {
    quizId: (data as any).quiz_id,
    refreshing: (data as any).refreshing,
    refreshedAt: (data as any).refreshed_at,
    refreshIntervalSeconds: (data as any).refresh_interval_seconds,
    secondsUntilRefresh: (data as any).seconds_until_refresh || 0,
    answered: !!(data as any).answered_at,
  };
}

// Returns true if the caller "won" the right to generate a fresh daily
// quiz for this tier right now (nobody else is already regenerating and
// the previous quiz has actually expired).
export async function claimDailyQuizRefresh(tier: DailyQuizTier): Promise<boolean> {
  if (!isSupabaseConfigured) return false;
  const { data, error } = await supabase.rpc('claim_user_daily_quiz_refresh', { p_tier: tier });
  if (error) {
    console.error('Error claiming daily quiz refresh:', error.message);
    return false;
  }
  return !!data;
}

export async function finalizeDailyQuizRefresh(tier: DailyQuizTier, quizId: string): Promise<void> {
  if (!isSupabaseConfigured) return;
  const { error } = await supabase.rpc('finalize_user_daily_quiz_refresh', { p_tier: tier, p_quiz_id: quizId });
  if (error) console.error('Error finalizing daily quiz refresh:', error.message);
}

// Called if generation fails after claiming, so the slot doesn't stay
// stuck on "refreshing" forever and block every other tab/user.
export async function releaseDailyQuizRefresh(tier: DailyQuizTier): Promise<void> {
  if (!isSupabaseConfigured) return;
  const { error } = await supabase.rpc('release_user_daily_quiz_refresh', { p_tier: tier });
  if (error) console.error('Error releasing daily quiz refresh:', error.message);
}

export async function checkUserPremiumStatus(userId: string): Promise<boolean> {
  if (!userId || !isSupabaseConfigured) return false;
  try {
    const { data: authData } = await supabase.auth.getUser();
    if (authData.user?.id !== userId) return false;
    const { data, error } = await readMembershipOnce(userId);
    if (error) {
      console.error('Error checking premium status:', error);
      return false;
    }
    const membership = Array.isArray(data) ? data[0] : data;
    return Boolean(membership?.is_premium);
  } catch (e) {
    console.error('Error checking premium status:', e);
    return false;
  }
}

export interface MyMembershipStatus {
  isPremium: boolean;
  planId?: string;
  planName: string;
  isLifetime: boolean;
  isFounder: boolean;
  renewalDate?: string;
  membershipStatus: 'active' | 'expired' | 'free';
  isExpired: boolean;
}

/** Read the server-calculated membership, including the effective expiry date. */
export async function getMyMembershipStatus(): Promise<MyMembershipStatus | null> {
  if (!isSupabaseConfigured) return null;
  // The RPC is granted to signed-in users only; calling it while signed out produced a
  // "permission denied for function" console error on the public pricing page.
  const { data: authData } = await supabase.auth.getUser();
  if (!authData?.user) return null;
  const { data, error } = await readMembershipOnce(authData.user.id);
  if (error) {
    console.error('Error loading current membership details:', error.message);
    throw error;
  }
  const row = Array.isArray(data) ? data[0] : data;
  if (!row) return null;
  return {
    isPremium: Boolean(row.is_premium),
    planId: row.plan_id || undefined,
    planName: row.plan_name || 'Free',
    isLifetime: Boolean(row.is_lifetime),
    isFounder: Boolean(row.is_founder),
    renewalDate: row.renewal_date || undefined,
    membershipStatus: row.membership_status || (row.is_premium ? 'active' : 'free'),
    isExpired: Boolean(row.is_expired),
  };
}

// ---------------- PREMIUM TRIAL ACTIVATION REQUEST HANDLERS (SUPABASE DIRECT) ----------------

export async function createPremiumRequest(requestId: string, reqData: any): Promise<void> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; cannot submit premium request.');
  // Resolve the authenticated user's ID to satisfy RLS policy (auth.uid() = user_id)
  let effectiveUserId = reqData.userId;
  try {
    const { data: authData } = await supabase.auth.getUser();
    if (authData?.user?.id) {
      effectiveUserId = authData.user.id;
    }
  } catch (error) { console.debug('Handled non-fatal exception:', error); }

  const numericPlanPrice = typeof reqData.planPrice === 'number' && Number.isFinite(reqData.planPrice)
    ? reqData.planPrice
    : null;
  const { error } = await supabase.from('premium_requests').insert({
    id: requestId,
    user_id: effectiveUserId,
    name: reqData.name,
    email: reqData.email,
    plan_id: reqData.planId || null,
    plan_name: reqData.planName,
    plan_price: numericPlanPrice,
    amount: reqData.amount ?? null,
    payment_method: reqData.paymentMethod || null,
    payment_screenshot: reqData.paymentScreenshot,
    coupon_id: reqData.couponId || null,
    status: reqData.status || 'pending',
  });
  if (error) {
    console.error('Error creating premium request:', error.message);
    throw error;
  }

  if (typeof window !== 'undefined') {
    window.dispatchEvent(new CustomEvent('quizspace-payment-request-submitted', {
      detail: {
        id: requestId,
        name: reqData.name,
        email: reqData.email,
        planName: reqData.planName,
        planPrice: reqData.planPrice,
        amount: reqData.amount,
        paymentMethod: reqData.paymentMethod,
        status: reqData.status || 'pending',
      }
    }));
  }
}

export async function getPremiumRequests(userId?: string, options: { adminQueue?: boolean; adminLedger?: boolean; allAdmin?: boolean; offset?: number } = {}): Promise<any[]> {
  if (!isSupabaseConfigured) return [];

  const resolvedIds: string[] = [];
  if (userId && !userId.startsWith('user-guest')) {
    resolvedIds.push(userId);
    try {
      const { data: userRow } = await supabase
        .from('users')
        .select('uid, custom_id')
        .or(`uid.eq.${userId},custom_id.eq.${userId}`)
        .limit(1)
        .maybeSingle();
      if (userRow) {
        if (userRow.uid && !resolvedIds.includes(userRow.uid)) resolvedIds.push(userRow.uid);
        if (userRow.custom_id && !resolvedIds.includes(userRow.custom_id)) resolvedIds.push(userRow.custom_id);
      }
    } catch (_) {}
  }

  try {
    const { data: authData } = await supabase.auth.getUser();
    if (authData?.user?.id && !resolvedIds.includes(authData.user.id)) {
      resolvedIds.push(authData.user.id);
    }
  } catch (error) { console.debug('Handled non-fatal exception:', error); }

  let query = supabase.from('premium_requests').select('*');
  // Admin review must not inherit the default current-user filter. RLS still
  // limits this unscoped query to administrators at the database layer.
  if (!options.adminQueue && !options.adminLedger && !options.allAdmin && resolvedIds.length > 0) {
    if (resolvedIds.length === 1) {
      query = query.eq('user_id', resolvedIds[0]);
    } else {
      query = query.in('user_id', resolvedIds);
    }
  }
  query = query.order('created_at', { ascending: false });
  const offset = Math.max(0, options.offset || 0);
  if (options.adminQueue) query = query.in('status', ['pending', 'Pending', 'PENDING']).range(offset, offset + 99);
  else if (options.adminLedger || options.allAdmin) query = query.range(offset, offset + 499);
  else query = query.range(offset, offset + 99);
  const { data, error } = await query;
  if (error) {
    console.error('Error getting premium requests:', error);
    try {
      let fallback = supabase
        .from('premium_requests')
        .select('id, user_id, name, email, plan_id, plan_name, plan_price, amount, payment_method, payment_screenshot, status, reject_reason, created_at, updated_at')
        .order('created_at', { ascending: false });
      if (!options.adminQueue && !options.adminLedger && !options.allAdmin && resolvedIds.length > 0) {
        if (resolvedIds.length === 1) fallback = fallback.eq('user_id', resolvedIds[0]);
        else fallback = fallback.in('user_id', resolvedIds);
      }
      if (options.adminQueue) fallback = fallback.in('status', ['pending', 'Pending', 'PENDING']).range(offset, offset + 99);
      else if (options.adminLedger || options.allAdmin) fallback = fallback.range(offset, offset + 499);
      else fallback = fallback.range(offset, offset + 99);
      const fallbackResult = await fallback;
      if (!fallbackResult.error && fallbackResult.data) {
        return (fallbackResult.data || []).map((row: any) => ({
          ...row,
          userId: row.user_id || row.userId,
          userName: row.name || row.userName || row.email,
          userEmail: row.email || row.userEmail,
          planId: row.plan_id || row.planId,
          planName: row.plan_name || row.planName,
          planPrice: row.plan_price ?? row.planPrice,
          amount: row.amount ?? null,
          paymentMethod: row.payment_method || row.paymentMethod,
          paymentScreenshot: row.payment_screenshot || row.paymentScreenshot,
          rejectReason: row.reject_reason || row.rejectReason,
          createdAt: row.created_at || row.createdAt,
          updatedAt: row.updated_at || row.updatedAt,
        }));
      }
    } catch (error) { console.debug('Handled non-fatal exception:', error); }
    throw error;
  }
  return (data || []).map((row: any) => ({
    ...row,
    userId: row.user_id || row.userId,
    userName: row.name || row.userName || row.email,
    userEmail: row.email || row.userEmail,
    planId: row.plan_id || row.planId,
    planName: row.plan_name || row.planName,
    planPrice: row.plan_price ?? row.planPrice,
    amount: row.amount ?? null,
    paymentMethod: row.payment_method || row.paymentMethod,
    paymentScreenshot: row.payment_screenshot || row.paymentScreenshot,
    rejectReason: row.reject_reason || row.rejectReason,
    createdAt: row.created_at || row.createdAt,
    updatedAt: row.updated_at || row.updatedAt,
  }));
}

export async function getPendingPaymentRequestsCount(): Promise<number> {
  if (!isSupabaseConfigured) return 0;
  try {
    const { count, error } = await supabase
      .from('premium_requests')
      .select('id', { count: 'exact', head: true })
      .eq('status', 'pending');
    if (error) {
      console.warn('Error fetching pending payment requests count:', error.message);
      return 0;
    }
    return count ?? 0;
  } catch (err) {
    console.warn('Failed to query pending payment count:', err);
    return 0;
  }
}


// ---------------- USER SESSIONS HANDLERS (SUPABASE DIRECT) ----------------

export async function recordUserSession(
  userId: string,
  device: string,
  userAgent?: string,
  ipAddress?: string,
  location?: string
): Promise<string | null> {
  if (!userId || !isSupabaseConfigured) return null;
  try {
    const sessionId = `sess_${Date.now()}_${Math.random().toString(36).substring(2, 7)}`;
    const { error } = await supabase.from('user_sessions').insert({
      id: sessionId,
      user_id: userId,
      device,
      user_agent: userAgent || null,
      ip_address: ipAddress || null,
      location: location || null,
      last_active: new Date().toISOString(),
    });
    if (error) {
      console.warn('Could not record user session to Supabase:', error.message);
      return null;
    }
    return sessionId;
  } catch (e) {
    console.warn('User session record exception:', e);
    return null;
  }
}

export async function getUserSessions(userId: string): Promise<any[]> {
  if (!userId || !isSupabaseConfigured) return [];
  try {
    const { data, error } = await supabase
      .from('user_sessions')
      .select('id, user_id, device, user_agent, ip_address, location, last_active, created_at')
      .eq('user_id', userId)
      .order('last_active', { ascending: false })
      .limit(50);

    if (error) {
      console.warn('Error fetching user sessions from Supabase:', error.message);
      return [];
    }
    return (data || []).map((row: any) => ({
      id: row.id,
      userId: row.user_id,
      device: row.device,
      userAgent: row.user_agent,
      ipAddress: row.ip_address,
      location: row.location,
      lastActive: row.last_active,
      createdAt: row.created_at,
    }));
  } catch (e) {
    console.warn('Exception fetching user sessions:', e);
    return [];
  }
}

export async function terminateUserSession(sessionId: string, userId: string): Promise<boolean> {
  if (!sessionId || !userId || !isSupabaseConfigured) return false;
  try {
    const { error } = await supabase
      .from('user_sessions')
      .delete()
      .eq('id', sessionId)
      .eq('user_id', userId);

    if (error) {
      console.error('Error terminating session:', error.message);
      return false;
    }
    return true;
  } catch (e) {
    console.error('Exception terminating session:', e);
    return false;
  }
}

export async function updatePremiumRequest(
  requestId: string,
  status: 'approved' | 'rejected',
  userId: string,
  rejectReason?: string,
  planName?: string,
  planId?: string
): Promise<void> {
  if (!isSupabaseConfigured) {
    throw new Error('Supabase is not configured; cannot update premium request.');
  }

  if (status === 'approved') {
    let targetUserId = userId;
    let requestRow: { user_id?: string | null; payment_screenshot?: string | null; plan_name?: string | null; plan_id?: string | null } | null = null;
    if (!targetUserId) {
      try {
        const { data: reqRow } = await supabase.from('premium_requests').select('user_id, payment_screenshot, plan_name, plan_id').eq('id', requestId).maybeSingle();
        requestRow = reqRow;
        if (reqRow?.user_id) targetUserId = reqRow.user_id;
      } catch (error) { console.debug('Handled non-fatal exception:', error); }
    } else {
      try {
        const { data: reqRow } = await supabase.from('premium_requests').select('user_id, payment_screenshot, plan_name, plan_id').eq('id', requestId).maybeSingle();
        requestRow = reqRow;
      } catch (error) { console.debug('Handled non-fatal exception:', error); }
    }

    const { error } = await supabase.rpc('approve_premium_request', {
      p_request_id: requestId,
      p_user_id: targetUserId,
    });
    if (error) {
      // Only fall back to a direct table update when the RPC itself is missing
      // (older project without the function). Business rejections - coupon over
      // its limit, already used, request not pending - must surface to the admin,
      // not be bypassed by a silent direct update.
      const rpcMissing = error.code === 'PGRST202'
        || /could not find the function|schema cache/i.test(error.message || '');
      if (!rpcMissing) {
        console.error('approve_premium_request RPC rejected the approval:', error.message);
        throw new Error(error.message || 'Unable to approve the subscription request.');
      }
      console.warn('approve_premium_request RPC missing, attempting direct table update fallback:', error.message);
      const { error: directErr } = await supabase.from('premium_requests').update({
        status: 'approved',
        updated_at: new Date().toISOString(),
      }).eq('id', requestId);
      if (directErr) {
        console.error('Error in direct approval fallback:', directErr.message);
        throw new Error('Unable to approve the subscription request.');
      }
      if (targetUserId) {
        const trialDuration = getTrialOfferDurationFromMarker(requestRow?.payment_screenshot);
        const fallbackRenewalDate = trialDuration ? getTrialRenewalDate(trialDuration) : undefined;
        await updateUserSubscription(
          targetUserId,
          true,
          planName || requestRow?.plan_name || 'Premium',
          planId || requestRow?.plan_id || undefined,
          false,
          false,
          fallbackRenewalDate,
        ).catch(() => {});
      }
    }
    return;
  }

  const { error: reqError } = await supabase.from('premium_requests').update({
    status, reject_reason: rejectReason, updated_at: new Date().toISOString(),
  }).eq('id', requestId);
  if (reqError) {
    console.error('Error updating premium activation status:', reqError.message);
    throw reqError;
  }

}

// ---------------- CLASSIFIED QUESTION RATINGS HANDLERS (SUPABASE DIRECT) ----------------

export async function rateQuestion(
  userId: string,
  quizId: string,
  quizTitle: string,
  questionId: string,
  questionText: string,
  ratingValue: 'like' | 'dislike'
): Promise<void> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; question rating cannot be saved.');
  if (isGuestIdentity(userId)) throw new Error('Question ratings require a signed-in account.');
  const normalizedQuizId = String(quizId ?? '').trim();
  const normalizedQuestionId = String(questionId ?? '').trim();
  if (!normalizedQuizId || !normalizedQuestionId) throw new Error('Quiz and question identifiers are required for a rating.');

  const authApi = (supabase as any).auth;
  if (typeof authApi?.getUser !== 'function') throw new Error('The authenticated session is unavailable.');
  const { data: authData, error: authError } = await authApi.getUser();
  const authenticatedUserId = authData?.user?.id;
  if (authError || !authenticatedUserId) throw authError || new Error('Sign in before rating a question.');

  const { data, error } = await supabase.from('question_ratings').upsert({
    // Keep IDs quiz-scoped and use the natural triple as the conflict target,
    // so legacy keys and newly rated rows cannot create duplicates.
    id: `${authenticatedUserId}_${normalizedQuizId}_${normalizedQuestionId}`,
    user_id: authenticatedUserId,
    quiz_id: normalizedQuizId,
    quiz_title: quizTitle,
    question_id: normalizedQuestionId,
    question_text: questionText,
    rating_value: ratingValue,
  }, { onConflict: 'user_id,quiz_id,question_id' })
    .select('user_id,quiz_id,question_id,rating_value')
    .single();
  if (error) {
    console.error('Error in rateQuestion:', { message: error.message, code: error.code });
    throw error;
  }
  if (!data
    || data.user_id !== authenticatedUserId
    || String(data.quiz_id) !== normalizedQuizId
    || String(data.question_id) !== normalizedQuestionId
    || data.rating_value !== ratingValue) {
    throw Object.assign(new Error('Supabase did not confirm the saved question rating.'), { code: 'RATING_SAVE_UNCONFIRMED' });
  }
}

export async function getUserRatedQuestions(userId: string): Promise<QuestionRating[]> {
  if (!userId || isGuestIdentity(userId) || !isSupabaseConfigured) return [];
  try {
    const authApi = (supabase as any).auth;
    if (typeof authApi?.getUser !== 'function') return [];
    const { data: authData, error: authError } = await authApi.getUser();
    const authenticatedUserId = authData?.user?.id;
    if (authError || !authenticatedUserId) return [];
    const { data, error } = await supabase.from('question_ratings').select('id,user_id,quiz_id,quiz_title,question_id,question_text,rating_value,created_at').eq('user_id', authenticatedUserId);
    if (error) throw error;
    return (data || []).map((row: any) => ({
      id: String(row.id),
      userId: String(row.user_id),
      quizId: String(row.quiz_id),
      quizTitle: String(row.quiz_title || ''),
      questionId: String(row.question_id),
      questionText: String(row.question_text || ''),
      ratingValue: row.rating_value === 'dislike' ? 'dislike' : 'like',
      createdAt: String(row.created_at || ''),
    }));
  } catch (error) {
    console.error('Error loading question ratings:', error);
    throw error;
  }
}

// ---------------- MARKETING PROMOTIONS SYSTEMS (SUPABASE DIRECT) ----------------

export async function getPromotions(): Promise<Promotion[]> {
  if (isSupabaseConfigured) {
    try {
      const data = await fetchAllPages(50, (offset) => supabase.from('promotions').select('id, discount_percent, end_date, applicable_plans, is_active, created_at').eq('is_active', true).order('created_at', { ascending: false }).range(offset, offset + 49));
      return data as unknown as Promotion[];
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
  return [];
}

export async function savePromotion(promo: Promotion): Promise<void> {
  if (isSupabaseConfigured) {
    try {
      const { error } = await supabase.from('promotions').upsert(promo as any);
      if (error) console.error('Error saving promotion:', error.message);
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
}

export async function deletePromotion(promoId: string): Promise<void> {
  if (isSupabaseConfigured) {
    try {
      const { error } = await supabase.from('promotions').delete().eq('id', promoId);
      if (error) console.error('Error deleting promotion:', error.message);
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
}

// ---------------- COUPONS CODES REDUCTIONS (SUPABASE DIRECT) ----------------

export async function getCoupons(): Promise<Coupon[]> {
  if (!isSupabaseConfigured) return [];
  // Live on every call, as always — but whole: a coupon past an arbitrary
  // 500-row cut would vanish from the admin list and every lookup by id.
  let data: any[];
  try {
    data = await fetchAllPages(500, (offset) => supabase.from('coupon_codes').select('*').order('created_at', { ascending: false }).range(offset, offset + 499));
  } catch (error) {
    console.error('Error loading coupons:', error);
    throw error;
  }
  // AdminSubscriptions.tsx reads the camelCase names (c.applicablePlans, etc.)
  // while the DB row comes back snake_case — alias both so existing UI code
  // that reads either casing keeps working.
  return (data || []).map((row: any) => ({
    ...row,
    discountPercent: row.discount_percent,
    maxUses: row.max_uses,
    usedCount: row.used_count,
    expiryDate: row.expiry_date,
    isActive: row.is_active,
    createdAt: row.created_at,
    applicablePlans: row.applicable_plans,
  }));
}

export async function getCouponByCode(code: string): Promise<Coupon | null> {
  if (!code || !isSupabaseConfigured) return null;
  const cleanedCode = code.trim().toUpperCase();
  let data: any = null;
  let error: any = null;
  ({ data, error } = await supabase.rpc('get_coupon_by_code', { p_code: cleanedCode }));

  // Keep coupon validation resilient if the RPC is unavailable. The direct
  // fallback is an exact match only (never ilike: % and _ in a typed code
  // must not act as wildcards), and RLS only exposes public coupons this
  // way -- private codes resolve solely through the exact-code RPC above.
  if (error || !data || (Array.isArray(data) && data.length === 0)) {
    if (error) console.error('RPC coupon lookup failed; using direct lookup:', error);
    const byCode = await supabase
      .from('coupon_codes')
      .select('id,code,discount_percent,max_uses,used_count,expiry_date,is_active,applicable_plans')
      .eq('code', cleanedCode)
      .limit(1)
      .maybeSingle();
    if (!byCode.data && !byCode.error) {
      const byId = await supabase
        .from('coupon_codes')
        .select('id,code,discount_percent,max_uses,used_count,expiry_date,is_active,applicable_plans')
        .eq('id', cleanedCode)
        .limit(1)
        .maybeSingle();
      data = byId.data;
      error = byId.error;
    } else {
      data = byCode.data;
      error = byCode.error;
    }
  }

  if (error) {
    console.error('Error looking up coupon:', error);
    return null;
  }
  // get_coupon_by_code is declared as RETURNS SETOF coupon_codes, so
  // Supabase returns an array even though the lookup is limited to one row.
  // Normalize it here so every caller receives the documented Coupon object.
  const row: any = Array.isArray(data) ? data[0] : data;
  if (!row) return null;
  return {
    ...row,
    discountPercent: row.discountPercent ?? row.discount_percent,
    maxUses: row.maxUses ?? row.max_uses,
    usedCount: row.usedCount ?? row.used_count,
    expiryDate: row.expiryDate ?? row.expiry_date,
    isActive: row.isActive ?? row.is_active,
    createdAt: row.createdAt ?? row.created_at,
    applicablePlans: row.applicablePlans ?? row.applicable_plans,
  } as Coupon;
}

export async function saveCoupon(coupon: Coupon): Promise<void> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; cannot save coupon.');
  // coupon_codes only has snake_case columns (discount_percent, max_uses, ...),
  // but callers (e.g. AdminSubscriptions.tsx) build the object with camelCase
  // keys. Upserting the object as-is sent unknown columns like "applicablePlans"
  // straight to PostgREST, which rejected the whole request — that's the
  // "حدث خطأ أثناء حفظ الكود" error. Normalize to snake_case here so either
  // casing works.
  const row: any = {
    id: coupon.id,
    code: coupon.code,
    discount_percent: coupon.discountPercent ?? coupon.discount_percent ?? 0,
    max_uses: coupon.maxUses ?? coupon.max_uses ?? 0,
    used_count: coupon.usedCount ?? coupon.used_count ?? 0,
    expiry_date: coupon.expiryDate ?? coupon.expiry_date ?? null,
    is_active: coupon.isActive ?? coupon.is_active ?? true,
    created_at: coupon.createdAt ?? coupon.created_at ?? new Date().toISOString(),
    applicable_plans: coupon.applicablePlans ?? coupon.applicable_plans ?? 'silver,gold,diamond',
  };
  const { error } = await supabase.rpc('admin_save_coupon', { p_coupon: row });
  if (error) {
    console.error('Error saving coupon via admin RPC:', error.message);
    throw error;
  }
}

export async function deleteCoupon(couponId: string): Promise<void> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; cannot delete coupon.');
  const { error } = await supabase.rpc('admin_delete_coupon', { p_coupon_id: couponId });
  if (error) {
    console.error('Error deleting coupon via admin RPC:', error.message);
    throw error;
  }
}

// ---------------- SCORE METRICS INTEGRATION (SUPABASE DIRECT) ----------------

export async function getBestScoreByQuizId(quizId: string): Promise<number> {
  if (isSupabaseConfigured) {
    try {
      const { data, error } = await supabase.rpc('get_public_best_score', { p_quiz_id: quizId });
      if (error) throw error;
      return Number(data || 0);
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
  return 0;
}

function mapCompletionRow(row: any): QuizCompletion {
  return {
    id: row.id,
    quizId: row.quiz_id ?? row.quizId ?? '',
    quizTitle: row.quiz_title ?? row.quizTitle ?? '',
    takerId: row.taker_id ?? row.takerId ?? '',
    takerName: row.taker_name ?? row.takerName ?? '',
    score: Number(row.score ?? 0),
    totalQuestions: Number(row.total_questions ?? row.totalQuestions ?? 0),
    rating: row.rating ?? undefined,
    feedback: row.feedback ?? undefined,
    createdAt: row.created_at ?? row.createdAt ?? new Date().toISOString(),
    attemptNumber: row.attempt_number ? Number(row.attempt_number) : undefined,
    isBest: row.is_best ?? undefined,
    essayAnswers: row.essay_answers ?? undefined,
    reviewStatus: row.review_status ?? 'completed',
    creatorFeedback: row.creator_feedback ?? '',
    reviewedAt: row.reviewed_at ?? undefined,
    hasPendingEssay: row.has_pending_essay === true || row.review_status === 'pending_creator_review',
  };
}

export async function getCompletionsByQuizId(quizId: string): Promise<QuizCompletion[]> {
  if (isSupabaseConfigured) {
    try {
      const { data, error } = await supabase.rpc('get_public_completions_by_quiz', { p_quiz_id: quizId });
      if (!error && data) return (data as any[]).map(mapCompletionRow);
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
  return [];
}

export interface TeacherQuizProgressRow {
  studentId: string;
  studentName: string;
  studentPhoto?: string;
  completed: boolean;
  score: number | null;
  totalQuestions: number | null;
  completedAt?: string;
  attemptsCount: number;
}

export async function getTeacherQuizProgress(quizId: string): Promise<TeacherQuizProgressRow[]> {
  if (!isSupabaseConfigured || !quizId) return [];
  const { data, error } = await supabase.rpc('get_teacher_quiz_progress', { p_quiz_id: quizId });
  if (error) throw error;
  return (Array.isArray(data) ? data : []).map((row: any) => ({
    studentId: String(row.student_id || ''),
    studentName: String(row.student_name || 'طالب'),
    studentPhoto: row.student_photo || undefined,
    completed: row.completed === true,
    score: row.score == null ? null : Number(row.score),
    totalQuestions: row.total_questions == null ? null : Number(row.total_questions),
    completedAt: row.completed_at || undefined,
    attemptsCount: Number(row.attempts_count || 0),
  }));
}

/**
 * Admin-only delete for a quiz the caller does not own. The database function reads the caller's
 * admin flag from the users row and raises not_admin otherwise, so nothing here can grant it.
 */
export async function adminDeleteQuiz(quizId: string): Promise<boolean> {
  const { data, error } = await supabase.rpc('admin_delete_quiz', { p_quiz_id: quizId });
  if (error) throw error;
  return data === true;
}

/**
 * Who solved this quiz, through quiz_solvers: one row per solver with their best score, how many
 * attempts they took and when they last played. The database refuses anyone who is not the quiz's
 * creator or an admin, so the panel can only ever show a list the caller is allowed to see.
 */
export async function getQuizSolvers(quizId: string): Promise<QuizCompletion[]> {
  const { data, error } = await supabase.rpc('quiz_solvers', { p_quiz_id: quizId });
  if (error) throw error;
  return ((data || []) as any[]).map(row => ({
    id: `solver-${row.taker_id}-${row.last_played_at}`,
    quizId,
    quizTitle: '',
    takerId: row.taker_id,
    takerName: row.taker_name,
    score: row.best_score,
    totalQuestions: row.total_questions,
    rating: 0,
    feedback: '',
    attemptNumber: Number(row.attempts) || 1,
    isBest: true,
    createdAt: row.last_played_at,
    reviewStatus: 'completed',
    hasPendingEssay: false,
  })) as QuizCompletion[];
}

export async function getQuizTakersUnique(quizId: string): Promise<QuizCompletion[]> {
  // Returns one row per solver: best score + attempt count (deduplicates repeat solvers)
  if (isSupabaseConfigured) {
    try {
      const { data, error } = await supabase.rpc('get_quiz_takers_unique', { p_quiz_id: quizId });
      if (!error && data) {
        return (data as any[]).map(row => ({
          id: `unique-${row.taker_id}-${row.last_attempt_at}`,
          quizId: quizId,
          quizTitle: '',
          takerId: row.taker_id,
          takerName: row.taker_name,
          score: row.best_score,
          totalQuestions: row.total_questions,
          rating: row.rating,
          feedback: '',
          attemptNumber: row.attempts_count,
          isBest: true,
          createdAt: row.last_attempt_at,
          reviewStatus: row.review_status || 'completed',
          hasPendingEssay: row.has_pending_essay === true || row.review_status === 'pending_creator_review',
        }));
      }
    } catch (e) { console.warn('get_quiz_takers_unique RPC failed, falling back to client dedup:', e); }
  }
  // Client-side fallback: group by taker_id, keep latest
  const all = await getCompletionsByQuizId(quizId);
  const map = new Map<string, QuizCompletion>();
  for (const comp of all) {
    const existing = map.get(comp.takerId);
    if (!existing || (comp.createdAt && comp.createdAt > existing.createdAt)) {
      map.set(comp.takerId, comp);
    }
  }
  return Array.from(map.values());
}

export async function getPendingEssayReviews(quizId?: string): Promise<PendingEssayReview[]> {
  if (!isSupabaseConfigured) return [];
  try {
    const { data, error } = await supabase.rpc('get_pending_essay_reviews', {
      p_quiz_id: quizId || null,
    });
    if (error) {
      console.warn('get_pending_essay_reviews RPC failed:', error);
      return [];
    }
    return (Array.isArray(data) ? data : []).map((row: any) => ({
      completionId: String(row.completion_id || ''),
      quizId: String(row.quiz_id || ''),
      quizTitle: String(row.quiz_title || ''),
      takerId: String(row.taker_id || ''),
      takerName: String(row.taker_name || 'طالب'),
      isGuest: row.is_guest === true,
      score: Number(row.score ?? 0),
      totalQuestions: Number(row.total_questions ?? 0),
      essayAnswers: row.essay_answers || {},
      questions: Array.isArray(row.questions) ? row.questions : [],
      createdAt: row.created_at || new Date().toISOString(),
      reviewStatus: (row.review_status || 'pending_creator_review') as 'pending_creator_review' | 'completed',
      creatorFeedback: String(row.creator_feedback || ''),
      attemptNumber: row.attempt_number ? Number(row.attempt_number) : undefined,
    }));
  } catch (err) {
    console.error('Error fetching pending essay reviews:', err);
    return [];
  }
}

export async function gradeQuizEssayAttempt(
  completionId: string,
  isGuest: boolean,
  awardedScore: number,
  feedback = ''
): Promise<boolean> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured.');
  const { data, error } = await supabase.rpc('grade_quiz_essay_attempt', {
    p_completion_id: completionId,
    p_is_guest: isGuest,
    p_awarded_score: awardedScore,
    p_feedback: feedback,
  });
  if (error) {
    console.error('grade_quiz_essay_attempt failed:', error);
    throw error;
  }
  return data === true;
}

export async function getSiteStats(): Promise<any> {
  if (isSupabaseConfigured) {
    try {
      const { data, error } = await supabase.rpc('get_site_stats');
      if (!error && data) return data;
    } catch (e) { console.warn('get_site_stats RPC failed:', e); }
  }
  return null;
}

export async function getRecentCompletions(limitCount = 10): Promise<QuizCompletion[]> {
  if (isSupabaseConfigured) {
    try {
      const safeLimit = Math.min(50, Math.max(1, Math.floor(limitCount)));
      const { data, error } = await supabase.rpc('get_public_recent_completions', { p_limit: safeLimit });
      if (!error && data) return (data as any[]).map(mapCompletionRow);
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
  return [];
}

// ---------------- SOCIAL: MOODS & COMMUNITY NETWORK POSTS (SUPABASE DIRECT / LOCAL FALLBACK) ----------------

function mapCommunityPostRow(row: any): any {
  return {
    id: row.id,
    text: row.text,
    authorId: row.author_id,
    authorName: row.author_name,
    createdAt: row.created_at,
    updatedAt: row.updated_at || null,
    likes: row.likes || 0,
    likedBy: row.liked_by || [],
    authorBadgeSymbol: row.author_badge_symbol || '',
    authorBadgeColor: row.author_badge_color || '',
    authorBadgeTier: row.author_badge_tier || 'none',
    authorNameColor: row.author_name_color || 'default',
    viewsCount: row.views_count || 0,
    viewers: row.viewers || [],
  };
}

export const COMMUNITY_POSTS_PAGE_SIZE = 100;

/// One page of the feed, newest first. `before` is the oldest loaded post's
/// created_at: «عرض المزيد» asks for the page older than that, so posts
/// published while reading never shift the window or repeat a row.
export async function getCommunityPosts(before?: string): Promise<any[]> {
  if (!isSupabaseConfigured) {
    console.error('Supabase is not configured; community posts require a database connection.');
    return [];
  }
  // Overlapping polls (feed interval + react-query refetch) share one request.
  return communityPostsFlights.get(`community-posts:${before || 'latest'}`, () => fetchCommunityPosts(before));
}

async function fetchCommunityPosts(before?: string): Promise<any[]> {
  let query = supabase
    .from('community_posts')
    .select('id, text, author_id, author_name, author_badge_symbol, author_badge_color, author_badge_tier, author_name_color, likes, liked_by, views_count, viewers, created_at, updated_at')
    .order('created_at', { ascending: false })
    .limit(COMMUNITY_POSTS_PAGE_SIZE);
  if (before) query = query.lt('created_at', before);
  const { data, error } = await query;
  if (error) {
    console.error('Failed to load community posts:', error);
    throw error;
  }
  // NOTE: previously this returned raw snake_case Supabase rows directly, but
  // the rendering code reads camelCase fields (post.authorName, post.likedBy,
  // etc.) - meaning author name/badge/likes were silently never displaying
  // correctly for real (non-cached) posts. Mapping fixes that.
  return (data || []).map(mapCommunityPostRow);
}

export async function createCommunityPost(
  text: string,
  authorId: string,
  authorName: string,
  authorBadgeSymbol?: string,
  authorBadgeColor?: string,
  authorBadgeTier?: BadgeTier,
  authorNameColor?: NameColorKey
): Promise<any> {
  if (!isSupabaseConfigured) {
    throw new Error('Supabase is not configured; cannot create a community post.');
  }
  const newPost = {
    id: 'cp-' + Math.random().toString(36).substring(2, 11),
    text,
    author_id: authorId,
    author_name: authorName,
    author_badge_symbol: authorBadgeSymbol || '',
    author_badge_color: authorBadgeColor || '',
    author_badge_tier: authorBadgeTier || 'none',
    author_name_color: authorNameColor || 'default',
    likes: 0,
    liked_by: [],
    created_at: new Date().toISOString()
  };

  const { data, error } = await supabase.from('community_posts').insert(newPost).select().single();
  if (error) {
    console.error('Failed to create community post:', error);
    throw error;
  }
  return mapCommunityPostRow(data);
}

export async function likeCommunityPost(postId: string, userId: string): Promise<any> {
  if (!isSupabaseConfigured) {
  }
  // Uses the toggle_post_like RPC defined in the 20260723 migration so the
  // like/unlike toggle happens atomically in Postgres instead of a local mirror.
  const { data, error } = await supabase.rpc('toggle_post_like', {
    p_post_id: postId,
    p_user_id: userId
  });
  if (error) {
    console.error('Failed to toggle post like:', error);
    throw error;
  }
  return data;
}

// ---------------------------------------------------------------------------
// Community post reactions — six reaction types instead of a single like.
// ---------------------------------------------------------------------------
export type ReactionType = 'like' | 'love' | 'laugh' | 'wow' | 'sad' | 'fire';

export interface PostReactionResult {
  counts: Partial<Record<ReactionType, number>>;
  myReaction: ReactionType | null;
}

export async function togglePostReaction(postId: string, reaction: ReactionType): Promise<PostReactionResult> {
  const { data, error } = await supabase.rpc('toggle_post_reaction', {
    p_post_id: postId,
    p_reaction: reaction,
  });
  if (error) {
    console.error('Failed to toggle post reaction:', error);
    throw error;
  }
  return {
    counts: data?.counts || {},
    myReaction: data?.myReaction ?? data?.my_reaction ?? null,
  };
}

// Batch-load reaction breakdowns + the current user's own reaction for a
// list of posts in one round trip (used when the community feed first loads).
export async function getReactionsForPosts(
  postIds: string[],
  currentUserId?: string
): Promise<Record<string, PostReactionResult>> {
  if (!isSupabaseConfigured || postIds.length === 0) return {};
  const { data, error } = await supabase
    .from('post_reactions')
    .select('post_id, user_id, reaction')
    .in('post_id', postIds);
  if (error) {
    console.error('Failed to load post reactions:', error.message);
    return {};
  }
  const result: Record<string, PostReactionResult> = {};
  for (const row of data || []) {
    if (!result[row.post_id]) result[row.post_id] = { counts: {}, myReaction: null };
    const entry = result[row.post_id];
    entry.counts[row.reaction as ReactionType] = (entry.counts[row.reaction as ReactionType] || 0) + 1;
    if (currentUserId && row.user_id === currentUserId) {
      entry.myReaction = row.reaction as ReactionType;
    }
  }
  return result;
}

export async function deleteCommunityPost(postId: string): Promise<boolean> {
  if (!isSupabaseConfigured) {
    throw new Error('Supabase is not configured; cannot delete a community post.');
  }
  const { data, error } = await supabase.rpc('delete_community_post', { p_post_id: postId });
  if (error) {
    console.error('Failed to delete community post:', error);
    throw error;
  }
  return data === true;
}

export async function updateCommunityPost(postId: string, text: string): Promise<any> {
  if (!isSupabaseConfigured) {
    throw new Error('Supabase is not configured; cannot update a community post.');
  }
  const { data, error } = await supabase.rpc('update_community_post', {
    p_post_id: postId,
    p_text: text,
  });
  if (error) {
    console.error('Failed to update community post:', error);
    throw error;
  }
  return mapCommunityPostRow(data);
}

// ---------------- COMMUNICATION: CHATS & DIRECT MESSAGES (SUPABASE DIRECT) ----------------

function mapDirectMessageRow(row: any): any {
  return {
    id: row.id,
    senderId: row.sender_id,
    senderName: row.sender_name,
    receiverId: row.receiver_id,
    receiverName: row.receiver_name,
    text: row.text,
    isRead: !!row.is_read,
    createdAt: row.created_at,
  };
}

export const DIRECT_MESSAGES_PAGE_SIZE = 500;

export async function getDirectMessages(userId: string, offset = 0): Promise<any[]> {
  if (!userId || isGuestIdentity(userId)) return [];
  if (!isSupabaseConfigured) return [];
  // The inbox polls this from two effects at once; overlapping calls for the
  // same user share one request instead of racing identical downloads.
  return directMessagesFlights.get(`direct-messages:${userId}:${offset}`, async () => {
    try {
      const { data, error } = await supabase.from('direct_messages')
        .select('id, sender_id, sender_name, receiver_id, receiver_name, text, is_read, created_at')
        .or(`sender_id.eq.${userId},receiver_id.eq.${userId}`)
        .order('created_at', { ascending: false })
        .range(offset, offset + DIRECT_MESSAGES_PAGE_SIZE - 1);
      // The inbox reads camelCase (msg.senderId, msg.isRead); raw snake_case
      // rows made every conversation filter match nothing.
      if (!error && data) return data.map(mapDirectMessageRow);
    } catch (e) { console.error('Unhandled Supabase error:', e); }
    return [];
  });
}

export const CONVERSATION_PAGE_SIZE = 100;

/// One conversation's page, newest first. `before` is the oldest loaded
/// message's created_at, so «عرض الرسائل الأقدم» walks backwards without
/// the poll for new messages shifting the window.
export async function getConversationMessages(userId: string, otherUserId: string, before?: string): Promise<any[]> {
  if (!userId || !otherUserId || isGuestIdentity(userId) || !isSupabaseConfigured) return [];
  let query = supabase.from('direct_messages')
    .select('id, sender_id, sender_name, receiver_id, receiver_name, text, is_read, created_at')
    .or(`and(sender_id.eq.${userId},receiver_id.eq.${otherUserId}),and(sender_id.eq.${otherUserId},receiver_id.eq.${userId})`)
    .order('created_at', { ascending: false })
    .limit(CONVERSATION_PAGE_SIZE);
  if (before) query = query.lt('created_at', before);
  const { data, error } = await query;
  if (error) throw error;
  return (data || []).map(mapDirectMessageRow);
}

/// Unread counts per sender, asked on their own so a busy inbox's badge is
/// not undercounted by the newest-500 window the message list reads.
export async function getDirectMessageUnreadCounts(userId: string): Promise<Record<string, number>> {
  if (!userId || isGuestIdentity(userId) || !isSupabaseConfigured) return {};
  const rows = await fetchAllPages(1000, (offset) => supabase.from('direct_messages')
    .select('sender_id')
    .eq('receiver_id', userId)
    .eq('is_read', false)
    .order('created_at', { ascending: false })
    .range(offset, offset + 999));
  const counts: Record<string, number> = {};
  for (const row of rows as any[]) counts[row.sender_id] = (counts[row.sender_id] || 0) + 1;
  return counts;
}

export async function sendDirectMessage(
  senderId: string,
  senderName: string,
  receiverId: string,
  receiverName: string,
  text: string
): Promise<any> {
  const newMsg = {
    id: 'msg-' + Math.random().toString(36).substring(2, 11),
    sender_id: senderId,
    sender_name: senderName,
    receiver_id: receiverId,
    receiver_name: receiverName,
    text,
    is_read: false,
    created_at: new Date().toISOString()
  };

  if (!isSupabaseConfigured) {
    throw new Error('Supabase is not configured; cannot send message.');
  }
  const { data, error } = await supabase.from('direct_messages').insert({
    id: newMsg.id,
    sender_id: senderId, sender_name: senderName,
    receiver_id: receiverId, receiver_name: receiverName, text,
  }).select().single();
  if (error) {
    // This used to swallow the error and return a fabricated "sent" message,
    // so the sender's UI showed success while the receiver never got anything.
    console.error('Failed to send direct message:', error);
    throw error;
  }
  return data;
}

export async function deleteDirectMessage(messageId: string): Promise<void> {
  if (!messageId) return;
  if (!isSupabaseConfigured) {
    throw new Error('Supabase is not configured; cannot delete message.');
  }
  const { data, error } = await supabase.rpc('delete_own_direct_message', { p_message_id: messageId });
  if (error) {
    console.error('Failed to delete direct message:', error);
    throw error;
  }
  if (data !== true) {
    throw new Error('Message was not deleted. Only the sender can delete it.');
  }
}

// The unread badge is asked for from more than one place on the same page load (the realtime
// hook's idle read and the notification centre), and each used to fire its own identical count
// query. One shared read serves them; a conversation marked read drops its key so the next read
// is fresh. The badge is not first paint, so a short hold costs nothing a reader can see.
const unreadMessageCountFlights = createSingleFlight<number>({ ttlMs: 15_000, failureBackoffMs: 4_000 });

export async function getUnreadDirectMessageCount(userId: string): Promise<number> {
  if (!userId || isGuestIdentity(userId) || !isSupabaseConfigured) return 0;
  return unreadMessageCountFlights.get(userId, async () => {
    const { count } = await supabase.from('direct_messages')
      .select('id', { count: 'exact', head: true })
      .eq('receiver_id', userId)
      .eq('is_read', false);
    return count || 0;
  });
}

export function invalidateUnreadDirectMessageCount(userId?: string): void {
  if (userId) unreadMessageCountFlights.invalidate(userId);
  else unreadMessageCountFlights.invalidateAll();
}

export async function markMessagesAsRead(userId: string, contactId: string): Promise<void> {
  if (!userId || isGuestIdentity(userId) || !contactId) return;
  if (isSupabaseConfigured) {
    try {
      await supabase.from('direct_messages')
        .update({ is_read: true })
        .eq('receiver_id', userId)
        .eq('sender_id', contactId);
      invalidateUnreadDirectMessageCount(userId);
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
}

// ---------------- ALERTS & GENERAL NOTIFICATIONS (SUPABASE DIRECT) ----------------
export async function recordPushNotificationOpen(eventId: string): Promise<void> {
  if (!isSupabaseConfigured || !eventId) return;
  try {
    await supabase.rpc('record_push_notification_open', { p_event_id: eventId });
  } catch (error) {
    console.warn('Could not record push notification open:', error);
  }
}

export async function getMyClassroomsSnapshot() {
  const { data, error } = await supabase.rpc('get_my_classrooms_snapshot');
  if (error) throw error;
  return {
    classrooms: Array.isArray(data?.classrooms) ? data.classrooms : [],
    students: Array.isArray(data?.students) ? data.students : [],
  };
}

export async function sendPushEvent(payload: {
  title: string;
  body: string;
  url?: string;
  category: 'classroom' | 'community' | 'quiz' | 'system';
  classId?: string;
  postId?: string;
  senderId?: string;
  senderName?: string;
}): Promise<number> {
  if (!isSupabaseConfigured) return 0;

  // Deliver in-app notification to classroom members
  if (payload.category === 'classroom' && payload.classId) {
    void (async () => {
      try {
        await supabase.rpc('notify_classroom_members', {
          p_class_id: payload.classId,
          p_sender_id: payload.senderId || null,
          p_type: 'classroom',
          p_title: payload.title,
          p_body: payload.body,
          p_sender_name: payload.senderName || 'فصلك الدراسي',
        });
      } catch (err) {
        console.debug('Handled non-fatal classroom notification error:', err);
      }
    })();
  }

  try {
    const { data, error } = await supabase.functions.invoke('send-promotion-push', { body: { ...payload, url: payload.url || '/' } });
    if (error) {
      console.warn('Could not send push event:', error.message);
      return 0;
    }
    return Number(data?.sent || 0);
  } catch (error) {
    console.warn('Push event unavailable:', error);
    return 0;
  }
}

export async function savePushSubscription(userId: string, subscription: { endpoint?: string; keys?: { p256dh?: string; auth?: string } }): Promise<void> {
  if (!isSupabaseConfigured || !userId || !subscription.endpoint) return;
  // Prefer the owner-takeover RPC: a shared browser endpoint may still belong to another account.
  const { error: rpcError } = await supabase.rpc('save_push_subscription', {
    p_endpoint: subscription.endpoint,
    p_p256dh: subscription.keys?.p256dh || null,
    p_auth: subscription.keys?.auth || null,
    p_user_agent: typeof navigator !== 'undefined' ? navigator.userAgent.slice(0, 500) : null,
    p_origin: typeof location !== 'undefined' ? location.origin : null,
  });
  if (!rpcError) return;
  const { error } = await supabase.from('push_subscriptions').upsert({
    user_id: userId,
    endpoint: subscription.endpoint,
    p256dh: subscription.keys?.p256dh || null,
    auth: subscription.keys?.auth || null,
    user_agent: typeof navigator !== 'undefined' ? navigator.userAgent.slice(0, 500) : null,
    updated_at: new Date().toISOString(),
  }, { onConflict: 'endpoint' });
  if (error) console.warn('Could not save push subscription:', error.message);
}

/** Detach this device's push endpoint from the signed-in account (call BEFORE signing out). */
export async function removeCurrentDevicePushSubscription(): Promise<void> {
  // In-app push history is stored per device: wipe it so the next account never sees it.
  try { localStorage.removeItem('quizspace_push_notification_history'); } catch { /* ignore */ }
  try {
    if (!isSupabaseConfigured || typeof navigator === 'undefined' || !('serviceWorker' in navigator)) return;
    const registration = await Promise.race([
      navigator.serviceWorker.getRegistration(),
      new Promise<undefined>((resolve) => setTimeout(() => resolve(undefined), 1500)),
    ]);
    const sub = await registration?.pushManager?.getSubscription();
    if (!sub) return;
    await supabase.rpc('remove_push_subscription', { p_endpoint: sub.endpoint });
    await sub.unsubscribe().catch(() => false);
  } catch (error) { console.debug('Could not detach push subscription:', error); }
}

let adminCheckCache: { at: number; value: boolean } | null = null;
/** Admin-only notification types must never show for non-admin accounts. */
export async function isCurrentUserAdminForNotifications(): Promise<boolean> {
  if (adminCheckCache && Date.now() - adminCheckCache.at < 60_000) return adminCheckCache.value;
  try {
    const { data } = await supabase.rpc('current_user_is_admin');
    const value = data === true;
    adminCheckCache = { at: Date.now(), value };
    return value;
  } catch { return false; }
}
export function resetAdminNotificationCache(): void { adminCheckCache = null; }

/**
 * The catalog write RPCs check users.is_admin on the server; the store panel only offers the edit
 * dialog when this is true, so a non-admin never gets a control that cannot work.
 */
export async function isCurrentStoreAdmin(): Promise<boolean> {
  try {
    const { data, error } = await supabase.rpc('current_user_is_admin');
    if (error) return false;
    return data === true;
  } catch { return false; }
}

export interface UserNotificationPreferences {
  emailAlerts: boolean;
  rankUpdates: boolean;
  weeklyReports: boolean;
  pushEnabled: boolean;
  offerEmails?: boolean;
}

const DEFAULT_NOTIFICATION_PREFERENCES: UserNotificationPreferences = {
  emailAlerts: true,
  rankUpdates: true,
  weeklyReports: false,
  pushEnabled: true,
  offerEmails: true,
};

export async function getUserNotificationPreferences(userId: string): Promise<UserNotificationPreferences> {
  if (!isSupabaseConfigured || !userId) return DEFAULT_NOTIFICATION_PREFERENCES;

  const { data, error } = await supabase
    .from('user_notification_preferences')
    .select('email_alerts, rank_updates, weekly_reports, push_enabled, offer_emails')
    .eq('user_id', userId)
    .maybeSingle();

  if (error) {
    console.warn('Could not load notification preferences:', error.message);
    return DEFAULT_NOTIFICATION_PREFERENCES;
  }

  if (!data) return DEFAULT_NOTIFICATION_PREFERENCES;
  return {
    emailAlerts: data.email_alerts !== false,
    rankUpdates: data.rank_updates !== false,
    weeklyReports: data.weekly_reports === true,
    pushEnabled: data.push_enabled !== false,
    offerEmails: data.offer_emails !== false,
  };
}

export async function updateUserNotificationPreferences(
  userId: string,
  preferences: UserNotificationPreferences,
): Promise<void> {
  if (!isSupabaseConfigured || !userId) {
    throw new Error('Authentication is required to save notification preferences.');
  }

  const { error } = await supabase.from('user_notification_preferences').upsert({
    user_id: userId,
    email_alerts: preferences.emailAlerts,
    rank_updates: preferences.rankUpdates,
    weekly_reports: preferences.weeklyReports,
    push_enabled: preferences.pushEnabled,
    ...(preferences.offerEmails === undefined ? {} : { offer_emails: preferences.offerEmails }),
    updated_at: new Date().toISOString(),
  }, { onConflict: 'user_id' });

  if (error) {
    console.error('Could not save notification preferences:', error.message);
    // The choice is durable locally and lands in the background; a
    // later change replaces it in the queue (same dedupe key).
    enqueueOfflineEvent('notification_prefs', {
      user_id: userId,
      email_alerts: preferences.emailAlerts,
      rank_updates: preferences.rankUpdates,
      weekly_reports: preferences.weeklyReports,
      push_enabled: preferences.pushEnabled,
      ...(preferences.offerEmails === undefined ? {} : { offer_emails: preferences.offerEmails }),
      dedupe_key: `notification_prefs_${userId}`,
    });
  }
}

export const NOTIFICATIONS_PAGE_SIZE = 30;

export async function getNotifications(offset = 0): Promise<any[]> {
  if (!isSupabaseConfigured) return [];
  const { data, error } = await supabase.from('notifications').select('id, user_id, title, body, type, is_read, sender_name, link, resource_type, resource_id, created_at').order('created_at', { ascending: false }).range(offset, offset + NOTIFICATIONS_PAGE_SIZE - 1);
  if (error) {
    console.error('Error reading notification alerts:', error);
    throw error;
  }
  return data || [];
}

export async function createNotification(
  title: string,
  body: string,
  senderName?: string,
  type?: string
): Promise<any> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; cannot create notification.');
  const { data, error } = await supabase.rpc('create_notification', {
    p_user_id: null,
    p_title: title,
    p_body: body,
    p_sender_name: senderName || 'System',
    p_type: type || 'info',
  });
  if (error) {
    console.error('Error creating notification:', error);
    throw error;
  }
  return data;
}

export async function updateCompletionReview(completionId: string, rating: number, feedback = ''): Promise<void> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; review cannot be saved.');
  const { data, error } = await supabase.rpc('update_completion_review', {
    p_completion_id: completionId,
    p_rating: rating,
    p_feedback: feedback.trim(),
  });
  if (error) {
    console.error('Error updating completion review:', error.message);
    throw error;
  }
  if (data !== true) throw new Error('تعذر تأكيد حفظ تقييم الاختبار. حاول مرة أخرى.');
}

export async function createDirectMessageNotification(recipientId: string, senderName: string, preview: string): Promise<void> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; notification cannot be created.');
  const { error } = await supabase.rpc('create_direct_message_notification', {
    p_recipient_id: recipientId,
    p_sender_name: senderName,
    p_preview: preview.slice(0, 200),
  });
  if (error) {
    console.error('Error creating direct message notification:', error.message);
    throw error;
  }
}

export async function broadcastPlatformNotification(title: string, body: string): Promise<number> {
  const { data, error } = await supabase.rpc('broadcast_platform_notification', {
    p_title: title,
    p_body: body,
  });
  if (error) {
    throw new Error('Unable to send the platform notification.');
  }
  return Number(data || 0);
}

export async function recordWebVital(metricName: 'lcp' | 'fcp' | 'cls' | 'ttfb', metricValue: number, path: string, deviceClass: 'mobile' | 'tablet' | 'desktop'): Promise<void> {
  const { error } = await supabase.rpc('record_web_vital', {
    p_metric_name: metricName,
    p_metric_value: metricValue,
    p_path: path,
    p_device_class: deviceClass,
  });
  if (error) throw error;
}

export async function getPublicProfiles(): Promise<any[]> {
  if (!isSupabaseConfigured) return [];
  const { data, error } = await supabase.rpc('get_public_profiles');
  if (error) {
    console.error('Error fetching public profiles:', error);
    throw error;
  }
  return (data as any[]) || [];
}

export async function getAllProfiles(): Promise<any[]> {
  if (!isSupabaseConfigured) return [];
  const { data, error } = await supabase.rpc('admin_list_profiles');
  if (error) {
    console.error('Error fetching admin profiles:', error);
    throw error;
  }
  return data || [];
}

export async function updateUserSubscription(userId: string, isPremium: boolean, planName: string, planId?: string, isLifetime?: boolean, isFounder?: boolean, renewalDate?: string): Promise<any> {
  if (!isSupabaseConfigured) {
    return { error: new Error('Supabase is not configured; cannot update subscription.') };
  }
  const { data, error } = await supabase.rpc('admin_update_user_subscription', {
    p_user_id: userId,
    p_is_premium: isPremium,
    p_plan_name: planName,
    p_plan_id: planId || null,
    p_is_lifetime: Boolean(isLifetime),
    p_is_founder: Boolean(isFounder),
    p_renewal_date: renewalDate || null,
  });
  if (error) console.error('Error updating user subscription:', error);
  return { data, error };
}

export async function updateAdminUserSuspension(userId: string, isSuspended: boolean): Promise<void> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; cannot update account status.');
  // The protect trigger silently freezes another admin's row; say so plainly
  // instead of reporting a suspension that never happened.
  const { data: target } = await supabase.from('users').select('is_admin').eq('uid', userId).maybeSingle();
  if (target?.is_admin) throw new Error('لا يمكن إيقاف حساب مشرف من هنا');
  const { error } = await supabase
    .from('users')
    .update({ is_suspended: isSuspended, updated_at: new Date().toISOString() })
    .eq('uid', userId);
  if (error) throw error;
}

export async function saveAdminSubscriptionPlan(plan: SubscriptionPlan): Promise<SubscriptionPlan> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; cannot save subscription plans.');
  const { data, error } = await supabase
    .from('subscription_plans')
    .upsert({
      id: plan.id,
      name: plan.name,
      name_ar: plan.nameAr || null,
      price: plan.price,
      currency: plan.currency || 'EGP',
      duration_months: plan.durationMonths,
      features: plan.features,
      badge_style: plan.badgeStyle,
      badge_color: plan.badgeColor,
      priority_level: plan.priorityLevel,
      is_lifetime: Boolean(plan.isLifetime),
      is_active: plan.isActive !== false,
    }, { onConflict: 'id' })
    .select('id, name, name_ar, price, currency, duration_months, features, badge_style, badge_color, priority_level, is_lifetime, is_active')
    .single();
  if (error) throw error;
  subscriptionPlansFlights.invalidateAll();
  return data as unknown as SubscriptionPlan;
}

export async function deleteAdminSubscriptionPlan(planId: string): Promise<void> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; cannot delete subscription plans.');
  const { error } = await supabase.from('subscription_plans').delete().eq('id', planId);
  if (error) throw error;
  subscriptionPlansFlights.invalidateAll();
}

// ---------------- SUBSCRIPTION PLANS (SUPABASE DIRECT) ----------------

export async function getSubscriptionPlans(): Promise<SubscriptionPlan[]> {
  if (!isSupabaseConfigured) return [];
  return subscriptionPlansFlights.get('subscription-plans:all', async () => {
    try {
      const data = await fetchAllPages(50, (offset) => supabase.from('subscription_plans').select('id, name, name_ar, price, currency, duration_months, features, badge_style, badge_color, priority_level, is_lifetime, is_active').order('priority_level', { ascending: true }).range(offset, offset + 49));
      return data.map((row: any) => ({
        id: row.id,
        name: row.name,
        nameAr: row.name_ar,
        price: Number(row.price || 0),
        currency: row.currency || 'EGP',
        durationMonths: Number(row.duration_months || 1),
        features: Array.isArray(row.features) ? row.features : [],
        badgeStyle: row.badge_style || 'pro',
        badgeColor: row.badge_color || '#3b82f6',
        priorityLevel: Number(row.priority_level || 0),
        isLifetime: Boolean(row.is_lifetime),
        isActive: row.is_active !== false,
      })) as SubscriptionPlan[];
    } catch (e) { console.error('Unhandled Supabase error:', e); }
    return [];
  });
}

export async function getActiveSubscriptionPlans(): Promise<SubscriptionPlan[]> {
  if (!isSupabaseConfigured) return [];
  return subscriptionPlansFlights.get('subscription-plans:active', async () => {
    try {
      const data = await fetchAllPages(50, (offset) => supabase.from('subscription_plans').select('id, name, name_ar, price, currency, duration_months, features, badge_style, badge_color, priority_level, is_lifetime, is_active').eq('is_active', true).order('priority_level', { ascending: true }).range(offset, offset + 49));
      return data as unknown as SubscriptionPlan[];
    } catch (e) { console.error('Unhandled Supabase error:', e); }
    return [];
  });
}

// ---------------- ACCOUNT CATEGORIES (SUPABASE DIRECT) ----------------

export async function getAccountCategories(): Promise<AccountCategory[]> {
  if (isSupabaseConfigured) {
    try {
      const data = await fetchAllPages(100, (offset) => supabase.from('account_categories').select('id, name, name_ar, description, description_ar, icon, color, min_quizzes, min_score, is_hidden, sort_order').order('sort_order', { ascending: true }).range(offset, offset + 99));
      return data as AccountCategory[];
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
  return [];
}

// ---------------- COUPON USAGES (SUPABASE DIRECT) ----------------

export async function getCouponUsageByUser(couponId: string, userId: string): Promise<CouponUsage | null> {
  if (isSupabaseConfigured) {
    try {
      const { data, error } = await supabase.from('coupon_usages').select('*').eq('coupon_id', couponId).eq('user_id', userId).maybeSingle();
      if (!error && data) return data as CouponUsage;
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
  return null;
}

export async function redeemCouponForUser(
  couponId: string,
  userId: string,
  planId: string,
  orderId: string,
): Promise<string> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured');
  const { data: authData, error: authError } = await supabase.auth.getUser();
  if (authError || !authData.user?.id || authData.user.id !== userId) {
    throw authError || new Error('Coupon redemption requires the signed-in account.');
  }
  const { data, error } = await supabase.rpc('redeem_coupon_for_user_v2', {
    p_coupon_id: couponId,
    p_user_id: userId,
    p_plan_id: planId,
    p_order_id: orderId,
  });
  if (error) {
    console.error('Error redeeming coupon atomically:', error);
    throw error;
  }
  if (!data) throw new Error('Coupon redemption was not persisted');
  invalidateProfileStats();
  return String(data);
}

export interface PlatformSettings {
  maintenanceMode: boolean;
  allowRegistrations: boolean;
  updatedAt?: string;
  updatedBy?: string | null;
}

export const TRIAL_OFFER_DURATIONS = [7, 14, 30] as const;
export type TrialOfferDuration = typeof TRIAL_OFFER_DURATIONS[number];

export function getTrialOfferDurationFromMarker(
  paymentScreenshot?: string | null,
): TrialOfferDuration | null {
  const match = paymentScreenshot?.trim().match(/^TRIAL_OFFER_(\d+)_DAYS$/);
  const durationDays = Number(match?.[1]);
  return TRIAL_OFFER_DURATIONS.includes(durationDays as TrialOfferDuration)
    ? (durationDays as TrialOfferDuration)
    : null;
}

export function isTrialSubscription(
  planName?: string | null,
  planId?: string | null,
): boolean {
  const normalizedPlan = `${planName || ''} ${planId || ''}`.toLowerCase();
  return normalizedPlan.includes('تجريب') || normalizedPlan.includes('trial');
}

export function getTrialRenewalDate(
  durationDays: TrialOfferDuration,
  from = Date.now(),
): string {
  return new Date(from + durationDays * 24 * 60 * 60 * 1000).toISOString();
}

export interface TrialOffer {
  durationDays: TrialOfferDuration;
  isActive: boolean;
  updatedAt?: string;
  updatedBy?: string | null;
}

function normalizeTrialOffer(row: any): TrialOffer | null {
  const durationDays = Number(row?.duration_days ?? row?.durationDays);
  if (!TRIAL_OFFER_DURATIONS.includes(durationDays as TrialOfferDuration)) return null;

  return {
    durationDays: durationDays as TrialOfferDuration,
    isActive: row?.is_active === true || row?.isActive === true,
    updatedAt: row?.updated_at || row?.updatedAt || undefined,
    updatedBy: row?.updated_by || row?.updatedBy || null,
  };
}

export async function getTrialOffers(): Promise<TrialOffer[]> {
  if (!isSupabaseConfigured) return [];
  // trial_offers is readable by signed-in users only; a guest visit to the pricing page used to
  // log "permission denied for table trial_offers" and surface a load error.
  const { data: authData } = await supabase.auth.getUser();
  if (!authData?.user) return [];

  const { data, error } = await supabase
    .from('trial_offers')
    .select('duration_days, is_active, updated_at, updated_by')
    .order('duration_days', { ascending: true });

  if (error) {
    console.error('Error fetching trial offers:', error.message);
    throw new Error('Unable to load trial offers.');
  }

  return (data || [])
    .map(normalizeTrialOffer)
    .filter((offer): offer is TrialOffer => offer !== null);
}

export async function updateTrialOfferState(
  durationDays: TrialOfferDuration,
  isActive: boolean,
): Promise<TrialOffer> {
  if (!TRIAL_OFFER_DURATIONS.includes(durationDays)) {
    throw new Error('Unsupported trial duration.');
  }
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured');

  const { data, error } = await supabase.rpc('set_trial_offer_state', {
    p_duration_days: durationDays,
    p_is_active: isActive,
  });

  if (error) {
    console.error('Error updating trial offer:', error.message);
    throw new Error('Unable to update trial offer.');
  }

  const offer = normalizeTrialOffer(Array.isArray(data) ? data[0] : data);
  if (!offer) throw new Error('Trial offer was not persisted.');
  return offer;
}

export async function getPlatformSettings(): Promise<PlatformSettings> {
  const defaults: PlatformSettings = { maintenanceMode: false, allowRegistrations: true };
  if (!isSupabaseConfigured) return defaults;

  const { data, error } = await supabase
    .from('platform_settings')
    .select('maintenance_mode, allow_registrations, updated_at, updated_by')
    .eq('singleton', true)
    .maybeSingle();

  if (error || !data) {
    if (error) console.error('Error fetching platform settings:', error.message);
    return defaults;
  }

  return {
    maintenanceMode: data.maintenance_mode === true,
    allowRegistrations: data.allow_registrations !== false,
    updatedAt: data.updated_at || undefined,
    updatedBy: data.updated_by || null,
  };
}

export async function updatePlatformSettings(
  maintenanceMode: boolean,
  allowRegistrations: boolean,
): Promise<PlatformSettings> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured');

  const { data, error } = await supabase.rpc('update_platform_settings', {
    p_maintenance_mode: maintenanceMode,
    p_allow_registrations: allowRegistrations,
  });

  if (error) {
    console.error('Error updating platform settings:', error.message);
    throw new Error('Unable to save platform settings.');
  }

  const row = Array.isArray(data) ? data[0] : data;
  if (!row) throw new Error('Platform settings were not persisted.');

  return {
    maintenanceMode: row.maintenance_mode === true,
    allowRegistrations: row.allow_registrations !== false,
    updatedAt: row.updated_at || undefined,
    updatedBy: row.updated_by || null,
  };
}

export async function getAiPerformanceLogs(): Promise<any[]> {
  if (!isSupabaseConfigured) throw new Error('قاعدة البيانات غير متاحة حالياً.');
  const { data, error } = await supabase.rpc('get_ai_performance_logs');
  if (error) {
    console.error('Error fetching AI logs:', error.message);
    throw new Error('تعذر تحميل سجلات مراقبة الذكاء الاصطناعي.');
  }
  return Array.isArray(data) ? data : [];
}

// ---------------- SEASONS (SUPABASE DIRECT) ----------------

export async function getActiveSeason(): Promise<Season | null> {
  if (isSupabaseConfigured) {
    try {
      const { data, error } = await supabase.rpc('get_active_season');
      if (!error && data && data.length > 0) return data[0] as Season;
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
  return null;
}

export async function getSeasons(includeArchived: boolean = false): Promise<Season[]> {
  if (isSupabaseConfigured) {
    try {
      const data = await fetchAllPages(50, (offset) => {
        let query = supabase.from('seasons').select('id, name, name_ar, description, description_ar, start_date, end_date, is_active, is_archived, prize_description, prize_image_url, max_participants, rules_text, rules_text_ar, created_at, updated_at').order('created_at', { ascending: false });
        if (!includeArchived) query = query.or('is_archived.is.false,is_archived.is.null');
        return query.range(offset, offset + 49);
      });
      return data as unknown as Season[];
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
  return [];
}

export async function getSeasonById(seasonId: string): Promise<Season | null> {
  if (!seasonId) return null;
  if (isSupabaseConfigured) {
    try {
      const { data, error } = await supabase.from('seasons').select('id, name, name_ar, description, description_ar, start_date, end_date, is_active, is_archived, prize_description, prize_image_url, max_participants, rules_text, rules_text_ar, created_at, updated_at').eq('id', seasonId).single();
      if (!error && data) return data as unknown as Season;
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
  return null;
}

export async function createSeason(season: Season): Promise<Season | null> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; cannot create season.');
  const { data, error } = await supabase.from('seasons').insert(season as any).select().single();
  if (error) {
    console.error('Error creating season:', error);
    throw error;
  }
  return data as Season;
}

export async function updateSeason(seasonId: string, updates: Partial<Season>): Promise<void> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; cannot update season.');
  const { error } = await supabase.from('seasons').update(updates as any).eq('id', seasonId);
  if (error) {
    console.error('Error updating season:', error.message);
    throw error;
  }
}

export async function deleteSeason(seasonId: string): Promise<void> {
  if (!isSupabaseConfigured) throw new Error('Supabase is not configured; cannot delete season.');
  const { error } = await supabase.from('seasons').delete().eq('id', seasonId);
  if (error) {
    console.error('Error deleting season:', error.message);
    throw error;
  }
}

// ---------------- SEASON MEMBERS (SUPABASE DIRECT) ----------------

export async function enrollInSeason(seasonId: string, userId: string): Promise<string | null> {
  if (isSupabaseConfigured) {
    try {
      const { data, error } = await supabase.rpc('enroll_in_season', {
        p_season_id: seasonId,
        p_user_id: userId,
      });
      if (!error && data) return data;
    } catch (e) {
      console.warn('Error enrolling in season:', e);
    }
  }
  return null;
}

export async function getSeasonMembers(seasonId: string, limit: number = 50): Promise<SeasonMember[]> {
  if (isSupabaseConfigured) {
    try {
      const { data, error } = await supabase.rpc('get_season_leaderboard', {
        p_season_id: seasonId,
        p_limit: limit,
      });
      if (!error && data) return data as SeasonMember[];
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
  return [];
}

export async function getMySeasonMemberships(userId: string): Promise<(SeasonMember & { season: Season })[]> {
  if (!userId) return [];
  if (isSupabaseConfigured) {
    try {
      const { data, error } = await supabase
        .from('season_members')
        .select('*, seasons(*)')
        .eq('user_id', userId)
        .order('joined_at', { ascending: false });
      if (!error && data) return data as any[];
    } catch (e) { console.error('Unhandled Supabase error:', e); }
  }
  return [];
}

export async function updateSeasonMemberScore(seasonId: string, userId: string, quizScore: number): Promise<void> {
  if (isSupabaseConfigured) {
    try {
      const { error } = await supabase.rpc('update_season_member_score', {
        p_season_id: seasonId,
        p_user_id: userId,
        p_score_delta: quizScore,
      });
      if (error) console.error('Error updating season member score:', error.message);
    } catch (e) {
      console.warn('Error updating season member score:', e);
    }
  }
}


// ---------------- CLASSROOM LESSON VIDEOS ----------------

export interface LessonVideo {
  id: string;
  classId: string;
  creatorId: string;
  creatorName: string;
  title: string;
  description: string | null;
  videoUrl: string;
  videoType: 'youtube' | 'live';
  isLive: boolean;
  isPinned: boolean;
  viewCount: number;
  createdAt: string;
}

export type ClassroomAttendanceStatus = 'present' | 'late' | 'absent' | 'excused';

export interface ClassroomAttendanceRecord {
  id: string;
  classId: string;
  studentId: string;
  attendanceDate: string;
  status: ClassroomAttendanceStatus;
  markedBy: string;
  markedAt: string;
  note: string | null;
  createdAt: string;
  updatedAt: string;
}

export const LESSON_VIDEOS_PAGE_SIZE = 200;

export async function getLessonVideos(classId: string, offset = 0): Promise<LessonVideo[]> {
  if (!isSupabaseConfigured) return [];
  try {
    const { data, error } = await supabase
      .from('classroom_lesson_videos')
      .select('id, class_id, creator_id, creator_name, title, description, video_url, video_type, is_live, is_pinned, view_count, created_at')
      .eq('class_id', classId)
      .order('created_at', { ascending: false })
      .range(offset, offset + LESSON_VIDEOS_PAGE_SIZE - 1);
    if (error) {
      console.error('Error getting lesson videos:', error.message);
      return [];
    }
    return (data || []).map(v => ({
      id: v.id,
      classId: v.class_id,
      creatorId: v.creator_id,
      creatorName: v.creator_name,
      title: v.title,
      description: v.description,
      videoUrl: v.video_url,
      videoType: v.video_type || 'youtube',
      isLive: v.is_live || false,
      isPinned: v.is_pinned || false,
      viewCount: v.view_count || 0,
      createdAt: v.created_at,
    }));
  } catch (e) {
    console.error('Error getting lesson videos:', e);
    return [];
  }
}

export async function addLessonVideo(params: {
  classId: string;
  creatorId: string;
  creatorName: string;
  title: string;
  description?: string;
  videoUrl: string;
  videoType?: 'youtube' | 'live';
  isLive?: boolean;
}): Promise<LessonVideo> {
  if (!isSupabaseConfigured) {
    throw new Error('Lesson storage is unavailable.');
  }
  const videoId = `lv-${Date.now()}-${Math.random().toString(36).substring(2, 8)}`;
  try {
    const { data, error } = await supabase
      .from('classroom_lesson_videos')
      .insert([{
        id: videoId,
        class_id: params.classId,
        creator_id: params.creatorId,
        creator_name: params.creatorName,
        title: params.title,
        description: params.description || null,
        video_url: params.videoUrl,
        video_type: params.videoType || 'youtube',
        is_live: params.isLive || false,
      }])
      .select()
      .single();
    if (error) {
      console.error('Error adding lesson video:', error.message, error.details, error.hint);
      throw new Error(error.message || 'Unable to save the lesson.');
    }
    if (!data) {
      throw new Error('Lesson storage did not return a saved record.');
    }
    return {
      id: data.id,
      classId: data.class_id,
      creatorId: data.creator_id,
      creatorName: data.creator_name,
      title: data.title,
      description: data.description,
      videoUrl: data.video_url,
      videoType: data.video_type || 'youtube',
      isLive: data.is_live || false,
      isPinned: data.is_pinned || false,
      viewCount: data.view_count || 0,
      createdAt: data.created_at,
    };
  } catch (e: any) {
    console.error('Error adding lesson video:', e);
    throw e instanceof Error ? e : new Error('Unable to save the lesson.');
  }
}

export async function deleteLessonVideo(videoId: string, classId: string): Promise<void> {
  if (!isSupabaseConfigured) {
    throw new Error('Lesson storage is unavailable.');
  }
  try {
    const { data, error } = await supabase
      .from('classroom_lesson_videos')
      .delete()
      .eq('id', videoId)
      .eq('class_id', classId)
      .select('id');
    if (error) {
      console.error('Error deleting lesson video:', error.message);
      throw new Error(error.message || 'Unable to delete the lesson.');
    }
    if (!data || data.length !== 1) {
      throw new Error('Lesson was not found or cannot be deleted.');
    }
  } catch (e) {
    console.error('Error deleting lesson video:', e);
    throw e instanceof Error ? e : new Error('Unable to delete the lesson.');
  }
}

function normalizeAttendanceDate(value: string): string {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) {
    throw new Error('Attendance date must use YYYY-MM-DD.');
  }
  return value;
}

function mapClassroomAttendanceRecord(row: any): ClassroomAttendanceRecord {
  return {
    id: String(row.id),
    classId: String(row.class_id),
    studentId: String(row.student_id),
    attendanceDate: String(row.attendance_date),
    status: row.status as ClassroomAttendanceStatus,
    markedBy: String(row.marked_by),
    markedAt: String(row.marked_at),
    note: row.note ?? null,
    createdAt: String(row.created_at),
    updatedAt: String(row.updated_at),
  };
}

export async function getClassroomAttendanceRecords(
  classId: string,
  attendanceDate: string,
): Promise<ClassroomAttendanceRecord[]> {
  if (!isSupabaseConfigured) {
    throw new Error('Attendance storage is unavailable.');
  }

  const normalizedClassId = classId.trim();
  if (!normalizedClassId) {
    throw new Error('Classroom ID is required.');
  }

  const normalizedDate = normalizeAttendanceDate(attendanceDate);
  const { data, error } = await supabase
    .from('classroom_attendance_records')
    .select('id, class_id, student_id, attendance_date, status, marked_by, marked_at, note, created_at, updated_at')
    .eq('class_id', normalizedClassId)
    .eq('attendance_date', normalizedDate)
    .order('student_id', { ascending: true });

  if (error) {
    console.error('Error loading classroom attendance:', error.message);
    throw new Error('Unable to load attendance records.');
  }

  return (data || []).map(mapClassroomAttendanceRecord);
}

export async function markClassroomAttendance(params: {
  classId: string;
  studentId: string;
  attendanceDate: string;
  status: ClassroomAttendanceStatus;
  note?: string;
}): Promise<ClassroomAttendanceRecord> {
  if (!isSupabaseConfigured) {
    throw new Error('Attendance storage is unavailable.');
  }

  const classId = params.classId.trim();
  const studentId = params.studentId.trim();
  const attendanceDate = normalizeAttendanceDate(params.attendanceDate);
  const note = params.note?.trim() || null;
  if (!classId || !studentId) {
    throw new Error('Classroom ID and student ID are required.');
  }
  if (!['present', 'late', 'absent', 'excused'].includes(params.status)) {
    throw new Error('Attendance status is invalid.');
  }
  if (note && note.length > 280) {
    throw new Error('Attendance note is too long.');
  }

  const { data, error } = await supabase.rpc('mark_classroom_attendance', {
    p_class_id: classId,
    p_student_id: studentId,
    p_attendance_date: attendanceDate,
    p_status: params.status,
    p_note: note,
  });

  if (error) {
    console.error('Error saving classroom attendance:', error.message);
    throw new Error('Unable to save attendance.');
  }

  const record = Array.isArray(data) ? data[0] : data;
  if (!record) {
    throw new Error('Attendance storage did not return a saved record.');
  }

  return mapClassroomAttendanceRecord(record);
}

export async function incrementLessonVideoViews(videoId: string): Promise<void> {
  if (!isSupabaseConfigured) return;
  try {
    const { error } = await supabase.rpc('increment_lesson_video_views', {
      p_video_id: videoId,
    });
    if (error) console.error('Error incrementing video views:', error.message);
  } catch (e) {
    console.error('Error incrementing video views:', e);
  }
}

// Extract YouTube video ID from URL
export function extractYouTubeId(url: string): string {
  if (!url) return '';
  const cleanUrl = url.trim();
  // Match standard, embed, shorts, youtu.be, and live stream URL patterns
  const match = cleanUrl.match(/(?:youtube\.com\/(?:watch\?v=|embed\/|shorts\/|live\/)|youtu\.be\/)([a-zA-Z0-9_-]{11})/);
  if (match) return match[1];
  // Fallback: if user pasted just an 11-character YouTube video ID directly
  if (/^[a-zA-Z0-9_-]{11}$/.test(cleanUrl)) {
    return cleanUrl;
  }
  return '';
}

// ===== Motivation Hub Functions =====
// Free limited engagement features (lucky spin, mystery box, brain challenge, etc.)

// Some revisions of the get_motivation_status RPC raise SQLSTATE 22023
// ("time zone ... not recognized") from inside the function body, which turns
// every motivation hub load into a 400. The claim/streak RPCs still enforce all
// real limits server-side, so a neutral locally-computed status only keeps the
// UI usable — it never grants anything the server would refuse.
let motivationStatusFallbackWarned = false;

function buildLocalMotivationStatusFallback() {
  const hour = new Date().getHours();
  return {
    streak: null,
    lucky_spin: false,
    mystery_box: true,
    brain_challenge: { attempts_today: 0, correct: 0 },
    referrals_used: 0,
    happy_hour: {
      is_happy_hour: hour >= 18 && hour < 20,
      multiplier: 2.0,
      start_hour: 18,
      end_hour: 20,
    },
  };
}

export async function getMotivationStatus() {
  const user = supabase.auth.getUser();
  const { data: { user: authUser } } = await user;
  if (!authUser) throw new Error('Not authenticated');

  const { data, error } = await supabase.rpc('get_motivation_status');
  if (!error) return data;

  const code = (error as any)?.code;
  const message = String((error as any)?.message || '');
  const isTimezoneError = code === '22023' || /time zone/i.test(message);
  if (isTimezoneError) {
    // Retry once with an explicit safe zone in case the deployed revision
    // accepts a zone argument; a missing overload (PGRST202) is ignored below.
    const retry = await supabase.rpc('get_motivation_status', { p_timezone: 'UTC' });
    if (!retry.error) return retry.data;
  }

  if (!motivationStatusFallbackWarned) {
    motivationStatusFallbackWarned = true;
    console.warn('get_motivation_status unavailable; using local fallback status.', code || message);
  }
  return buildLocalMotivationStatusFallback();
}

export async function claimLuckySpin() {
  const { data, error } = await supabase.rpc('claim_lucky_spin');
  if (error) return { success: false, message: error.message };
  return data;
}

export async function claimMysteryBox() {
  const { data, error } = await supabase.rpc('claim_mystery_box');
  if (error) return { success: false, message: error.message };
  invalidateProfileStats();
  return data;
}

export async function submitBrainChallenge(answer: string) {
  const { data, error } = await supabase.rpc('submit_brain_challenge', { p_answer: answer });
  if (error) return { success: false, message: error.message };
  if (typeof window !== 'undefined' && data?.success && Number(data?.points || 0) > 0) {
    invalidateProfileStats();
    window.dispatchEvent(new CustomEvent('quizspace-rewards-updated'));
  }
  return data;
}

export async function updateDailyStreak() {
  const { data, error } = await supabase.rpc('update_daily_streak');
  if (error) return { success: false, message: error.message };
  return data;
}

export async function getLearningStreakStatus() {
  const { data, error } = await supabase.rpc('get_learning_streak_status');
  if (error) throw error;
  const status = data || {};
  return {
    currentStreak: Number(status.current_streak || 0),
    longestStreak: Number(status.longest_streak || 0),
    protectionDays: Math.max(0, Math.min(2, Number(status.protection_days || 0))),
    checkedInToday: Boolean(status.checked_in_today),
    lastLoginDate: status.last_login_date ? String(status.last_login_date) : undefined,
    lastProtectionEarnedAt: status.last_protection_earned_at ? String(status.last_protection_earned_at) : undefined,
    lastProtectionUsedFor: status.last_protection_used_for ? String(status.last_protection_used_for) : undefined,
  };
}

export async function getLearningClassChallenges(classId: string) {
  const { data, error } = await supabase.rpc('get_learning_class_challenges', { p_class_id: classId });
  if (error) throw error;
  const payload = data || {};
  return (Array.isArray(payload.challenges) ? payload.challenges : []).map((challenge: any) => ({
    id: String(challenge.id), title: String(challenge.title || ''), description: String(challenge.description || ''),
    targetCount: Number(challenge.target_count || 0), currentCount: Number(challenge.current_count || 0),
    endsAt: String(challenge.ends_at || ''), completedAt: challenge.completed_at ? String(challenge.completed_at) : undefined,
    rewardPoints: Number(challenge.reward_points || 0), myContributions: Number(challenge.my_contributions || 0), claimed: Boolean(challenge.claimed),
  }));
}

export async function createLearningClassChallenge(classId: string, title: string, description: string, targetCount: number, endsAt: string) {
  const { data, error } = await supabase.rpc('create_learning_class_challenge', {
    p_class_id: classId, p_title: title, p_description: description, p_target_count: targetCount, p_ends_at: endsAt,
  });
  if (error) return { success: false, message: error.message };
  return data;
}

export async function claimLearningClassChallenge(challengeId: string) {
  const { data, error } = await supabase.rpc('claim_learning_class_challenge', { p_challenge_id: challengeId });
  if (error) return { claimed: false, message: error.message };
  if (typeof window !== 'undefined' && data?.claimed) {
    invalidateProfileStats();
    window.dispatchEvent(new CustomEvent('quizspace-rewards-updated'));
  }
  return data;
}

export async function getActiveLearningSeason() {
  const { data, error } = await supabase.rpc('get_active_learning_season');
  if (error) throw error;
  return normalizeLearningSeasonPayload(data);
}

export async function claimLearningSeasonReward(seasonId: string, choiceKey: string) {
  const { data, error } = await supabase.rpc('claim_learning_season_reward', { p_season_id: seasonId, p_choice_key: choiceKey });
  if (error) return { claimed: false, message: error.message };
  if (typeof window !== 'undefined' && data?.claimed) {
    invalidateProfileStats();
    window.dispatchEvent(new CustomEvent('quizspace-rewards-updated'));
  }
  return data;
}

export async function createPrivateKnowledgeDuel() {
  const { data, error } = await supabase.rpc('create_private_knowledge_duel');
  if (error) return { message: error.message };
  return { duelId: data?.duel_id ? String(data.duel_id) : '', inviteCode: data?.invite_code ? String(data.invite_code) : '' };
}

export async function joinPrivateKnowledgeDuel(inviteCode: string) {
  const { data, error } = await supabase.rpc('join_private_knowledge_duel', { p_invite_code: inviteCode });
  if (error) return { message: error.message };
  return { duelId: data?.duel_id ? String(data.duel_id) : '' };
}

export async function getPrivateKnowledgeDuelState(duelId: string) {
  const { data, error } = await supabase.rpc('get_private_knowledge_duel_state', { p_duel_id: duelId });
  if (error) throw error;
  return normalizeKnowledgeDuelPayload(data);
}

export async function submitPrivateKnowledgeDuelAnswer(duelId: string, sequence: number, answer: string) {
  const { data, error } = await supabase.rpc('submit_private_knowledge_duel_answer', { p_duel_id: duelId, p_sequence: sequence, p_answer: answer });
  if (error) return { accepted: false, message: error.message };
  return data;
}

export async function getSmartReviewCards() {
  const { data, error } = await supabase.rpc('get_smart_review_cards');
  if (error) throw error;
  return normalizeSmartReviewPayload(data);
}

export async function getPersonalLearningImprovement() {
  const { data, error } = await supabase.rpc('get_personal_learning_improvement');
  if (error) throw error;
  return normalizePersonalLearningImprovement(data);
}

const motivationUsageTabs: MotivationUsageTab[] = ['motivation', 'motivation-lucky', 'motivation-brain', 'motivation-review', 'motivation-season', 'motivation-duel', 'motivation-store'];

export async function recordMotivationUsageEvent(tab: MotivationUsageTab, eventType: 'view' | 'engaged' = 'view'): Promise<void> {
  if (!motivationUsageTabs.includes(tab)) return;
  const { error } = await supabase.rpc('record_motivation_usage_event', { p_tab: tab, p_event_type: eventType });
  if (error) throw error;
}

export async function claimDailyEngagementReward(activity: 'notifications_opened' | 'daily_notification_action') {
  const { data, error } = await supabase.rpc('claim_daily_engagement_reward', { p_activity: activity });
  if (error) return { points_awarded: 0, message: error.message };
  if (typeof window !== 'undefined' && Number(data?.points_awarded || 0) > 0) {
    invalidateProfileStats();
    window.dispatchEvent(new CustomEvent('quizspace-rewards-updated'));
  }
  return data || { points_awarded: 0 };
}

export async function getMotivationUsageSummary(days = 30): Promise<MotivationUsageSummary> {
  const safeDays = Math.max(7, Math.min(90, Math.round(days)));
  const { data, error } = await supabase.rpc('get_motivation_usage_summary', { p_days: safeDays });
  if (error) throw error;
  return normalizeMotivationUsageSummary(data);
}

// Referrals: the invited member attaches whoever invited them, by @handle or uid.
// The old add_referral(p_referred_user_id) never existed in the database - the
// server contract is attach_referral, which takes the actor from the session and
// pays both sides 50 points through the rewards ledger (once ever, never
// yourself, 5 credited attaches per referrer per month). The app calls the same
// function through attach_referral_for.
export async function attachReferral(referrerCodeOrId: string) {
  const { data, error } = await supabase.rpc('attach_referral', { p_referrer: referrerCodeOrId });
  if (error) return { success: false, message: error.message };
  return data;
}

export async function updateWeeklyAchievement(type: string, increment = 1) {
  const { data, error } = await supabase.rpc('update_weekly_achievement', {
    p_achievement_type: type,
    p_count_increment: increment
  });
  if (error) return { success: false, message: error.message };
  return data;
}

export async function getDailyBrainChallenge() {
  const { data, error } = await supabase.rpc('get_daily_brain_challenge');
  if (error) return { success: false, message: error.message };
  return data;
}

export async function getRewardStoreItems() {
  // Store, profile and customization screens all ask for the same catalogue;
  // one shared read held for 30s serves them (admin edits invalidate it).
  return rewardStoreFlights.get('reward-store-items:active', async () => {
    return fetchAllPages(250, (offset) => supabase.from('reward_store_items').select('id, item_type, name, name_ar, description, description_ar, price_points, price_coins, price_egp, reward_points, css_class, min_plan, sort_order, image_url, is_featured, subscriber_free, is_active').eq('is_active', true).order('sort_order', { ascending: true }).range(offset, offset + 249));
  });
}

export async function getAdminRewardStoreItems() {
  const data = await fetchAllPages(250, (offset) => supabase.from('reward_store_items').select('id, item_type, name, name_ar, description, description_ar, price_points, price_coins, price_egp, reward_points, css_class, min_plan, sort_order, image_url, is_featured, subscriber_free, is_active').order('sort_order', { ascending: true }).range(offset, offset + 249));
  return data || [];
}

export interface AdminRewardFrameInput {
  id: string;
  name: string;
  nameAr: string;
  description?: string;
  descriptionAr?: string;
  pricePoints: number;
  priceCoins?: number;
  priceEgp?: number;
  imageUrl: string;
  cssClass?: string;
  minPlan: 'free' | 'silver' | 'gold' | 'diamond';
  sortOrder: number;
  isFeatured?: boolean;
  isActive?: boolean;
}

export async function adminSaveRewardFrame(frame: AdminRewardFrameInput) {
  const { data, error } = await supabase.rpc('admin_upsert_reward_store_item', {
    p_id: frame.id,
    p_name: frame.name,
    p_name_ar: frame.nameAr,
    p_description: frame.description || '',
    p_description_ar: frame.descriptionAr || '',
    p_price_points: frame.pricePoints,
    p_price_coins: frame.priceCoins || 0,
    p_price_egp: frame.priceEgp || 0,
    p_image_url: frame.imageUrl,
    p_css_class: frame.cssClass || null,
    p_min_plan: frame.minPlan,
    p_sort_order: frame.sortOrder,
    p_is_featured: Boolean(frame.isFeatured),
    p_is_active: Boolean(frame.isActive),
  });
  if (error) return { success: false, message: error.message };
  rewardStoreFlights.invalidateAll();
  return data;
}

export async function adminSetRewardFrameVisibility(itemId: string, isActive: boolean) {
  const { data, error } = await supabase.rpc('admin_set_reward_store_item_visibility', {
    p_item_id: itemId,
    p_is_active: isActive,
  });
  if (error) return { success: false, message: error.message };
  rewardStoreFlights.invalidateAll();
  return data;
}

export async function getRewardInventory(userId: string) {
  const { data, error } = await supabase.from('reward_inventory').select('item_id, quantity, source, is_active, purchased_at').eq('user_id', userId).eq('is_active', true);
  if (error) throw error;
  return data || [];
}

/**
 * Where the member parked their photo inside the active frame. The row is the source of truth so
 * every viewer sees the same placement; the frame keeps a local copy too, so a drag does not wait
 * on the round trip.
 */
export async function saveFramePhotoPan(
  userId: string,
  pan: { x: number; y: number } | null,
): Promise<{ success: boolean; message?: string }> {
  if (!userId) return { success: false, message: 'A user is required to save the photo placement.' };
  if (!isSupabaseConfigured) return { success: false, message: 'Supabase is not configured.' };
  const { error } = await supabase
    .from('users')
    .update({ frame_photo_pan: pan, updated_at: new Date().toISOString() })
    .eq('uid', userId);
  if (error) return { success: false, message: error.message };
  clearProfileStatsCache(userId);
  return { success: true };
}

export async function activateRewardFrame(itemId: string) {
  const { data, error } = await supabase.rpc('activate_reward_frame', { p_item_id: itemId });
  if (error) return { success: false, message: error.message };
  if (typeof window !== 'undefined') {
    window.dispatchEvent(new CustomEvent('quizspace-rewards-updated'));
  }
  return data;
}

export async function deactivateRewardFrame() {
  const { data, error } = await supabase.rpc('deactivate_reward_frame');
  if (error) return { success: false, message: error.message };
  if (typeof window !== 'undefined') {
    window.dispatchEvent(new CustomEvent('quizspace-rewards-updated'));
  }
  return data;
}

export async function activateRewardQuizFrame(itemId: string) {
  const { data, error } = await supabase.rpc('activate_reward_quiz_frame', { p_item_id: itemId });
  if (error) return { success: false, message: error.message };
  if (typeof window !== 'undefined') {
    window.dispatchEvent(new CustomEvent('quizspace-quiz-frame-updated'));
  }
  return data;
}

export async function deactivateRewardQuizFrame() {
  const { data, error } = await supabase.rpc('deactivate_reward_quiz_frame');
  if (error) return { success: false, message: error.message };
  if (typeof window !== 'undefined') {
    window.dispatchEvent(new CustomEvent('quizspace-quiz-frame-updated'));
  }
  return data;
}

export async function purchaseRewardItem(itemId: string) {
  const { data, error } = await supabase.rpc('purchase_reward_item', { p_item_id: itemId });
  if (error) return { success: false, message: error.message };
  // The purchase spent coins, so the cached profile read is stale before it is even read again.
  invalidateProfileStats();
  if (typeof window !== 'undefined') {
    window.dispatchEvent(new CustomEvent('quizspace-rewards-updated'));
  }
  return data;
}

export async function createRewardPointsOrder(itemId: string, paymentMethod: 'vodafone_cash' | 'instapay', paymentReference?: string, receiptUrl?: string) {
  const { data, error } = await supabase.rpc('create_reward_points_order', {
    p_item_id: itemId,
    p_payment_method: paymentMethod,
    p_payment_reference: paymentReference || null,
    p_receipt_url: receiptUrl || null,
  });
  if (error) return { success: false, message: error.message };
  return data;
}

/**
 * The four overview counters, each from its own count query on the table that owns the number.
 * They used to be derived from arrays loaded for other purposes (the quiz catalogue prop, the
 * profile list), so a slow or failed load anywhere left the overview reading zero while the tabs
 * next to it showed the real totals.
 */
export async function getAdminOverviewCounts(): Promise<{ users: number; premiumUsers: number; publishedQuizzes: number }> {
  const [usersRes, premiumRes, quizzesRes] = await Promise.all([
    supabase.from('users').select('uid', { count: 'exact', head: true }),
    supabase.from('users').select('uid', { count: 'exact', head: true }).eq('is_premium', true),
    supabase.from('quizzes').select('id', { count: 'exact', head: true }),
  ]);
  const failed = [usersRes, premiumRes, quizzesRes].find((r) => r.error);
  if (failed?.error) throw failed.error;
  return {
    users: usersRes.count || 0,
    premiumUsers: premiumRes.count || 0,
    publishedQuizzes: quizzesRes.count || 0,
  };
}

export async function getAdminOverviewSnapshot() {
  const { data, error } = await supabase.rpc('get_admin_overview_snapshot');
  if (error) throw error;
  return {
    classrooms: Array.isArray(data?.classrooms) ? data.classrooms : [],
    students: Array.isArray(data?.students) ? data.students : [],
  };
}

export async function getRewardPaymentSettings() {
  const { data, error } = await supabase.from('reward_payment_settings').select('vodafone_number, instapay_handle, instapay_link').eq('id', 'default').maybeSingle();
  if (error) throw error;
  return data || { vodafone_number: '', instapay_handle: '', instapay_link: null };
}

export async function getRewardStoreOrders() {
  const { data, error } = await supabase.from('reward_store_orders').select('id, user_id, item_id, amount_points, amount_egp, payment_method, payment_reference, receipt_url, status, notes, created_at, updated_at').order('created_at', { ascending: false }).limit(100);
  if (error) throw error;
  return data || [];
}

export async function adminGrantRewardPoints(userId: string, amount: number, note = '', currency = 'points') {
  const { data, error } = await supabase.rpc('admin_grant_reward_points', {
    p_user_id: userId,
    p_amount: amount,
    p_reason: note,
    p_currency: currency
  });
  if (error) return { success: false, message: error.message };
  return data;
}

export async function adminReviewRewardOrder(orderId: string, status: 'approved' | 'rejected', note = '') {
  const { data, error } = await supabase.rpc('admin_review_reward_order', { p_order_id: orderId, p_status: status, p_note: note });
  if (error) return { success: false, message: error.message };
  if (status === 'approved') window.dispatchEvent(new CustomEvent('quizspace-rewards-updated'));
  return data;
}

export async function createGroupChallenge(classId: string, title: string, description: string, target: number, endDate: string) {
  const { data, error } = await supabase.rpc('create_group_challenge', {
    p_class_id: classId,
    p_title: title,
    p_description: description,
    p_target: target,
    p_end_date: endDate
  });
  if (error) return { success: false, message: error.message };
  return data;
}

export async function contributeToGroupChallenge(challengeId: string) {
  const { data, error } = await supabase.rpc('contribute_to_group_challenge', { p_challenge_id: challengeId });
  if (error) return { success: false, message: error.message };
  return data;
}

export async function checkHappyHour() {
  const { data, error } = await supabase.rpc('is_happy_hour');
  if (error) return { is_happy_hour: false, multiplier: 1.0 };
  return data;
}

export async function getGroupChallenges(classId: string) {
  return fetchAllPages(100, (offset) => supabase
    .from('group_challenges')
    .select('id, class_id, title, description, target_quizzes, current_quizzes, reward_points, start_date, end_date, completed, created_by, created_at, updated_at')
    .eq('class_id', classId)
    .order('created_at', { ascending: false })
    .range(offset, offset + 99));
}

export async function getGroupChallengeProgress(challengeId: string) {
  return fetchAllPages(1000, (offset) => supabase
    .from('group_challenge_progress')
    .select('id, challenge_id, user_id, quiz_completed_id, contributed_at')
    .eq('challenge_id', challengeId)
    .order('contributed_at', { ascending: false })
    .range(offset, offset + 999));
}

export interface QuizErrorBankItem {
  id: string;
  user_id: string;
  quiz_id: string;
  quiz_title: string;
  question_id: string;
  question: Question;
  user_answer: string;
  correct_answer: string;
  mistake_count: number;
  last_attempted_at: string;
  resolved_at: string | null;
  created_at: string;
  updated_at: string;
}

export async function upsertQuizErrorBankItem(params: {
  userId: string;
  quizId: string;
  quizTitle: string;
  question: Question;
  userAnswer: string;
  correctAnswer: string;
}): Promise<QuizErrorBankItem | null> {
  if (!params.userId || isGuestIdentity(params.userId)) return null;
  const { data, error } = await supabase.rpc('upsert_quiz_error_bank_item', {
    p_user_id: params.userId,
    p_quiz_id: params.quizId,
    p_quiz_title: params.quizTitle,
    p_question_id: params.question.id,
    p_question: params.question,
    p_user_answer: params.userAnswer,
    p_correct_answer: params.correctAnswer,
  });
  if (error) throw error;
  return (Array.isArray(data) ? data[0] : data) as QuizErrorBankItem | null;
}

export const ERROR_BANK_PAGE_SIZE = 200;

export async function getQuizErrorBank(userId: string, includeResolved = false, offset = 0): Promise<QuizErrorBankItem[]> {
  if (!userId || isGuestIdentity(userId)) return [];
  let query = supabase.from('quiz_error_bank').select('id, user_id, quiz_id, quiz_title, question_id, question, user_answer, correct_answer, mistake_count, last_attempted_at, resolved_at, created_at, updated_at').eq('user_id', userId).order('last_attempted_at', { ascending: false }).range(offset, offset + ERROR_BANK_PAGE_SIZE - 1);
  if (!includeResolved) query = query.is('resolved_at', null);
  const { data, error } = await query;
  if (error) throw error;
  return (data || []) as QuizErrorBankItem[];
}

export async function resolveQuizErrorBankItem(id: string): Promise<void> {
  const { error } = await supabase.rpc('resolve_quiz_error_bank_item', { p_id: id });
  if (error) throw error;
}

export async function clearResolvedQuizErrorBank(): Promise<void> {
  const { error } = await supabase.rpc('clear_resolved_quiz_error_bank');
  if (error) throw error;
}


// The outbox drains through the same calls the pages use, minus their
// queueing branches (the flush only runs while online).
registerOfflineHandler('game_stars', async (event) => {
  const result = await awardGameStars(
    String(event.payload.game || ''),
    Number(event.payload.level || 0),
    Number(event.payload.stars || 0),
    { fromQueue: true, clientEventKey: String(event.payload.client_event_key || event.id) },
  );
  return result ? 'done' : 'retry-counted';
});

registerOfflineHandler('quiz_attempt', async (event) => {
  try {
    const result = await submitQuizAttempt(
      String(event.payload.quizId || ''),
      event.payload.data as Parameters<typeof submitQuizAttempt>[1],
    );
    const row = Array.isArray(result) ? result[0] : result;
    // Re-queued because the connection dropped again mid-flush.
    if (row?.queued_offline) return 'retry';
    return 'done';
  } catch {
    return isOnline() ? 'retry-counted' : 'retry';
  }
});
