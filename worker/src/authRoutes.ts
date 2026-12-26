import { getAccountProfile } from './auth';
import { json, isAuthenticated, type RouteContext, type RouteResult, routePath } from './routes';

/**
 * What this account may actually do, from the one place that decides it (membership_entitlements). The
 * session carries it so the web reads the same answer the database gives the app, instead of a flag the
 * client has to interpret. A session is never failed over it: a missing entitlement returns null.
 */
async function sessionEntitlements(context: RouteContext, userId: string): Promise<Record<string, unknown> | null> {
  const key = context.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key) return null;
  try {
    const response = await fetch(`${context.env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/rpc/my_entitlements_for`, {
      method: 'POST',
      headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ p_actor_uid: userId }),
    });
    if (!response.ok) return null;
    const data = await response.json() as Record<string, unknown> | null;
    return data && typeof data === 'object' && !Array.isArray(data) ? data : null;
  } catch {
    return null;
  }
}

export async function handleAuthRoutes(context: RouteContext): Promise<RouteResult> {
  const path = routePath(context.request);
  if (path !== '/api/auth/session' && path !== '/api/auth/health') return null;

  if (context.request.method !== 'GET') return json({ error: 'Method not allowed' }, 405, context.headers);
  if (path === '/api/auth/health') {
    return json({ ok: true, authenticated: isAuthenticated(context.userId) }, 200, context.headers);
  }

  if (!isAuthenticated(context.userId)) {
    return json({ authenticated: false, userId: null, profile: null }, 200, context.headers);
  }
  const [profile, entitlements] = await Promise.all([
    getAccountProfile(context.request, context.env, context.userId),
    sessionEntitlements(context, context.userId),
  ]);
  return json({ authenticated: true, userId: context.userId, profile, entitlements }, 200, context.headers);
}
