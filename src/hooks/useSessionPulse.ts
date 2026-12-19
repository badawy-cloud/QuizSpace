import { useEffect } from 'react';
import { registerPulseCheck, type PulseCheck } from '../lib/sessionPulse';

/**
 * Runs a check on the shared session heartbeat (src/lib/sessionPulse.ts) instead of on its own
 * timer, so the suspension check and the platform-settings refresh cost one pass per cycle rather
 * than two independent 30-second polls.
 */
export function useSessionPulse(check: PulseCheck): void {
  useEffect(() => registerPulseCheck(check), [check]);
}
