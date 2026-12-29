import React, { useEffect, useRef, useState } from 'react';
import { Download, Loader2, Pause, Play, Volume2 } from 'lucide-react';
import { downloadUrlAsFile, fileExtension, safeFileName } from '../../lib/cosmoFile';
import { CosmoPalette } from './CosmoPalette';
import { formatAudioTime } from '../../lib/cosmoAudio';

/**
 * A sound file Cosmo linked to, played where it was mentioned.
 *
 * The link itself is not shown: a member who asked for a recording should get a player, not a URL to copy.
 * If the file cannot be played the player says so once and the caller puts the plain link back, so a dead
 * link never leaves an empty box behind.
 */
export function CosmoAudioPlayer({ src, theme, onUnplayable }: { src: string; theme: CosmoPalette; onUnplayable: () => void }) {
  const audioRef = useRef<HTMLAudioElement | null>(null);
  const [playing, setPlaying] = useState(false);
  const [current, setCurrent] = useState(0);
  const [duration, setDuration] = useState(0);
  const [failed, setFailed] = useState(false);
  const [downloading, setDownloading] = useState(false);

  useEffect(() => {
    setPlaying(false);
    setCurrent(0);
    setDuration(0);
    setFailed(false);
  }, [src]);

  if (failed) return null;

  const toggle = () => {
    const audio = audioRef.current;
    if (!audio) return;
    if (audio.paused) {
      void audio.play().catch(() => { setFailed(true); onUnplayable(); });
    } else {
      audio.pause();
    }
  };

  const seek = (event: React.ChangeEvent<HTMLInputElement>) => {
    const audio = audioRef.current;
    if (!audio || !Number.isFinite(audio.duration)) return;
    const next = Number(event.target.value);
    audio.currentTime = next;
    setCurrent(next);
  };

  const progress = duration > 0 ? Math.min(100, Math.max(0, (current / duration) * 100)) : 0;
  const accent = theme.IS_DARK ? '#2AC3BB' : '#007472';

  return (
    <span
      className="my-2 flex items-center gap-3 rounded-2xl border px-3 py-2.5 sm:max-w-md"
      // The reply column reserves 1.75rem at its end for the message actions; without giving that back the
      // player stops short of the column and leaves a strip of dead space beside it on a phone.
      // The reply column reserves 1.75rem at its end for the message actions. width:100% alone stays inside
      // that reserve, so the player grows by exactly the reserve instead of being shifted by it.
      style={{ background: theme.CARD, borderColor: theme.BORDER_SOFT, color: theme.FG, width: 'calc(100% + 1.75rem)' }}
      dir="rtl"
    >
      <audio
        ref={audioRef}
        src={src}
        preload="metadata"
        onPlay={() => setPlaying(true)}
        onPause={() => setPlaying(false)}
        onTimeUpdate={event => setCurrent(event.currentTarget.currentTime)}
        onLoadedMetadata={event => setDuration(Number.isFinite(event.currentTarget.duration) ? event.currentTarget.duration : 0)}
        onEnded={() => { setPlaying(false); setCurrent(0); }}
        onError={() => { setFailed(true); onUnplayable(); }}
      />
      <button
        type="button"
        onClick={toggle}
        aria-label={playing ? 'إيقاف مؤقت' : 'تشغيل'}
        className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full text-white transition-transform duration-150 active:scale-95 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB] focus-visible:ring-offset-2"
        style={{ background: accent }}
      >
        {playing ? <Pause size={18} /> : <Play size={18} />}
      </button>

      <span className="flex min-w-0 flex-1 flex-col">
        <span className="flex items-center gap-2">
          <Volume2 size={14} style={{ color: theme.MUTED }} aria-hidden />
          <span className="truncate text-xs font-medium" style={{ color: theme.MUTED }}>
            رسالة صوتية
          </span>
        </span>
        <input
          type="range"
          min={0}
          max={duration || 0}
          step={0.1}
          value={Math.min(current, duration || 0)}
          onChange={seek}
          aria-label="موضع التشغيل"
          className="mt-1 h-1 w-full cursor-pointer appearance-none rounded-full outline-none"
          style={{
            // RTL: the track fills from the right, so the filled part is on the right of the thumb.
            background: `linear-gradient(to left, ${accent} ${progress}%, ${theme.BORDER} ${progress}%)`,
            accentColor: accent,
          }}
        />
      </span>

      <button
        type="button"
        disabled={downloading}
        onClick={() => { setDownloading(true); void downloadUrlAsFile(src, safeFileName('رسالة صوتية', fileExtension(src, 'mp3'))).finally(() => setDownloading(false)); }}
        aria-label="تنزيل الرسالة الصوتية"
        className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full border transition-transform duration-150 active:scale-95 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB] disabled:opacity-60"
        style={{ borderColor: theme.BORDER_SOFT, color: theme.FG }}
      >
        {downloading ? <Loader2 size={16} className="animate-spin" /> : <Download size={16} />}
      </button>

      {/* The times read left to right even in a right-to-left row: bidi would otherwise print 0:21 / 0:00. */}
      <span className="shrink-0 text-[11px] tabular-nums" style={{ color: theme.SUBTLE_TEXT }} dir="ltr">
        {formatAudioTime(current)} / {formatAudioTime(duration)}
      </span>
    </span>
  );
}
