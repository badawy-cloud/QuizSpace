// Harness-only stand-in for @supabase/supabase-js: the game harness has no
// database, so every call answers with an error and the UI takes its offline path.
export function createClient() {
  return {
    rpc: async () => ({ data: null, error: { message: 'harness: no database' } }),
    from: () => ({
      select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: null, error: null }) }) }),
    }),
    auth: { getSession: async () => ({ data: { session: null }, error: null }) },
  };
}
export default { createClient };
