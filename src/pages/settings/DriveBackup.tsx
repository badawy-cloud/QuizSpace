import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  AlertTriangle,
  CalendarDays,
  Check,
  CloudUpload,
  FileJson,
  HardDrive,
  Loader2,
  RotateCcw,
  ShieldCheck,
  X,
} from 'lucide-react';
import {
  DRIVE_API_DISABLED,
  DRIVE_SCOPE_MISSING,
  DriveAuthError,
  DriveError,
  clearSession,
  connectDrive,
  downloadBackup,
  ensureBackupFolder,
  listBackups,
  readStoredSession,
  sessionIsFresh,
  storeSession,
  uploadBackup,
  type DriveBackupFile,
  type DriveSession,
} from '../../lib/driveBackupClient';
import {
  applyRestore,
  buildSnapshot,
  parseSnapshot,
  planRestore,
  readRestoreContext,
  snapshotDescription,
  snapshotFileName,
  summarizeSnapshot,
  type BackupSnapshot,
  type RestorePlan,
  type RestoreResult,
  type SnapshotSummary,
} from '../../lib/driveBackup';

interface DriveBackupProps {
  lang: 'ar' | 'en';
  userId: string;
  userEmail?: string | null;
  userName?: string | null;
}

const MONTHS_AR = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
const MONTHS_EN = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/** Latin digits in both languages: the site does not show Arabic-Indic numerals. */
export function formatStamp(iso: string, isAr: boolean): string {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return iso;
  const months = isAr ? MONTHS_AR : MONTHS_EN;
  const hours = date.getHours();
  const hour12 = hours % 12 === 0 ? 12 : hours % 12;
  const minutes = String(date.getMinutes()).padStart(2, '0');
  if (isAr) {
    return `${date.getDate()} ${months[date.getMonth()]} ${date.getFullYear()} · ${hour12}:${minutes} ${hours < 12 ? 'ص' : 'م'}`;
  }
  return `${months[date.getMonth()]} ${date.getDate()}, ${date.getFullYear()} · ${hour12}:${minutes} ${hours < 12 ? 'AM' : 'PM'}`;
}

export function formatSize(bytes: number | string | undefined, isAr: boolean): string {
  const value = Number(bytes);
  if (!Number.isFinite(value) || value <= 0) return '';
  if (value < 1024) return `${Math.round(value)} ${isAr ? 'بايت' : 'B'}`;
  if (value < 1024 * 1024) return `${Math.round(value / 1024)} ${isAr ? 'كيلوبايت' : 'KB'}`;
  return `${(value / (1024 * 1024)).toFixed(1)} ${isAr ? 'ميجابايت' : 'MB'}`;
}

function countsLine(summary: SnapshotSummary, isAr: boolean): string {
  return isAr
    ? `${summary.quizzes} اختبار · ${summary.questions} سؤال · ${summary.attempts} محاولة`
    : `${summary.quizzes} quizzes · ${summary.questions} questions · ${summary.attempts} attempts`;
}

// The settings screen already draws the card this tab lives in: these blocks are
// sections of that one surface, not cards of their own.
const cardClass = 'space-y-4';
const primaryButton =
  'inline-flex min-h-11 items-center justify-center gap-2 rounded-xl bg-primary px-5 text-sm font-black text-white shadow-lg shadow-primary/20 transition hover:opacity-90 disabled:cursor-not-allowed disabled:opacity-50';
const secondaryButton =
  'inline-flex min-h-11 items-center justify-center gap-2 rounded-xl border border-slate-200 bg-white/80 px-4 text-sm font-black text-slate-700 transition hover:border-[#EE8361]/60 hover:text-[#C2542F] disabled:cursor-not-allowed disabled:opacity-50 dark:border-white/10 dark:bg-slate-900/60 dark:text-slate-200 dark:hover:text-[#EE8361]';

