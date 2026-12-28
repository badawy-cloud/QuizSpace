import { describe, expect, it } from 'vitest';
import { cairoDayStartIso, gatewayKind, presentGatewayRequest, summariseGatewayRequests } from './gatewayMonitoring';

describe('gateway monitoring summary', () => {
  it('classifies kinds and gateway vs fallback with durations', () => {
    const rows = [
      { operation: 'cosmo_chat', provider: 'cosmo-gateway', model: 'agent-pool', status: 'success', latency_ms: 2000, created_at: '2026-12-28T18:20:00Z', user_id: 'abcdef123456' },
      { operation: 'extraction_text', provider: 'groq', model: 'x', status: 'success', latency_ms: 4000, created_at: '2026-12-28T18:21:00Z', user_id: 'u2' },
      { operation: 'generation', provider: 'cosmo-gateway', model: 'agent-pool', status: 'error', latency_ms: 9000, error_message: 'boom', created_at: '2026-12-28T18:22:00Z', user_id: 'u3' },
      { operation: 'solve_questions', provider: 'cosmo-gateway', model: 'agent-pool', status: 'success', latency_ms: 1000, created_at: '2026-12-28T18:23:00Z', user_id: 'u4' },
    ];
    const s = summariseGatewayRequests(rows);
    expect(s.total).toBe(4);
    expect(s.kinds).toEqual({ cosmo: 1, extract: 1, generate: 1, solve: 1, other: 0 });
    expect(s.gateway).toBe(3);
    expect(s.fallback).toBe(1);
    expect(s.successRate).toBe(75);
    expect(s.avgLatencyMs).toBe(4000);
    expect(s.p95LatencyMs).toBe(9000);
    const presented = presentGatewayRequest(rows[0]);
    expect(presented.source).toBe('agent-pool');
    expect(presented.uid).toBe('abcdef12…');
    expect(presented.error).toBeNull();
  });

  it('kind mapping and Cairo day start', () => {
    expect(gatewayKind('cosmo_deferred')).toBe('cosmo');
    expect(gatewayKind('extraction_job')).toBe('extract');
    // 20:39 Cairo (UTC+2) on 28 Dec -> day start 22:00 UTC on 27 Dec
    expect(cairoDayStartIso(new Date('2026-12-28T18:39:00Z'))).toBe('2026-12-27T22:00:00.000Z');
  });
});
