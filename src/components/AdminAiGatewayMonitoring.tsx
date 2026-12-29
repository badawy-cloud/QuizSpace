import React from 'react';
import { Activity, AlertTriangle, CheckCircle2, RefreshCw } from 'lucide-react';
import { fetchWithAuth } from '../lib/authFetch';
import { getApiUrl } from '../lib/origin';

type GatewayRequest = {
  createdAt: string; kind: string; operation: string; status: string;
  durationMs: number | null; source: string; provider: string; model: string | null;
  errorCategory: string | null; error: string | null; uid: string | null;
};
type Snapshot = {
  generatedAt: string; since: string; days: number;
  gateway: { ok: boolean; version: string | null; poolConcurrency: number | null; enabled: boolean };
  summary: {
    total: number; kinds: Record<string, number>; success: number; failure: number;
    successRate: number | null; failureRate: number | null; gateway: number; fallback: number;
    fallbackRate: number | null; avgLatencyMs: number | null; p95LatencyMs: number | null;
  };
  requests: GatewayRequest[];
};

const KIND_LABELS: Record<string, [string, string]> = {
  cosmo: ['كوزمو', 'Cosmo'], extract: ['استخراج', 'Extract'], generate: ['توليد', 'Generate'],
  solve: ['حل أسئلة', 'Solve'], other: ['أخرى', 'Other'],
};

function fmtDuration(ms: number | null): string {
  if (ms == null) return '—';
  if (ms < 1000) return `${ms}ms`;
  return `${(ms / 1000).toFixed(1)}s`;
}

