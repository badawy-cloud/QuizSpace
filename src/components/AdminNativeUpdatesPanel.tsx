import { useCallback, useEffect, useState } from 'react';
import { AlertTriangle, CheckCircle2, Loader2 } from 'lucide-react';
import { LiquidGlassSwitch } from './LiquidGlassSwitch';
import {
  getNativeReleaseAudit,
  getNativeReleases,
  setNativeReleaseMandatory,
  syncNativeReleases,
  type NativeRelease,
  type NativeReleaseAuditEntry,
} from '../lib/nativeReleases';

type Props = { isAr: boolean };

const formatDate = (value: string | null, isAr: boolean) =>
  value ? new Date(value).toLocaleString(isAr ? 'ar-EG' : 'en-GB', { dateStyle: 'medium', timeStyle: 'short' }) : '';

export default function AdminNativeUpdatesPanel({ isAr }: Props) {
  const [releases, setReleases] = useState<NativeRelease[]>([]);
  const [audit, setAudit] = useState<NativeReleaseAuditEntry[]>([]);
  const [loading, setLoading] = useState(true);
  const [busyRun, setBusyRun] = useState<number | null>(null);
  const [notice, setNotice] = useState<{ ok: boolean; text: string } | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      await syncNativeReleases();
      const [rows, history] = await Promise.all([getNativeReleases(), getNativeReleaseAudit(50).catch(() => [])]);
      setReleases(rows);
      setAudit(history);
    } catch {
      setNotice({ ok: false, text: isAr ? 'تعذر تحميل قائمة التحديثات.' : 'Unable to load the updates list.' });
    } finally {
      setLoading(false);
    }
  }, [isAr]);

  useEffect(() => { void load(); }, [load]);

  const toggle = async (release: NativeRelease, mandatory: boolean) => {
    if (busyRun !== null) return;
    setBusyRun(release.run);
    setNotice(null);
    try {
      await setNativeReleaseMandatory(release.run, mandatory);
      setNotice({
        ok: true,
        text: isAr
          ? `التحديث ${releaseLabel(release)} (${release.channel === 'flutter' ? 'Flutter' : 'Native'}) الآن ${mandatory ? 'إجباري' : 'اختياري'}.`
          : `Update ${releaseLabel(release)} (${release.channel === 'flutter' ? 'Flutter' : 'Native'}) is now ${mandatory ? 'mandatory' : 'optional'}.`,
      });
      await load();
    } catch {
      setNotice({ ok: false, text: isAr ? 'تعذر تغيير حالة التحديث. حاول مرة أخرى.' : 'Unable to change this update. Please try again.' });
    } finally {
      setBusyRun(null);
    }
  };

  const channels: Array<{ id: 'flutter' | 'native'; title: string; hint: string }> = [
    {
      id: 'flutter',
      title: isAr ? 'قناة Flutter' : 'Flutter channel',
      hint: isAr
        ? 'النسخة التي تُثبَّت من روابط flutter-vX.Y.Z (الإصدار الذي تستخدمه الآن، مثل 3.2.0). التطبيق على هذه القناة يتلقى تنبيهات هذه القناة فقط.'
        : 'Builds installed from flutter-vX.Y.Z links (the app you use now, such as 3.2.0). An app on this channel only hears about this channel.',
    },
    {
      id: 'native',
      title: isAr ? 'قناة Native التجريبية' : 'Native test channel',
      hint: isAr
        ? 'النسخ التجريبية native-uat-N. التطبيق على هذه القناة يتلقى تنبيهات هذه القناة فقط.'
        : 'The native-uat-N test builds. An app on this channel only hears about this channel.',
    },
  ];
  const releaseLabel = (release: NativeRelease) =>
    release.channel === 'flutter' ? release.tag.replace('flutter-v', '') : `${isAr ? 'تشغيل' : 'run'} ${release.run}`;

  return (
    <section className="space-y-4" data-testid="admin-native-updates">
      <div>
        <h3 className="text-xl font-black text-slate-900 dark:text-white">{isAr ? 'تحديثات تطبيق الموبايل' : 'Mobile app updates'}</h3>
        <p className="mt-1 text-xs font-semibold text-slate-600 dark:text-slate-400">
          {isAr
            ? 'كل تحديث اختياري ما لم تحدده إجبارياً. التأخر مش سبب لإجبار حد على التحديث: مهما تخطى المستخدم من إصدارات، الاختياري يفضل اختياري ويتقفل عادي. الإجباري يمنع استخدام التطبيق حتى يتم التحديث.'
            : 'Each update is optional unless you mark it mandatory. Being behind is not a reason to force an update: however many releases a user has skipped, an optional one stays optional and can be dismissed. Mandatory blocks the app until it is updated.'}
        </p>
      </div>

      {notice && (
        <div className={`flex items-center gap-2 rounded-2xl border px-4 py-3 text-xs font-bold ${notice.ok ? 'border-emerald-500/30 bg-emerald-50 text-emerald-800 dark:bg-emerald-950/30 dark:text-emerald-200' : 'border-rose-500/30 bg-rose-50 text-rose-800 dark:bg-rose-950/30 dark:text-rose-200'}`}>
          {notice.ok ? <CheckCircle2 className="h-4 w-4 shrink-0 text-emerald-600" /> : <AlertTriangle className="h-4 w-4 shrink-0 text-rose-600" />}
          <span>{notice.text}</span>
        </div>
      )}

      {loading && releases.length === 0 ? (
        <div className="flex items-center gap-2 rounded-2xl border border-slate-200/90 dark:border-slate-800 bg-white dark:bg-slate-900/60 p-6 text-xs font-bold text-slate-600 dark:text-slate-400"><Loader2 className="h-4 w-4 animate-spin" />{isAr ? 'جاري التحميل...' : 'Loading...'}</div>
      ) : channels.map((group) => {
        const rows = releases.filter((release) => release.channel === group.id);
        return (
          <div key={group.id} className="space-y-2" data-testid={`native-channel-${group.id}`}>
            <div>
              <h4 className="text-sm font-black text-slate-900 dark:text-white">{group.title}</h4>
              <p className="text-[11px] font-medium text-slate-600 dark:text-slate-400">{group.hint}</p>
            </div>
            <div className="divide-y divide-slate-100 dark:divide-slate-800 rounded-2xl border border-slate-200/90 dark:border-slate-800 bg-white dark:bg-slate-900/60 shadow-xs">
              {rows.length === 0 ? (
                <div className="p-5 text-xs font-bold text-slate-600 dark:text-slate-400">{isAr ? 'لا توجد تحديثات بعد.' : 'No updates yet.'}</div>
              ) : rows.map((release) => (
                <div key={release.run} className="flex items-center justify-between gap-4 p-4" data-testid={`native-release-${release.run}`}>
                  <div className="min-w-0">
                    <div className="flex flex-wrap items-center gap-2">
                      <h4 className="font-black text-sm text-slate-900 dark:text-white">{isAr ? 'الإصدار' : 'Version'} {releaseLabel(release)}</h4>
                      <span className="rounded-full bg-slate-100 px-2 py-0.5 text-[10px] font-black text-slate-700 dark:bg-slate-800 dark:text-slate-200">{release.channel === 'flutter' ? 'Flutter' : 'Native'}</span>
                      <span className={`rounded-full px-2 py-0.5 text-[10px] font-black ${release.mandatory ? 'bg-rose-100 text-rose-800 dark:bg-rose-950/50 dark:text-rose-200' : 'bg-emerald-100 text-emerald-800 dark:bg-emerald-950/50 dark:text-emerald-200'}`}>
                        {release.mandatory ? (isAr ? 'إجباري' : 'Mandatory') : (isAr ? 'اختياري' : 'Optional')}
                      </span>
                      {release.backfilled && <span className="text-[10px] font-bold text-slate-500">{isAr ? 'قبل النظام الجديد' : 'before the new system'}</span>}
                    </div>
                    <p className="mt-0.5 text-[11px] font-medium text-slate-600 dark:text-slate-400">
                      {formatDate(release.releasedAt, isAr)}
                      {release.updatedBy && release.updatedBy !== 'rule' && release.updatedBy !== 'seed' ? ` · ${isAr ? 'عُدّل يدوياً' : 'changed by an admin'} ${formatDate(release.updatedAt, isAr)}` : ''}
                    </p>
                  </div>
                  <LiquidGlassSwitch
                    checked={release.mandatory}
                    onChange={(checked) => void toggle(release, checked)}
                    size="sm"
                    disabled={busyRun !== null}
                    ariaLabel={isAr ? `جعل التحديث ${releaseLabel(release)} (${group.title}) إجبارياً` : `Make update ${releaseLabel(release)} (${group.title}) mandatory`}
                  />
                </div>
              ))}
            </div>
          </div>
        );
      })}

      {audit.length > 0 && (
        <details className="rounded-2xl border border-slate-200/90 dark:border-slate-800 bg-white dark:bg-slate-900/60 p-4">
          <summary className="cursor-pointer text-xs font-black text-slate-900 dark:text-white">{isAr ? 'سجل التغييرات' : 'Change history'}</summary>
          <ul className="mt-3 space-y-1.5 text-[11px] font-medium text-slate-700 dark:text-slate-300">
            {audit.map((entry) => (
              <li key={entry.id}>
                {formatDate(entry.changedAt, isAr)} · {entry.tag} · {entry.oldMandatory === null ? '' : `${entry.oldMandatory ? (isAr ? 'إجباري' : 'mandatory') : (isAr ? 'اختياري' : 'optional')} → `}
                {entry.newMandatory ? (isAr ? 'إجباري' : 'mandatory') : (isAr ? 'اختياري' : 'optional')} · {entry.source === 'admin' ? (entry.changedByEmail || entry.changedBy || 'admin') : (entry.source === 'seed' ? (isAr ? 'سجل ابتدائي' : 'initial record') : (isAr ? 'القاعدة التلقائية' : 'automatic rule'))}
              </li>
            ))}
          </ul>
        </details>
      )}
    </section>
  );
}