export default function DriveBackup({ lang, userId, userEmail, userName }: DriveBackupProps) {
  const isAr = lang === 'ar';
  const [session, setSession] = useState<DriveSession | null>(null);
  const [folderId, setFolderId] = useState<string | null>(null);
  const [backups, setBackups] = useState<DriveBackupFile[]>([]);
  const [isConnecting, setIsConnecting] = useState(false);
  const [isLoadingList, setIsLoadingList] = useState(false);
  const [isBackingUp, setIsBackingUp] = useState(false);
  const [isRestoring, setIsRestoring] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState<{ file: DriveBackupFile; snapshot: BackupSnapshot; plan: RestorePlan } | null>(null);
  const [restoreProfile, setRestoreProfile] = useState(false);
  const [result, setResult] = useState<RestoreResult | null>(null);

  const connectedEmail = session?.email || userEmail || null;

  const messageFor = useCallback(
    (code: string): string => {
      const table: Record<string, { ar: string; en: string }> = {
        popup_closed: {
          ar: 'أُغلقت نافذة جوجل قبل منح الإذن. جرّب مرة أخرى واضغط «السماح».',
          en: 'The Google window closed before permission was granted. Try again and choose Allow.',
        },
        access_denied: {
          ar: 'لم تُمنح صلاحية الوصول إلى Google Drive، لذلك لم يُحفظ شيء.',
          en: 'Drive access was not granted, so nothing was saved.',
        },
        popup_timeout: {
          ar: 'انتظرت طويلًا دون رد من جوجل. أعد المحاولة.',
          en: 'Google did not answer in time. Please try again.',
        },
        google_unavailable: {
          ar: 'تعذر تحميل خدمة جوجل. حدّث الصفحة وحاول من جديد.',
          en: 'Google sign-in could not load. Refresh the page and try again.',
        },
        drive_token_expired: {
          ar: 'انتهت صلاحية الاتصال بـ Google Drive. أعد الربط للمتابعة.',
          en: 'The Drive connection expired. Reconnect to continue.',
        },
        [DRIVE_API_DISABLED]: {
          ar: 'خدمة Google Drive متوقفة في مشروع التطبيق على Google Cloud، فالتطبيق لا يقدر يفتح ملفاتك. لازم يتفعّل Google Drive API للمشروع، وبعدها جرّب من جديد.',
          en: 'The Google Drive API is turned off in the app’s Google Cloud project, so Drive cannot be reached. Turn the Google Drive API on for that project, then try again.',
        },
        [DRIVE_SCOPE_MISSING]: {
          ar: 'التطبيق لم يحصل على إذن الوصول إلى Drive. أعد الربط واختر «السماح» لصلاحية Drive.',
          en: 'The app was not given Drive access. Reconnect and allow the Drive permission.',
        },
      };
      const entry = table[code];
      if (entry) return isAr ? entry.ar : entry.en;
      return isAr ? 'تعذر إكمال العملية مع Google Drive. حاول مرة أخرى.' : 'The Drive request could not be completed. Please try again.';
    },
    [isAr],
  );

  const loadBackups = useCallback(
    async (active: DriveSession): Promise<boolean> => {
      setIsLoadingList(true);
      setError(null);
      try {
        const folder = await ensureBackupFolder(active);
        setFolderId(folder);
        setBackups(await listBackups(active, folder));
        return true;
      } catch (err) {
        if (err instanceof DriveAuthError) {
          clearSession(userId);
          setSession(null);
          setError(messageFor('drive_token_expired'));
        } else {
          setError(messageFor(err instanceof DriveError ? err.message : 'unknown'));
        }
        return false;
      } finally {
        setIsLoadingList(false);
      }
    },
    [messageFor, userId],
  );

  useEffect(() => {
    if (!userId) return;
    const stored = readStoredSession(userId);
    if (sessionIsFresh(stored)) {
      setSession(stored);
      void loadBackups(stored);
    }
  }, [loadBackups, userId]);

  const handleConnect = async () => {
    setIsConnecting(true);
    setError(null);
    setNotice(null);
    try {
      const fresh = await connectDrive();
      storeSession(userId, fresh);
      setSession(fresh);
      // The token alone is not a working connection: the first Drive call has to
      // come back before this screen says Drive is connected.
      const reached = await loadBackups(fresh);
      if (reached) {
        setNotice(isAr ? 'تم ربط Google Drive. لن يرى التطبيق إلا الملفات التي ينشئها بنفسه.' : 'Drive connected. The app can only see files it creates itself.');
      }
    } catch (err) {
      const code = err instanceof DriveError ? err.message : 'unknown';
      setError(messageFor(code));
    } finally {
      setIsConnecting(false);
    }
  };

  const handleLocalExport = async () => {
    setIsBackingUp(true);
    setError(null);
    setNotice(null);
    try {
      const snapshot = await buildSnapshot(userId, connectedEmail, userName ?? null);
      const blob = new Blob([JSON.stringify(snapshot, null, 2)], { type: 'application/json' });
      const url = URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      link.download = snapshotFileName(new Date(snapshot.createdAt));
      link.click();
      URL.revokeObjectURL(url);
      setNotice(isAr ? 'نزل ملف النسخة الاحتياطية على جهازك.' : 'Backup file downloaded to this device.');
    } catch {
      setError(isAr ? 'تعذر تجهيز ملف النسخة.' : 'Could not build the backup file.');
    } finally {
      setIsBackingUp(false);
    }
  };

  const handleLocalImport = async (file: File) => {
    setError(null);
    setNotice(null);
    setResult(null);
    setIsRestoring(true);
    try {
      const parsed = parseSnapshot(await file.text());
      if (!parsed.ok || !parsed.snapshot) {
        setError(isAr ? 'هذا الملف ليس نسخة احتياطية من Quiz Space.' : 'This file is not a Quiz Space backup.');
        return;
      }
      const restored = parsed.snapshot;
      const context = await readRestoreContext(userId, restored.quizzes.map((quiz) => quiz.id));
      setPending({
        file: { id: 'local', name: file.name, createdTime: restored.createdAt },
        snapshot: restored,
        plan: planRestore(restored, context),
      });
      setRestoreProfile(false);
    } catch {
      setError(isAr ? 'تعذر قراءة الملف.' : 'Could not read that file.');
    } finally {
      setIsRestoring(false);
    }
  };

  const handleDisconnect = () => {
    clearSession(userId);
    setSession(null);
    setBackups([]);
    setFolderId(null);
    setPending(null);
    setResult(null);
    setNotice(isAr ? 'تم فصل Drive من هذا الجهاز. نسخك تبقى في حسابك على Drive.' : 'Drive disconnected on this device. Your copies stay in your Drive.');
  };

  const handleBackup = async () => {
    if (!session) return;
    setIsBackingUp(true);
    setError(null);
    setNotice(null);
    setResult(null);
    try {
      const folder = folderId || (await ensureBackupFolder(session));
      setFolderId(folder);
      const snapshot = await buildSnapshot(userId, connectedEmail, userName ?? null);
      const at = new Date(snapshot.createdAt);
      await uploadBackup(session, folder, snapshotFileName(at), snapshotDescription(snapshot), JSON.stringify(snapshot, null, 2));
      setBackups(await listBackups(session, folder));
      const summary = summarizeSnapshot(snapshot);
      setNotice(
        isAr
          ? `حُفظت نسخة اليوم ${formatStamp(snapshot.createdAt, true)}: ${countsLine(summary, true)}.`
          : `Saved a copy for ${formatStamp(snapshot.createdAt, false)}: ${countsLine(summary, false)}.`,
      );
    } catch (err) {
      if (err instanceof DriveAuthError) {
        clearSession(userId);
        setSession(null);
        setError(messageFor('drive_token_expired'));
      } else {
        setError(messageFor(err instanceof DriveError ? err.message : 'unknown'));
      }
    } finally {
      setIsBackingUp(false);
    }
  };

  const handlePrepareRestore = async (file: DriveBackupFile) => {
    if (!session) return;
    setError(null);
    setNotice(null);
    setResult(null);
    setIsRestoring(true);
    try {
      const text = await downloadBackup(session, file.id);
      const parsed = parseSnapshot(text);
      if (parsed.ok && parsed.snapshot) {
        const restored = parsed.snapshot;
        const context = await readRestoreContext(userId, restored.quizzes.map((quiz) => quiz.id));
        setPending({ file, snapshot: restored, plan: planRestore(restored, context) });
        setRestoreProfile(false);
        return;
      }
      setError(
        parsed.reason === 'newer_version'
          ? isAr
            ? 'هذه النسخة أحدث من إصدار التطبيق الحالي، فتحها يحتاج تحديث الموقع.'
            : 'This copy is newer than the running app; updating the site is needed to read it.'
          : isAr
            ? 'هذا الملف ليس نسخة احتياطية من Quiz Space.'
            : 'This file is not a Quiz Space backup.',
      );
    } catch (err) {
      if (err instanceof DriveAuthError) {
        clearSession(userId);
        setSession(null);
        setError(messageFor('drive_token_expired'));
      } else {
        setError(messageFor(err instanceof DriveError ? err.message : 'unknown'));
      }
    } finally {
      setIsRestoring(false);
    }
  };

  const handleConfirmRestore = async () => {
    if (!pending) return;
    setIsRestoring(true);
    setError(null);
    try {
      const outcome = await applyRestore(pending.snapshot, pending.plan, userId, {
        restoreProfile,
        creatorName: userName || pending.snapshot.account.name || (isAr ? 'صانع متميز' : 'Creator'),
      });
      setResult(outcome);
      setPending(null);
    } catch (err) {
      setError(messageFor(err instanceof DriveError ? err.message : 'unknown'));
    } finally {
      setIsRestoring(false);
    }
  };

  const pendingSummary = useMemo(() => (pending ? summarizeSnapshot(pending.snapshot) : null), [pending]);

  if (!userId) {
    return (
      <div className={cardClass}>
        <p className="text-sm font-bold text-slate-600 dark:text-slate-300">
          {isAr ? 'سجّل الدخول أولًا لتستخدم النسخ الاحتياطي.' : 'Sign in to use backups.'}
        </p>
      </div>
    );
  }

  return (
    <div className="space-y-5" dir={isAr ? 'rtl' : 'ltr'}>
      <div className={cardClass}>
        <div className="flex flex-wrap items-start justify-between gap-4">
          <div className="flex items-start gap-3">
            <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-2xl bg-[#EE8361]/12 text-[#C2542F] dark:bg-[#EE8361]/15 dark:text-[#EE8361]">
              <HardDrive className="h-5 w-5" />
            </span>
            <div>
              <h3 className="text-base font-black text-slate-900 dark:text-white">
                {isAr ? 'نسخة احتياطية على Google Drive' : 'Backup to Google Drive'}
              </h3>
              <p className="mt-1 max-w-xl text-xs font-semibold leading-6 text-slate-500 dark:text-slate-400">
                {isAr
                  ? 'احفظ شغلك في حسابك أنت: اختباراتك بأسئلتها وخياراتها، ومحاولاتك، ومحفوظاتك، وتقدمك في الألعاب. الملف نص واضح تقدر تفتحه وتقرأه، وتقدر ترجّع منه أي نسخة لاحقًا.'
                  : 'Save your work into your own account: your quizzes with their questions and options, your attempts, your saved quizzes and your game progress. The file is plain text you can open and read, and you can restore any copy later.'}
              </p>
            </div>
          </div>
          {session ? (
            <div className="flex flex-col items-end gap-2">
              <span className="inline-flex items-center gap-1.5 rounded-full border border-emerald-500/30 bg-emerald-500/10 px-3 py-1 text-xs font-black text-emerald-700 dark:text-emerald-300">
                <ShieldCheck className="h-3.5 w-3.5" />
                {connectedEmail || (isAr ? 'متصل' : 'Connected')}
              </span>
              <button type="button" onClick={handleDisconnect} className="text-xs font-bold text-slate-500 underline decoration-dotted hover:text-slate-700 dark:text-slate-400 dark:hover:text-slate-200">
                {isAr ? 'فصل الحساب من هذا الجهاز' : 'Disconnect on this device'}
              </button>
            </div>
          ) : null}
        </div>

        <div className="mt-4 grid gap-2 text-xs font-semibold text-slate-500 dark:text-slate-400 sm:grid-cols-2">
          <p className="flex items-center gap-2"><Check className="h-3.5 w-3.5 text-emerald-500" />{isAr ? 'صلاحية واحدة ضيقة: التطبيق لا يرى إلا الملفات التي أنشأها' : 'One narrow permission: the app sees only files it created'}</p>
          <p className="flex items-center gap-2"><Check className="h-3.5 w-3.5 text-emerald-500" />{isAr ? 'لا يمر أي ملف من خوادمنا، ولا نحتفظ بأي مفتاح لجوجل' : 'No file passes through our servers, and we hold no Google key'}</p>
          <p className="flex items-center gap-2"><Check className="h-3.5 w-3.5 text-emerald-500" />{isAr ? 'الاستعادة تضيف فقط: لا تحذف اختبارًا ولا تكرر واحدًا' : 'Restore only adds: it deletes nothing and duplicates nothing'}</p>
          <p className="flex items-center gap-2"><Check className="h-3.5 w-3.5 text-emerald-500" />{isAr ? 'لا شيء يتغير في حسابك حتى تختار أنت' : 'Nothing changes in your account until you choose it'}</p>
        </div>

        <div className="mt-5 flex flex-wrap items-center gap-3">
          {session ? (
            <button type="button" onClick={handleBackup} disabled={isBackingUp} className={primaryButton}>
              {isBackingUp ? <Loader2 className="h-4 w-4 animate-spin" /> : <CloudUpload className="h-4 w-4" />}
              {isBackingUp ? (isAr ? 'جاري الحفظ...' : 'Saving...') : isAr ? 'احفظ نسخة الآن' : 'Save a copy now'}
            </button>
          ) : (
            <button type="button" onClick={handleConnect} disabled={isConnecting} className={primaryButton}>
              {isConnecting ? <Loader2 className="h-4 w-4 animate-spin" /> : <CloudUpload className="h-4 w-4" />}
              {isConnecting ? (isAr ? 'جاري الربط...' : 'Connecting...') : isAr ? 'اربط Google Drive' : 'Connect Google Drive'}
            </button>
          )}
          <button type="button" onClick={handleLocalExport} disabled={isBackingUp} className={secondaryButton}>
            <FileJson className="h-4 w-4" />
            {isAr ? 'تنزيل ملف نسخة' : 'Download backup file'}
          </button>
          <label className={`${secondaryButton} cursor-pointer`}>
            <RotateCcw className="h-4 w-4" />
            {isAr ? 'استعادة من ملف' : 'Restore from file'}
            <input
              type="file"
              accept="application/json,.json"
              className="hidden"
              onChange={(event) => {
                const file = event.target.files?.[0];
                if (file) void handleLocalImport(file);
                event.target.value = '';
              }}
            />
          </label>
          {session ? (
            <button type="button" onClick={() => session && loadBackups(session)} disabled={isLoadingList} className={secondaryButton}>
              <RotateCcw className={`h-4 w-4 ${isLoadingList ? 'animate-spin' : ''}`} />
              {isAr ? 'تحديث القائمة' : 'Refresh list'}
            </button>
          ) : null}
        </div>

        {notice ? (
          <p className="mt-4 rounded-xl border border-emerald-500/25 bg-emerald-500/10 px-3 py-2 text-xs font-bold text-emerald-800 dark:text-emerald-200">{notice}</p>
        ) : null}
        {error ? (
          <p className="mt-4 flex items-start gap-2 rounded-xl border border-rose-500/25 bg-rose-500/10 px-3 py-2 text-xs font-bold text-rose-700 dark:text-rose-300">
            <AlertTriangle className="mt-0.5 h-3.5 w-3.5 shrink-0" />
            <span>{error}</span>
          </p>
        ) : null}
      </div>

      {session ? (
        <div className={cardClass}>
          <div className="flex items-center justify-between gap-3">
            <h4 className="text-sm font-black text-slate-900 dark:text-white">{isAr ? 'نسخك المحفوظة' : 'Your saved copies'}</h4>
            <span className="text-xs font-bold text-slate-400">{isLoadingList ? (isAr ? 'جاري التحميل...' : 'Loading...') : `${backups.length}`}</span>
          </div>

          {!isLoadingList && backups.length === 0 ? (
            <p className="mt-4 rounded-2xl border border-dashed border-slate-200 px-4 py-6 text-center text-xs font-bold text-slate-500 dark:border-white/10 dark:text-slate-400">
              {isAr ? 'لا توجد نسخ بعد. اضغط «احفظ نسخة الآن» ليظهر أول ملف في مجلد Quiz Space Backups على Drive.' : 'No copies yet. Choose Save a copy now and the first file appears in the Quiz Space Backups folder in your Drive.'}
            </p>
          ) : null}

          <ul className="mt-3 space-y-2">
            {backups.map((file) => (
              <li key={file.id} className="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-slate-200/80 bg-slate-50/70 px-4 py-3 dark:border-white/10 dark:bg-slate-950/40">
                <div className="flex items-center gap-3">
                  <FileJson className="h-4 w-4 text-[#007472] dark:text-[#2AC3BB]" />
                  <div>
                    <p className="flex items-center gap-2 text-xs font-black text-slate-800 dark:text-slate-100">
                      <CalendarDays className="h-3.5 w-3.5 text-slate-400" />
                      {formatStamp(file.createdTime, isAr)}
                    </p>
                    <p className="mt-0.5 text-[11px] font-semibold text-slate-500 dark:text-slate-400">
                      {file.description ? file.description.replace(/^Quiz Space backup - /, '').replace(/ - /g, ' · ') : file.name}
                      {file.size ? ` · ${formatSize(file.size, isAr)}` : ''}
                    </p>
                  </div>
                </div>
                <button
                  type="button"
                  onClick={() => handlePrepareRestore(file)}
                  disabled={isRestoring}
                  className={secondaryButton}
                >
                  <RotateCcw className="h-4 w-4" />
                  {isAr ? 'استعادة' : 'Restore'}
                </button>
              </li>
            ))}
          </ul>
        </div>
      ) : null}

      {pending && pendingSummary ? (
        <div className="fixed inset-0 z-[120] flex items-end justify-center bg-slate-950/60 p-3 backdrop-blur-sm sm:items-center" role="dialog" aria-modal="true">
          <div className="max-h-[90vh] w-full max-w-lg overflow-y-auto rounded-3xl border border-slate-200 bg-white p-5 shadow-2xl dark:border-white/10 dark:bg-slate-900" dir={isAr ? 'rtl' : 'ltr'}>
            <div className="flex items-start justify-between gap-3">
              <div>
                <h4 className="text-base font-black text-slate-900 dark:text-white">{isAr ? 'مراجعة الاستعادة' : 'Review the restore'}</h4>
                <p className="mt-1 text-xs font-semibold text-slate-500 dark:text-slate-400">{formatStamp(pending.snapshot.createdAt, isAr)}</p>
              </div>
              <button type="button" onClick={() => setPending(null)} aria-label={isAr ? 'إغلاق' : 'Close'} className="rounded-full p-2 text-slate-400 transition hover:bg-slate-100 hover:text-slate-700 dark:hover:bg-slate-800 dark:hover:text-slate-200">
                <X className="h-4 w-4" />
              </button>
            </div>

            <div className="mt-4 space-y-2 rounded-2xl border border-slate-200/80 bg-slate-50/70 p-3 text-xs font-semibold text-slate-600 dark:border-white/10 dark:bg-slate-950/40 dark:text-slate-300">
              <p>{isAr ? `النسخة تحتوي على ${pendingSummary.quizzes} اختبار و${pendingSummary.questions} سؤال و${pendingSummary.attempts} محاولة.` : `This copy holds ${pendingSummary.quizzes} quizzes, ${pendingSummary.questions} questions and ${pendingSummary.attempts} attempts.`}</p>
              <p className="text-emerald-700 dark:text-emerald-300">
                {isAr
                  ? `سيُضاف ${pending.plan.quizzesToAdd.length} اختبار إلى حسابك.`
                  : `${pending.plan.quizzesToAdd.length} quizzes will be added to your account.`}
              </p>
              {pending.plan.quizzesAlreadyThere.length > 0 ? (
                <p>
                  {isAr
                    ? `${pending.plan.quizzesAlreadyThere.length} اختبار موجود عندك بالفعل وسيُتجاوز دون تكرار أو تعديل.`
                    : `${pending.plan.quizzesAlreadyThere.length} quizzes are already in your account and will be skipped, not duplicated or changed.`}
                </p>
              ) : null}
              {pending.plan.quizzesNotMine.length > 0 ? (
                <p className="text-amber-700 dark:text-amber-300">
                  {isAr
                    ? `${pending.plan.quizzesNotMine.length} اختبار يحمل معرّفًا يملكه حساب آخر، ولن يُلمس.`
                    : `${pending.plan.quizzesNotMine.length} quizzes carry ids owned by another account and will not be touched.`}
                </p>
              ) : null}
              {pending.plan.secretWordStages.length > 0 ? (
                <p>
                  {isAr
                    ? `تقدم «كلمة السر»: ${pending.plan.secretWordStages.length} مرحلة ستُسجّل من جديد عبر قواعد اللعبة نفسها.`
                    : `Secret word progress: ${pending.plan.secretWordStages.length} stages will be re-recorded through the game's own rules.`}
                </p>
              ) : null}
              {pending.plan.arcadeLevels.length > 0 ? (
                <p>
                  {isAr
                    ? `مستويات الألعاب الناقصة: ${pending.plan.arcadeLevels.length}.`
                    : `Missing arcade levels: ${pending.plan.arcadeLevels.length}.`}
                </p>
              ) : null}
              {pending.plan.attemptsKept > 0 ? (
                <p className="text-slate-500 dark:text-slate-400">
                  {isAr
                    ? `المحاولات (${pending.plan.attemptsKept}) تبقى محفوظة في الملف، لكن سجلها على الخادم لا يُكتب من المتصفح.`
                    : `Your attempts (${pending.plan.attemptsKept}) stay in the file, but the server's record of them cannot be written from the browser.`}
                </p>
              ) : null}
              <p className="font-black text-slate-800 dark:text-slate-100">
                {isAr ? 'لا شيء يُحذف. أي اختبار غير موجود في هذه النسخة يبقى كما هو.' : 'Nothing is deleted. Any quiz that is not in this copy stays exactly as it is.'}
              </p>
            </div>

            <label className="mt-4 flex items-start gap-2 text-xs font-bold text-slate-600 dark:text-slate-300">
              <input
                type="checkbox"
                checked={restoreProfile}
                onChange={(event) => setRestoreProfile(event.target.checked)}
                className="mt-0.5 h-4 w-4 rounded border-slate-300 text-primary focus:ring-primary"
              />
              <span>
                {isAr ? 'استعادة بيانات الملف الشخصي أيضًا (الاسم والنبذة والصورة)' : 'Also restore profile details (name, bio, photo)'}
                {pending.plan.profileNameChange ? (
                  <span className="mt-1 block text-[11px] font-semibold text-amber-700 dark:text-amber-300">
                    {isAr
                      ? `اسمك الحالي سيصبح «${pending.plan.profileNameChange}» كما في النسخة.`
                      : `Your current name would become "${pending.plan.profileNameChange}" as recorded in the copy.`}
                  </span>
                ) : null}
              </span>
            </label>

            <div className="mt-5 flex flex-wrap items-center justify-end gap-2">
              <button type="button" onClick={() => setPending(null)} className={secondaryButton} disabled={isRestoring}>
                {isAr ? 'إلغاء' : 'Cancel'}
              </button>
              <button type="button" onClick={handleConfirmRestore} className={primaryButton} disabled={isRestoring}>
                {isRestoring ? <Loader2 className="h-4 w-4 animate-spin" /> : <RotateCcw className="h-4 w-4" />}
                {isRestoring ? (isAr ? 'جاري الاستعادة...' : 'Restoring...') : isAr ? 'نعم، استعد هذه النسخة' : 'Yes, restore this copy'}
              </button>
            </div>
          </div>
        </div>
      ) : null}

      {result ? (
        <div className={cardClass}>
          <h4 className="flex items-center gap-2 text-sm font-black text-slate-900 dark:text-white">
            <Check className="h-4 w-4 text-emerald-500" />
            {isAr ? 'تمت الاستعادة' : 'Restore finished'}
          </h4>
          <ul className="mt-3 space-y-1 text-xs font-semibold text-slate-600 dark:text-slate-300">
            <li>{isAr ? `اختبارات أُضيفت: ${result.quizzesAdded}` : `Quizzes added: ${result.quizzesAdded}`}</li>
            <li>{isAr ? `اختبارات تُجوهزت (موجودة بالفعل): ${result.quizzesSkipped}` : `Quizzes skipped (already present): ${result.quizzesSkipped}`}</li>
            <li>{isAr ? `محفوظات أُضيفت: ${result.bookmarksAdded}` : `Saved quizzes added: ${result.bookmarksAdded}`}</li>
            <li>{isAr ? `مراحل أُعيد تسجيلها: ${result.stagesRestored}` : `Stages re-recorded: ${result.stagesRestored}`}</li>
            <li>{isAr ? `مستويات ألعاب أُعيد تسجيلها: ${result.levelsRestored}` : `Arcade levels re-recorded: ${result.levelsRestored}`}</li>
            {result.profileRestored ? <li>{isAr ? 'بيانات الملف الشخصي استُعيدت.' : 'Profile details restored.'}</li> : null}
          </ul>
          {result.failures.length > 0 ? (
            <p className="mt-3 rounded-xl border border-amber-500/30 bg-amber-500/10 px-3 py-2 text-xs font-bold text-amber-800 dark:text-amber-200">
              {isAr ? 'بعض الخطوات لم تكتمل: ' : 'Some steps did not finish: '}
              {result.failures.slice(0, 3).join(' · ')}
            </p>
          ) : null}
          <p className="mt-3 text-[11px] font-semibold text-slate-500 dark:text-slate-400">
            {isAr ? 'افتح «اختباراتي» لتتأكد من الأسئلة والخيارات، ومركز الألعاب لترى مكانك في السلم.' : 'Open My quizzes to check the questions and options, and the games hub to see your place on the ladder.'}
          </p>
        </div>
      ) : null}
    </div>
  );
}
