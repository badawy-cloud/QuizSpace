import { supabase } from './supabaseClient';

export type ReleaseChannel = 'native' | 'flutter';

export type NativeRelease = {
  run: number;
  channel: ReleaseChannel;
  versionCode: number;
  tag: string;
  seq: number;
  mandatory: boolean;
  backfilled: boolean;
  releaseUrl: string;
  releasedAt: string | null;
  updatedBy: string | null;
  updatedAt: string | null;
};

export type NativeReleaseAuditEntry = {
  id: number;
  run: number;
  tag: string;
  oldMandatory: boolean | null;
  newMandatory: boolean;
  source: string;
  changedBy: string | null;
  changedByEmail: string | null;
  changedAt: string;
};

// Registers any native release GitHub has that the table lacks. Best effort: the list still loads without it.
export async function syncNativeReleases(): Promise<void> {
  try {
    await supabase.functions.invoke('sync-native-releases');
  } catch {
    // The table may simply be a little behind.
  }
}

export async function getNativeReleases(): Promise<NativeRelease[]> {
  const { data, error } = await supabase
    .from('app_releases')
    .select('run,tag,seq,mandatory,backfilled,release_url,released_at,updated_by,updated_at,channel,version_code')
    .order('version_code', { ascending: false })
    .limit(200);
  if (error) throw new Error('Unable to load app updates.');
  return (data ?? []).map((row) => ({
    run: row.run,
    channel: row.channel === 'flutter' ? 'flutter' : 'native',
    versionCode: row.version_code ?? 3000000 + row.run,
    tag: row.tag,
    seq: row.seq,
    mandatory: row.mandatory === true,
    backfilled: row.backfilled === true,
    releaseUrl: row.release_url || '',
    releasedAt: row.released_at ?? null,
    updatedBy: row.updated_by ?? null,
    updatedAt: row.updated_at ?? null,
  }));
}

export async function setNativeReleaseMandatory(run: number, mandatory: boolean): Promise<void> {
  const { error } = await supabase.rpc('set_native_release_mandatory', { p_run: run, p_mandatory: mandatory });
  if (error) throw new Error('Unable to change this update.');
}

export async function getNativeReleaseAudit(limit = 50): Promise<NativeReleaseAuditEntry[]> {
  const { data, error } = await supabase.rpc('list_native_release_audit', { p_limit: limit });
  if (error) throw new Error('Unable to load the change history.');
  return ((data ?? []) as Array<Record<string, unknown>>).map((row) => ({
    id: Number(row.id),
    run: Number(row.run),
    tag: String(row.tag),
    oldMandatory: typeof row.old_mandatory === 'boolean' ? row.old_mandatory : null,
    newMandatory: row.new_mandatory === true,
    source: String(row.source),
    changedBy: (row.changed_by as string | null) ?? null,
    changedByEmail: (row.changed_by_email as string | null) ?? null,
    changedAt: String(row.changed_at),
  }));
}