export default function AdminAiGatewayMonitoring({ lang, showLog = true }: { lang: 'ar' | 'en'; showLog?: boolean }) {
  const isAr = lang === 'ar';
  const [snapshot, setSnapshot] = React.useState<Snapshot | null>(null);
  const [busy, setBusy] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);
  const [kindFilter, setKindFilter] = React.useState('all');
  const [statusFilter, setStatusFilter] = React.useState('all');
  const [search, setSearch] = React.useState('');

  const load = React.useCallback(async () => {
    setBusy(true); setError(null);
    try {
      const response = await fetchWithAuth(getApiUrl('/api/ai/admin/gateway-monitoring'), {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ days: 1 }),
      });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      setSnapshot(await response.json() as Snapshot);
    } catch (e) {
      console.error('gateway monitoring load failed', e);
      setError(isAr ? 'تعذر تحميل مراقبة البوابة. أعد المحاولة.' : 'Could not load gateway monitoring. Try again.');
    } finally { setBusy(false); }
  }, [isAr]);

  React.useEffect(() => { void load(); }, [load]);

  const requests = (snapshot?.requests || []).filter(r =>
    (kindFilter === 'all' || r.kind === kindFilter) &&
    (statusFilter === 'all' || r.status === statusFilter) &&
    (!search || `${r.operation} ${r.provider} ${r.model || ''} ${r.uid || ''} ${r.error || ''}`.toLowerCase().includes(search.toLowerCase())),
  );
  const s = snapshot?.summary;
  const card = 'p-5 rounded-2xl border border-slate-200/90 dark:border-slate-800 bg-white dark:bg-slate-900/60';
  const label = 'text-xs font-bold text-slate-600 dark:text-slate-400';
  const value = 'text-2xl font-black text-slate-900 dark:text-white mt-1 tabular-nums';

  return (
    <div className="space-y-4" dir={isAr ? 'rtl' : 'ltr'}>
      <div className="flex items-center justify-between">
        <div>
          <h4 className="text-base font-black text-slate-900 dark:text-white flex items-center gap-2">
            <Activity className="w-4 h-4 text-[#007472] dark:text-[#2AC3BB]" />
            {isAr ? 'بوابة الايجنتات' : 'Agent Gateway'}
          </h4>
          <p className="mt-1 text-xs font-semibold text-slate-600 dark:text-slate-400">
            {snapshot
              ? `${isAr ? 'منذ بداية اليوم بتوقيت القاهرة' : 'Since Cairo midnight'} · ${snapshot.gateway.version || '—'}`
              : (isAr ? 'جارٍ التحميل…' : 'Loading…')}
          </p>
        </div>
        <button type="button" onClick={() => void load()} disabled={busy}
          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl border border-slate-200 dark:border-slate-700 text-xs font-black text-[#007472] dark:text-[#2AC3BB] cursor-pointer">
          <RefreshCw className={`w-3.5 h-3.5 ${busy ? 'animate-spin' : ''}`} />
          {isAr ? 'تحديث' : 'Refresh'}
        </button>
      </div>

      {error && (
        <div className="p-4 rounded-xl border border-rose-200 dark:border-rose-900/50 bg-rose-50/80 dark:bg-rose-950/20 text-rose-700 dark:text-rose-300 text-xs font-semibold flex items-center gap-2">
          <AlertTriangle className="w-4 h-4" /> {error}
        </div>
      )}

      {snapshot && s && (
        <>
          <div className="grid grid-cols-2 sm:grid-cols-4 gap-4">
            <div className={card}>
              <p className={label}>{isAr ? 'حالة البوابة' : 'Gateway'}</p>
              <h5 className={`${value} flex items-center gap-2`}>
                {snapshot.gateway.ok
                  ? <CheckCircle2 className="w-6 h-6 text-emerald-500" />
                  : <AlertTriangle className="w-6 h-6 text-rose-500" />}
                {snapshot.gateway.ok ? (isAr ? 'شغالة' : 'Live') : (isAr ? 'مش بترد' : 'Down')}
              </h5>
              <p className="text-xs font-semibold text-slate-500 mt-1">
                {isAr ? `ايجنتات متوازية: ${snapshot.gateway.poolConcurrency ?? '—'}` : `Parallel agents: ${snapshot.gateway.poolConcurrency ?? '—'}`}
              </p>
            </div>
            <div className={card}><p className={label}>{isAr ? 'طلبات النهاردة' : 'Requests today'}</p><h5 className={value}>{s.total}</h5>
              <p className="text-xs font-semibold text-slate-500 mt-1">{Object.entries(s.kinds).map(([k, n]) => `${KIND_LABELS[k]?.[isAr ? 0 : 1] || k}: ${n}`).join(' · ')}</p></div>
            <div className={card}><p className={label}>{isAr ? 'نجاح / فشل' : 'Success / failure'}</p>
              <h5 className={value}>{s.successRate ?? '—'}% <span className="text-sm text-slate-500">/ {s.failureRate ?? '—'}%</span></h5>
              <p className="text-xs font-semibold text-slate-500 mt-1">{s.success} ✓ · {s.failure} ✗</p></div>
            <div className={card}><p className={label}>{isAr ? 'مدة الطلب (متوسط / p95)' : 'Duration (avg / p95)'}</p>
              <h5 className={value}>{fmtDuration(s.avgLatencyMs)} <span className="text-sm text-slate-500">/ {fmtDuration(s.p95LatencyMs)}</span></h5>
              <p className="text-xs font-semibold text-slate-500 mt-1">{isAr ? `عبر البوابة ${s.gateway} · احتياطي ${s.fallback} (${s.fallbackRate ?? '—'}%)` : `Gateway ${s.gateway} · fallback ${s.fallback} (${s.fallbackRate ?? '—'}%)`}</p></div>
          </div>

          {showLog && (
            <div className="overflow-hidden rounded-2xl border border-slate-200/90 dark:border-slate-800 bg-white dark:bg-slate-900/60">
              <div className="flex flex-wrap items-center gap-2 p-3 border-b border-slate-200 dark:border-slate-800">
                <span className="text-xs font-black text-slate-900 dark:text-white">{isAr ? 'سجل طلبات البوابة' : 'Gateway request log'}</span>
                <select value={kindFilter} onChange={e => setKindFilter(e.target.value)} className="text-xs font-bold rounded-lg border border-slate-200 dark:border-slate-700 bg-transparent px-2 py-1">
                  <option value="all">{isAr ? 'كل الأنواع' : 'All kinds'}</option>
                  {Object.entries(KIND_LABELS).map(([k, l]) => <option key={k} value={k}>{l[isAr ? 0 : 1]}</option>)}
                </select>
                <select value={statusFilter} onChange={e => setStatusFilter(e.target.value)} className="text-xs font-bold rounded-lg border border-slate-200 dark:border-slate-700 bg-transparent px-2 py-1">
                  <option value="all">{isAr ? 'كل الحالات' : 'All statuses'}</option>
                  <option value="success">{isAr ? 'ناجح' : 'Success'}</option>
                  <option value="error">{isAr ? 'فاشل' : 'Error'}</option>
                  <option value="started">{isAr ? 'بدأ' : 'Started'}</option>
                </select>
                <input value={search} onChange={e => setSearch(e.target.value)} placeholder={isAr ? 'ابحث برقم/عملية/مزود…' : 'Search id/operation/provider…'}
                  className="text-xs font-semibold rounded-lg border border-slate-200 dark:border-slate-700 bg-transparent px-2 py-1 min-w-40" />
              </div>
              <div className="overflow-x-auto">
                <table className="w-full text-xs text-start">
                  <thead className="bg-slate-100/80 dark:bg-slate-800/80 text-slate-700 dark:text-slate-300 font-black border-b border-slate-200 dark:border-slate-800">
                    <tr>
                      <th className="px-4 py-3 text-start">{isAr ? 'الوقت (القاهرة)' : 'Time (Cairo)'}</th>
                      <th className="px-4 py-3 text-start">{isAr ? 'النوع' : 'Kind'}</th>
                      <th className="px-4 py-3 text-start">{isAr ? 'المصدر' : 'Source'}</th>
                      <th className="px-4 py-3 text-start">{isAr ? 'الحالة' : 'Status'}</th>
                      <th className="px-4 py-3 text-start">{isAr ? 'المدة' : 'Duration'}</th>
                      <th className="px-4 py-3 text-start">UID</th>
                      <th className="px-4 py-3 text-start">{isAr ? 'سبب الخطأ' : 'Error'}</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-100 dark:divide-slate-800 font-medium">
                    {requests.length === 0 ? (
                      <tr><td colSpan={7} className="text-center py-8 text-slate-500 font-bold">{isAr ? 'لا توجد طلبات مطابقة النهاردة.' : 'No matching requests today.'}</td></tr>
                    ) : requests.map((r, i) => (
                      <tr key={`${r.createdAt}-${i}`} className="hover:bg-slate-50/50 dark:hover:bg-slate-800/40">
                        <td className="px-4 py-3 text-slate-600 dark:text-slate-300 tabular-nums">
                          {new Date(r.createdAt).toLocaleString(isAr ? 'ar-EG-u-nu-latn' : 'en-GB', { timeZone: 'Africa/Cairo', hour: '2-digit', minute: '2-digit', second: '2-digit', day: '2-digit', month: '2-digit' })}
                        </td>
                        <td className="px-4 py-3 font-bold text-slate-900 dark:text-white">{KIND_LABELS[r.kind]?.[isAr ? 0 : 1] || r.kind}<span className="block text-[11px] font-semibold text-slate-500">{r.operation}</span></td>
                        <td className="px-4 py-3 text-slate-600 dark:text-slate-300">{r.source === 'agent-pool' ? (isAr ? 'ايجنت البوابة' : 'Agent pool') : `${r.provider}${r.model ? ` · ${r.model}` : ''}`}</td>
                        <td className="px-4 py-3"><span className={`px-2 py-0.5 rounded text-xs font-black ${r.status === 'success' ? 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300' : 'bg-rose-500/15 text-rose-700 dark:text-rose-300'}`}>{r.status === 'success' ? 'OK' : r.status === 'started' ? 'START' : 'ERR'}</span></td>
                        <td className="px-4 py-3 font-mono text-slate-600 dark:text-slate-400 tabular-nums">{fmtDuration(r.durationMs)}</td>
                        <td className="px-4 py-3 font-mono text-slate-500">{r.uid || '—'}</td>
                        <td className="px-4 py-3 text-rose-600 dark:text-rose-300 max-w-56 truncate" title={r.error || ''}>{r.errorCategory || r.error || '—'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>
          )}
        </>
      )}
    </div>
  );
}
