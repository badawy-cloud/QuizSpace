import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

// Mirrors the native-uat-<run> and flutter-vX.Y.Z releases on GitHub into public.app_releases so each one gets a stored
// sequence number and the rule's default state. The source of truth is GitHub's public tag list, so the
// caller sends nothing and cannot register anything GitHub does not show. Idempotent and throttled.

const REPO = 'badawy-cloud/QuizSpace';
const API = `https://api.github.com/repos/${REPO}`;
const MIN_INTERVAL_MS = 60_000;

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'content-type, authorization, apikey, x-client-info',
};

let lastRunAt = 0;

// The in-app update card shows app_releases.notes, so the categorized
// change list from the release body («إضافة: …» / «تحديث في: …» /
// «تحديث أمني: …» / «إصلاح: …», Youssef 2026-12-21) is mirrored onto the
// row. Older bodies without categories fall back to their first lines.
function notesFromBody(body: unknown): string {
  const lines = String(body ?? '').split('\n').map((line) => line.trim()).filter(Boolean);
  const categorized = lines.filter((line) => /^-?\s*(إضافة|تحديث في|تحديث أمني|إصلاح)[:：]/.test(line));
  const picked = categorized.length ? categorized : lines.slice(0, 5);
  return picked.join('\n').slice(0, 2000);
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });

async function gh(path: string) {
  const headers: Record<string, string> = {
    Accept: 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    'User-Agent': 'QuizSpace-Release-Sync',
  };
  const token = Deno.env.get('GITHUB_RELEASE_READ_TOKEN');
  if (token) headers.Authorization = `Bearer ${token}`;
  return await fetch(`${API}${path}`, { headers });
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST' && req.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);

  const now = Date.now();
  if (now - lastRunAt < MIN_INTERVAL_MS) return json({ registered: 0, throttled: true });
  lastRunAt = now;

  try {
    const admin = createClient(Deno.env.get('SUPABASE_URL') ?? '', Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '');
    const { data: known, error: knownError } = await admin.from('app_releases').select('channel, version_code, tag');
    if (knownError) throw knownError;
    const have = new Set((known ?? []).map((row: { channel: string; version_code: number }) => `${row.channel}:${row.version_code}`));
    // A row can be known before its versionCode is readable (a flutter release published
    // before the body carried one), so the tag counts too and no release is re-fetched.
    const haveTags = new Set((known ?? []).map((row: { tag: string }) => row.tag));

    let registered = 0;
    const skipped: string[] = [];
    const channels = [
      { channel: 'native', prefix: 'native-uat-' },
      { channel: 'flutter', prefix: 'flutter-v' },
    ] as const;

    for (const { channel, prefix } of channels) {
      const refsResponse = await gh(`/git/matching-refs/tags/${prefix}`);
      if (!refsResponse.ok) throw new Error(`github_refs_${refsResponse.status}`);
      const refs = (await refsResponse.json()) as Array<{ ref: string }>;
      const tags = refs
        .map((entry) => entry.ref.replace('refs/tags/', ''))
        .filter((tag) => (channel === 'native' ? /^native-uat-\d+$/ : /^flutter-v\d+\.\d+\.\d+$/).test(tag));
      // Native tags carry their versionCode in the name; a flutter release states it in its body.
      const pending: Array<{ tag: string; order: number }> = [];
      for (const tag of tags) {
        if (haveTags.has(tag)) continue;
        const code = channel === 'native' ? 3000000 + Number(tag.replace('native-uat-', '')) : null;
        if (code !== null && have.has(`native:${code}`)) continue;
        pending.push({ tag, order: code ?? 0 });
      }
      pending.sort((a, b) => a.order - b.order || a.tag.localeCompare(b.tag, undefined, { numeric: true }));

      for (const { tag } of pending) {
        const releaseResponse = await gh(`/releases/tags/${tag}`);
        if (!releaseResponse.ok) { skipped.push(tag); continue; }
        const release = await releaseResponse.json();
        if (release.draft) { skipped.push(tag); continue; }
        const assets = (release.assets ?? []) as Array<{ name: string; browser_download_url: string }>;
        const apkName = channel === 'native' ? `quizspace-native-uat-${tag.replace('native-uat-', '')}.apk` : 'quizspace-flutter.apk';
        const apk = assets.find((asset) => asset.name === apkName)?.browser_download_url;
        const checksum = assets.find((asset) => asset.name === `${apkName}.sha256`)?.browser_download_url;
        // A release without both files cannot be installed, so it is not offered and takes no sequence slot.
        if (!apk || !checksum) { skipped.push(tag); continue; }
        const versionCode = channel === 'native'
          ? 3000000 + Number(tag.replace('native-uat-', ''))
          : Number(/versionCode:\s*(\d{7})/.exec(String(release.body ?? ''))?.[1] ?? NaN);
        // A flutter release whose body does not state its versionCode cannot be compared, so it is not offered.
        if (!Number.isInteger(versionCode) || have.has(`${channel}:${versionCode}`)) { if (!Number.isInteger(versionCode)) skipped.push(tag); continue; }
        const { error } = await admin.rpc('register_app_release', {
          p_channel: channel,
          p_version_code: versionCode,
          p_tag: tag,
          p_apk_url: apk,
          p_checksum_url: checksum,
          p_release_url: release.html_url ?? '',
          p_released_at: release.published_at ?? null,
        });
        if (error) throw error;
        const notes = notesFromBody(release.body);
        if (notes) {
          await admin.from('app_releases').update({ notes })
            .eq('channel', channel).eq('version_code', versionCode);
        }
        have.add(`${channel}:${versionCode}`);
        registered += 1;
      }
    }
    for (const { channel, prefix } of channels) {
      const refsResponse = await gh(`/git/matching-refs/tags/${prefix}`);
      if (!refsResponse.ok) continue;
      const refs = (await refsResponse.json()) as Array<{ ref: string }>;
      const tags = refs.map((entry) => entry.ref.replace('refs/tags/', ''))
        .filter((tag) => (channel === 'native' ? /^native-uat-\d+$/ : /^flutter-v\d+\.\d+\.\d+$/).test(tag))
        .sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));
      const latest = tags[tags.length - 1];
      if (!latest) continue;
      const releaseResponse = await gh(`/releases/tags/${latest}`);
      if (!releaseResponse.ok) continue;
      const release = await releaseResponse.json();
      const notes = notesFromBody(release.body);
      if (notes) {
        await admin.from('app_releases').update({ notes }).eq('tag', latest);
      }
    }

    return json({ registered, skipped });
  } catch (error) {
    lastRunAt = 0;
    console.error('sync-native-releases failed', error instanceof Error ? error.message : error);
    return json({ error: 'sync_failed' }, 502);
  }
});
