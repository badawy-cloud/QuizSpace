import React from 'react';
import { Activity, AlertTriangle, CheckCircle2, Cpu, RefreshCw } from 'lucide-react';
import { fetchWithAuth } from '../lib/authFetch';
import { getApiUrl } from '../lib/origin';
import {
  capabilityLabel,
  clipText,
  failureClasses,
  failureLabel,
  providerErrorDetail,
  formatAgo,
  formatLatency,
  formatPercent,
  formatUntil,
  modelState,
  probeStateClasses,
  probeStateLabel,
  modelStateClasses,
  modelStateLabel,
  normalizeSnapshot,
  parseHttpStatus,
  secondsUntil,
  tierLabel,
  type AiModelHealth,
  type AiModelHealthSnapshot,
  type AiProviderProbe,
} from '../lib/aiModelMonitoring';

type Props = { lang: 'ar' | 'en' };

/**
 * Which model actually answered each AI request, whether it is healthy right now, and - when it is not - the exact
 * cause the provider returned. Reads one admin-only snapshot from the worker; nothing here can see a key.
 */
export default function AdminAiModelHealth({ lang }: Props) {
  const isAr = lang === 'ar';
  const [snapshot, setSnapshot] = React.useState<AiModelHealthSnapshot | null>(null);
  const [busy, setBusy] = React.useState(false);
  const [probing, setProbing] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);
  const [now, setNow] = React.useState(() => Date.now());

  const request = React.useCallback(async (probeNow: boolean) => {
    const response = await fetchWithAuth(getApiUrl('/api/ai/admin/model-health'), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(probeNow ? { probeNow: true } : {}),
    });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    return response.json();
  }, []);

  const load = React.useCallback(async () => {
    setBusy(true);
    setError(null);
    try {
      const payload = await request(false);
      setSnapshot(normalizeSnapshot(payload));
      setNow(Date.now());
    } catch (loadError) {
      console.error('Failed to load AI model health:', loadError);
      setError(isAr ? 'تعذر تحميل صحة الموديلات. أعد المحاولة.' : 'Could not load model health. Try again.');
    } finally {
      setBusy(false);
    }
  }, [isAr, request]);

  const probeNow = React.useCallback(async () => {
    setProbing(true);
    setError(null);
    try {
      const payload = await request(true);
      setSnapshot(normalizeSnapshot(payload));
      setNow(Date.now());
    } catch (probeError) {
      console.error('Failed to probe providers:', probeError);
      setError(isAr ? 'تعذر فحص المزوّدين الآن.' : 'Could not probe the providers now.');
    } finally {
      setProbing(false);
    }
  }, [isAr, request]);

  React.useEffect(() => { void load(); }, [load]);
  React.useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 30_000);
    return () => window.clearInterval(timer);
  }, []);

  const models = snapshot?.models || [];
  const probes = snapshot?.probes || [];
  const probeByProvider = new Map(probes.map(probe => [probe.provider, probe]));
  const failures = snapshot?.failures || [];
  const attempts = snapshot?.attempts || [];
  const totals = snapshot?.totals || { attempts: 0, successes: 0, failures: 0 };

  return (
    <section className="space-y-4" dir={isAr ? 'rtl' : 'ltr'}>
      <div className="rounded-2xl border border-slate-200/90 dark:border-slate-800 bg-white dark:bg-slate-900/60 p-5">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex items-center gap-3">
            <span className="w-10 h-10 rounded-xl bg-[#007472]/12 text-[#007472] dark:text-[#2AC3BB] flex items-center justify-center">
              <Cpu className="w-5 h-5" />
            </span>
            <div>
              <h4 className="text-sm font-black text-slate-900 dark:text-white">
                {isAr ? 'صحة الموديلات المستخدمة' : 'Model health'}
              </h4>
              <p className="mt-0.5 text-xs font-semibold text-slate-600 dark:text-slate-400">
                {isAr
                  ? `كل محاولة مسجّلة باسم الموديل الذي ردّ فعلاً · آخر ${snapshot?.windowHours ?? 24} ساعة`
                  : `Every attempt recorded with the model that actually answered · last ${snapshot?.windowHours ?? 24}h`}
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={() => void load()}
            disabled={busy}
            className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl border border-slate-200 dark:border-slate-700 text-xs font-black text-[#007472] dark:text-[#2AC3BB] hover:bg-slate-50 dark:hover:bg-slate-800 transition cursor-pointer"
          >
            <RefreshCw className={`w-3.5 h-3.5 ${busy ? 'animate-spin' : ''}`} />
            <span>{isAr ? 'تحديث' : 'Refresh'}</span>
          </button>
        </div>

        <div className="mt-4 grid grid-cols-3 gap-3">
          {[
            { label: isAr ? 'محاولات' : 'Attempts', value: totals.attempts, tone: 'text-slate-900 dark:text-white' },
            { label: isAr ? 'نجحت' : 'Succeeded', value: totals.successes, tone: 'text-emerald-600 dark:text-emerald-400' },
            { label: isAr ? 'فشلت' : 'Failed', value: totals.failures, tone: 'text-rose-600 dark:text-rose-400' },
          ].map(stat => (
            <div key={stat.label} className="rounded-xl border border-slate-200/70 dark:border-slate-800 px-3 py-2">
              <p className="text-xs font-bold text-slate-600 dark:text-slate-400">{stat.label}</p>
              <p className={`mt-0.5 text-xl font-black tabular-nums ${stat.tone}`}>{stat.value}</p>
            </div>
          ))}
        </div>
      </div>

      {error && (
        <div className="flex items-center justify-between gap-3 rounded-xl border border-rose-200 dark:border-rose-900/50 bg-rose-50/80 dark:bg-rose-950/20 px-4 py-3 text-xs font-semibold text-rose-700 dark:text-rose-300">
          <span>{error}</span>
          <button type="button" onClick={() => void load()} className="px-2.5 py-1 rounded-lg bg-rose-600 text-white font-bold hover:bg-rose-700 transition cursor-pointer">
            {isAr ? 'إعادة المحاولة' : 'Retry'}
          </button>
        </div>
      )}

      {!snapshot && !error && (
        <div className="rounded-2xl border border-slate-200/90 dark:border-slate-800 bg-white dark:bg-slate-900/60 p-6 text-center text-xs font-bold text-slate-500 dark:text-slate-400">
          {isAr ? 'جاري تحميل صحة الموديلات…' : 'Loading model health…'}
        </div>
      )}

      <div className="overflow-hidden rounded-2xl border border-slate-200/90 dark:border-slate-800 bg-white dark:bg-slate-900/60">
        <div className="flex flex-wrap items-center justify-between gap-3 px-5 py-3 border-b border-slate-200 dark:border-slate-800">
          <div>
            <h4 className="text-sm font-black text-slate-900 dark:text-white">{isAr ? 'فحص المزوّدين' : 'Provider probe'}</h4>
            <p className="mt-0.5 text-xs font-semibold text-slate-600 dark:text-slate-400">
              {isAr
                ? 'طلب صغير جداً لكل مزود على مؤقت. المزود الذي لا يرد يُوقف مؤقتاً فيتخطاه كل طلب، ويُعاد فحصه حتى يعود.'
                : 'One tiny request per provider on a timer. A provider that does not answer is parked so every request skips it, and is re-probed until it returns.'}
            </p>
          </div>
          <button
            type="button"
            onClick={() => void probeNow()}
            disabled={probing}
            className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl border border-slate-200 dark:border-slate-700 text-xs font-black text-[#007472] dark:text-[#2AC3BB] hover:bg-slate-50 dark:hover:bg-slate-800 transition cursor-pointer disabled:opacity-60"
          >
            <RefreshCw className={`w-3.5 h-3.5 ${probing ? 'animate-spin' : ''}`} />
            <span>{isAr ? 'افحص الآن' : 'Probe now'}</span>
          </button>
        </div>
        <div className="overflow-x-auto">
          <table className="w-full text-xs text-start" dir={isAr ? 'rtl' : 'ltr'}>
            <thead className="bg-slate-100/80 dark:bg-slate-800/80 text-slate-700 dark:text-slate-300 font-black uppercase text-xs border-b border-slate-200 dark:border-slate-800">
              <tr>
                <th className="px-4 py-3 text-start">{isAr ? 'المزود' : 'Provider'}</th>
                <th className="px-4 py-3 text-start">{isAr ? 'الحالة' : 'State'}</th>
                <th className="px-4 py-3 text-start">{isAr ? 'آخر فحص' : 'Last check'}</th>
                <th className="px-4 py-3 text-start">{isAr ? 'الزمن' : 'Latency'}</th>
                <th className="px-4 py-3 text-start">{isAr ? 'الفحص القادم' : 'Next probe'}</th>
                <th className="px-4 py-3 text-start">{isAr ? 'آخر خطأ' : 'Last error'}</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100 dark:divide-slate-800 font-medium">
              {probes.length === 0 ? (
                <tr>
                  <td colSpan={6} className="text-center py-6 text-slate-500 font-bold">
                    {isAr ? 'لا توجد حالة فحص بعد.' : 'No probe state yet.'}
                  </td>
                </tr>
              ) : probes.map(probe => {
                const detail = probe.error ? providerErrorDetail(probe.error.message) : null;
                return (
                <tr key={probe.provider} className="hover:bg-slate-50/50 dark:hover:bg-slate-800/40">
                  <td className="px-4 py-2.5 font-bold text-slate-900 dark:text-white">{probe.provider}</td>
                  <td className="px-4 py-2.5">
                    <span className={`px-2 py-0.5 rounded text-xs font-black ${probeStateClasses(probe.status)}`}>
                      {probeStateLabel(probe.status, isAr)}
                    </span>
                  </td>
                  <td className="px-4 py-2.5 text-slate-500" title={probe.lastCheckedAt || ''}>{formatAgo(probe.lastCheckedAt, now, isAr)}</td>
                  <td className="px-4 py-2.5 font-mono text-slate-600 dark:text-slate-400 tabular-nums">{formatLatency(probe.latencyMs)}</td>
                  <td className="px-4 py-2.5 text-slate-600 dark:text-slate-300" title={probe.nextProbeAt || ''}>{formatUntil(probe.nextProbeAt, now, isAr)}</td>
                  <td className="px-4 py-2.5 text-slate-600 dark:text-slate-300">
                    {probe.error ? (
                      <span title={`${probe.error.message}${probe.error.at ? ` (${probe.error.at})` : ''}`}>
                        {probe.error.code ? `HTTP ${probe.error.code} · ` : ''}
                        {detail?.code ? `${detail.code} · ` : ''}
                        {detail?.text ? clipText(detail.text) : failureLabel(probe.error.category, isAr)}
                        {probe.consecutiveFailures > 1 ? ` · ×${probe.consecutiveFailures}` : ''}
                      </span>
                    ) : '—'}
                  </td>
                </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </div>

      {models.length > 0 && (
        <div className="grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-4 gap-3">
          {models.map(model => (
            <ModelTile
              key={model.key}
              model={model}
              probe={probeByProvider.get(model.provider)}
              coolingDown={snapshot?.coolingDown || {}}
              now={now}
              isAr={isAr}
            />
          ))}
        </div>
      )}

      <div className="overflow-hidden rounded-2xl border border-slate-200/90 dark:border-slate-800 bg-white dark:bg-slate-900/60">
        <div className="flex items-center justify-between px-5 py-3 border-b border-slate-200 dark:border-slate-800">
          <h4 className="text-sm font-black text-slate-900 dark:text-white">{isAr ? 'أسباب الفشل' : 'Failure causes'}</h4>
          <span className="text-xs font-bold text-slate-500 dark:text-slate-400">
            {failures.length ? (isAr ? `${failures.length} سبب مسجّل` : `${failures.length} recorded`) : (isAr ? 'لا أخطاء' : 'No errors')}
          </span>
        </div>
        {failures.length === 0 ? (
          <div className="flex items-center gap-2 px-5 py-4 text-xs font-bold text-emerald-700 dark:text-emerald-400">
            <CheckCircle2 className="w-4 h-4" />
            <span>{isAr ? 'كل المحاولات المسجّلة في هذه الفترة نجحت.' : 'Every recorded attempt in this window succeeded.'}</span>
          </div>
        ) : (
          <ul className="divide-y divide-slate-100 dark:divide-slate-800">
            {failures.slice(0, 8).map((cause, index) => (
              <li key={`${cause.provider}-${cause.model}-${cause.category}-${cause.httpStatus ?? 'none'}-${index}`} className="px-5 py-3">
                <div className="flex flex-wrap items-center gap-2">
                  <span className={`px-2 py-0.5 rounded text-xs font-black ${failureClasses(cause.category)}`}>
                    {failureLabel(cause.category, isAr)}
                  </span>
                  {cause.httpStatus !== null && (
                    <span className="px-1.5 py-0.5 rounded bg-slate-900/85 text-white text-xs font-black tabular-nums">HTTP {cause.httpStatus}</span>
                  )}
                  <span className="text-xs font-black text-slate-900 dark:text-white">{cause.provider}</span>
                  <span className="text-xs font-mono text-slate-500 dark:text-slate-400">{cause.model}</span>
                  <span className="ms-auto text-xs font-black text-rose-600 dark:text-rose-400 tabular-nums">×{cause.count}</span>
                  <span className="text-xs font-semibold text-slate-500 dark:text-slate-400" title={cause.lastSeenAt}>{formatAgo(cause.lastSeenAt, now, isAr)}</span>
                </div>
                {cause.message && (
                  <p className="mt-1 text-xs font-mono text-slate-600 dark:text-slate-400 break-words line-clamp-2" title={cause.message}>
                    {cause.message}
                  </p>
                )}
              </li>
            ))}
          </ul>
        )}
      </div>

      <div className="overflow-hidden rounded-2xl border border-slate-200/90 dark:border-slate-800 bg-white dark:bg-slate-900/60">
        <div className="flex items-center justify-between px-5 py-3 border-b border-slate-200 dark:border-slate-800">
          <h4 className="text-sm font-black text-slate-900 dark:text-white">{isAr ? 'آخر الطلبات وموديلها' : 'Latest requests and their model'}</h4>
          <span className="inline-flex items-center gap-1 text-xs font-bold text-slate-500 dark:text-slate-400">
            <Activity className="w-3.5 h-3.5" />
            {isAr ? `آخر ${attempts.length}` : `latest ${attempts.length}`}
          </span>
        </div>
        <div className="overflow-x-auto">
          <table className="w-full text-xs text-start" dir={isAr ? 'rtl' : 'ltr'}>
            <thead className="bg-slate-100/80 dark:bg-slate-800/80 text-slate-700 dark:text-slate-300 font-black uppercase text-xs border-b border-slate-200 dark:border-slate-800">
              <tr>
                <th className="px-4 py-3 text-start">{isAr ? 'الوقت' : 'Time'}</th>
                <th className="px-4 py-3 text-start">{isAr ? 'المزود' : 'Provider'}</th>
                <th className="px-4 py-3 text-start">{isAr ? 'الموديل' : 'Model'}</th>
                <th className="px-4 py-3 text-start">{isAr ? 'الحالة' : 'Status'}</th>
                <th className="px-4 py-3 text-start">{isAr ? 'الزمن' : 'Latency'}</th>
                <th className="px-4 py-3 text-start">{isAr ? 'السبب' : 'Cause'}</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100 dark:divide-slate-800 font-medium">
              {attempts.length === 0 ? (
                <tr>
                  <td colSpan={6} className="text-center py-6 text-slate-500 font-bold">
                    {isAr ? 'لا توجد محاولات مسجّلة بعد.' : 'No attempts recorded yet.'}
                  </td>
                </tr>
              ) : (
                attempts.map((attempt, index) => {
                  const status = parseHttpStatus(attempt.message);
                  const detail = attempt.status === 'success' ? null : providerErrorDetail(attempt.message);
                  return (
                    <tr key={`${attempt.createdAt}-${attempt.model}-${index}`} className="hover:bg-slate-50/50 dark:hover:bg-slate-800/40">
                      <td className="px-4 py-2.5 text-slate-500" title={attempt.createdAt}>{formatAgo(attempt.createdAt, now, isAr)}</td>
                      <td className="px-4 py-2.5 font-bold text-slate-900 dark:text-white">{attempt.provider}</td>
                      <td className="px-4 py-2.5 font-mono text-slate-600 dark:text-slate-300">{attempt.model}</td>
                      <td className="px-4 py-2.5">
                        <span className={`px-2 py-0.5 rounded text-xs font-black ${attempt.status === 'success' ? 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300' : 'bg-rose-500/15 text-rose-700 dark:text-rose-300'}`}>
                          {attempt.status === 'success' ? 'OK' : 'ERR'}
                        </span>
                      </td>
                      <td className="px-4 py-2.5 font-mono text-slate-600 dark:text-slate-400 tabular-nums">{formatLatency(attempt.latencyMs)}</td>
                      <td className="px-4 py-2.5 text-slate-600 dark:text-slate-300">
                        {attempt.status === 'success' ? (
                          '—'
                        ) : (
                          <span title={attempt.message || ''}>
                            {status ? `HTTP ${status} · ` : ''}
                            {detail?.code ? `${detail.code} · ` : ''}
                            {detail?.text ? clipText(detail.text) : failureLabel(attempt.errorCategory, isAr)}
                          </span>
                        )}
                      </td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
      </div>
    </section>
  );
}

function ModelTile({ model, probe, coolingDown, now, isAr }: { model: AiModelHealth; probe?: AiProviderProbe; coolingDown: Record<string, number>; now: number; isAr: boolean }) {
  const shared = probe?.status === 'parked' ? 'cooling' as const : probe?.status === 'unconfigured' ? 'no-key' as const : null;
  const state = shared || modelState(model, coolingDown, now);
  const coolingFor = secondsUntil(coolingDown?.[model.provider], now);
  return (
    <div className="rounded-2xl border border-slate-200/90 dark:border-slate-800 bg-white dark:bg-slate-900/60 p-4 space-y-2">
      <div className="flex items-center justify-between gap-2">
        <span className="text-sm font-black text-slate-900 dark:text-white">{model.provider}</span>
        <span className={`px-2 py-0.5 rounded text-xs font-black ${modelStateClasses(state)}`}>
          {modelStateLabel(state, isAr)}
        </span>
      </div>
      <p className="text-xs font-mono text-slate-500 dark:text-slate-400 truncate" title={model.model}>{model.model}</p>
      <div className="flex flex-wrap items-center gap-1.5">
        <span className="px-1.5 py-0.5 rounded bg-slate-500/10 text-slate-600 dark:text-slate-300 text-xs font-black">{tierLabel(model.tier, isAr)}</span>
        {model.capabilities.map(capability => (
          <span key={capability} className="px-1.5 py-0.5 rounded bg-slate-500/10 text-slate-600 dark:text-slate-300 text-xs font-bold">
            {capabilityLabel(capability, isAr)}
          </span>
        ))}
      </div>
      <div className="grid grid-cols-3 gap-1 pt-1 text-center">
        <div>
          <p className="text-xs font-bold text-slate-500 dark:text-slate-400">{isAr ? 'طلبات' : 'Requests'}</p>
          <p className="text-sm font-black text-slate-900 dark:text-white tabular-nums">{model.attempts}</p>
        </div>
        <div>
          <p className="text-xs font-bold text-slate-500 dark:text-slate-400">{isAr ? 'نجاح' : 'Success'}</p>
          <p className="text-sm font-black text-emerald-600 dark:text-emerald-400 tabular-nums">{formatPercent(model.successRate)}</p>
        </div>
        <div>
          <p className="text-xs font-bold text-slate-500 dark:text-slate-400">{isAr ? 'الزمن' : 'Latency'}</p>
          <p className="text-sm font-black text-slate-900 dark:text-white tabular-nums">{formatLatency(model.avgLatencyMs)}</p>
        </div>
      </div>
      {state === 'cooling' && (
        <p className="flex items-center gap-1 text-xs font-bold text-sky-700 dark:text-sky-300">
          <AlertTriangle className="w-3.5 h-3.5" />
          {probe?.status === 'parked'
            ? (isAr ? `موقوف مؤقتاً · الفحص القادم ${formatUntil(probe.nextProbeAt, now, isAr)}` : `Parked · next probe ${formatUntil(probe.nextProbeAt, now, isAr)}`)
            : (isAr ? `متوقف ${coolingFor} ثانية بعد رفض المزود` : `Paused ${coolingFor}s after the provider refused`)}
        </p>
      )}
      {model.lastError && state !== 'cooling' && (
        <p className="text-xs font-semibold text-rose-600 dark:text-rose-400 line-clamp-2" title={model.lastError.message}>
          {failureLabel(model.lastError.category, isAr)}
          {model.lastError.httpStatus ? ` · HTTP ${model.lastError.httpStatus}` : ''}
          {' · '}
          {formatAgo(model.lastError.at, now, isAr)}
        </p>
      )}
      {state === 'no-key' && (
        <p className="text-xs font-semibold text-slate-500 dark:text-slate-400">
          {isAr ? 'لا يوجد مفتاح لهذا المزود، فلا يدخل السلسلة.' : 'No key for this provider, so it is not in the chain.'}
        </p>
      )}
    </div>
  );
}
