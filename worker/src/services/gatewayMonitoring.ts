export type GatewayRequestRow = {
  operation?: string | null;
  provider?: string | null;
  model?: string | null;
  status?: string | null;
  latency_ms?: number | null;
  error_category?: string | null;
  error_message?: string | null;
  created_at?: string | null;
  user_id?: string | null;
};

export type GatewayKind = 'cosmo' | 'extract' | 'generate' | 'solve' | 'other';

export function gatewayKind(operation: string): GatewayKind {
  const op = operation.toLowerCase();
  if (op.startsWith('cosmo') || op === 'explain' || op === 'answer_review') return 'cosmo';
  if (op.includes('extract')) return 'extract';
  if (op.includes('generat') || op === 'quiz_title') return 'generate';
  if (op.includes('solve')) return 'solve';
  return 'other';
}

export function isGatewaySource(provider: string): boolean {
  return provider === 'cosmo-gateway';
}

function percentile(values: number[], p: number): number | null {
  if (!values.length) return null;
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.ceil((p / 100) * sorted.length) - 1)];
}

function trunc(value: string | null | undefined, n = 8): string | null {
  if (!value) return null;
  return value.length > n ? `${value.slice(0, n)}…` : value;
}

/** Cairo midnight (Africa/Cairo) as UTC ISO, for "today" counters. */
export function cairoDayStartIso(now = new Date()): string {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false,
  }).formatToParts(now);
  const get = (t: string) => Number(parts.find(p => p.type === t)?.value || 0);
  const cairoAsUtc = Date.UTC(get('year'), get('month') - 1, get('day'), get('hour') % 24, get('minute'), get('second'));
  const offsetMs = cairoAsUtc - now.getTime();
  const midnightCairoAsUtc = Date.UTC(get('year'), get('month') - 1, get('day'));
  return new Date(midnightCairoAsUtc - offsetMs).toISOString();
}

export function summariseGatewayRequests(rows: GatewayRequestRow[]) {
  const kinds: Record<GatewayKind, number> = { cosmo: 0, extract: 0, generate: 0, solve: 0, other: 0 };
  let success = 0, failure = 0, gateway = 0, fallback = 0;
  const latencies: number[] = [];
  for (const row of rows) {
    // Start rows are evidence a request arrived, not a completed request:
    // keep them visible in the table without inflating counts/failures.
    if ((row.status === 'started' || row.operation === 'generate_stream_start')
      && !(row.error_message || '').includes('terminal_fallback')) continue;
    kinds[gatewayKind(row.operation || '')] += 1;
    if (row.status === 'success' || (row.error_message || '').includes('terminal_fallback operation=generate_questions status=success')) success += 1; else failure += 1;
    if (isGatewaySource(row.provider || '')) gateway += 1; else fallback += 1;
    if (typeof row.latency_ms === 'number' && row.latency_ms > 0) latencies.push(row.latency_ms);
  }
  const total = success + failure;
  return {
    total,
    kinds,
    success,
    failure,
    successRate: total ? Math.round((success / total) * 100) : null,
    failureRate: total ? Math.round((failure / total) * 100) : null,
    gateway,
    fallback,
    fallbackRate: total ? Math.round((fallback / total) * 100) : null,
    avgLatencyMs: latencies.length ? Math.round(latencies.reduce((a, b) => a + b, 0) / latencies.length) : null,
    p95LatencyMs: percentile(latencies, 95),
  };
}

export function presentGatewayRequest(row: GatewayRequestRow) {
  const provider = row.provider || 'unknown';
  return {
    createdAt: row.created_at || '',
    kind: gatewayKind(row.operation || ''),
    operation: row.operation || 'unknown',
    status: (row.error_message || '').includes('terminal_fallback')
      ? ((row.error_message || '').includes('status=success') ? 'success' : 'error')
      : row.status === 'success' ? 'success' : row.status === 'started' ? 'started' : 'error',
    durationMs: typeof row.latency_ms === 'number' ? row.latency_ms : null,
    source: isGatewaySource(provider) ? 'agent-pool' : 'fallback',
    provider,
    model: row.model || null,
    errorCategory: row.error_category || null,
    // Completion rows carry request_id/raw/dropped evidence in error_message;
    // hiding it on success made the start row findable and completion invisible.
    error: (row.error_message || null)?.slice(0, 240) ?? null,
    uid: trunc(row.user_id),
  };
}
