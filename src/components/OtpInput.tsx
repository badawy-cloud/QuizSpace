import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';

interface OtpInputProps {
  value: string;
  onChange: (value: string) => void;
  id: string;
  length?: number;
  label: string;
  invalid?: boolean;
  describedBy?: string;
  disabled?: boolean;
  status?: 'idle' | 'checking' | 'success' | 'error';
  onComplete?: (code: string) => void;
  onErrorDone?: () => void;
}

const OTP_CSS = `
@keyframes qs-otp-spark { from { stroke-dashoffset: 1; opacity: 1; } 70% { opacity: 1; } to { stroke-dashoffset: 0; opacity: 0; } }
@keyframes qs-otp-pop { 0% { transform: translateY(6px) scale(.7); opacity: 0; } 60% { transform: translateY(-2px) scale(1.15); opacity: 1; } 100% { transform: none; } }
@keyframes qs-otp-seal { 0% { box-shadow: 0 0 0 0 rgba(42,195,187,.55); } 100% { box-shadow: 0 0 0 16px rgba(42,195,187,0); } }
@keyframes qs-otp-shake { 20%,60% { transform: translateX(-6px); } 40%,80% { transform: translateX(6px); } }
.qs-otp-slot { transition: transform .45s cubic-bezier(.2,.9,.25,1.2), border-color .2s, background-color .2s, box-shadow .2s; will-change: transform; }
.qs-otp-spark { stroke-dasharray: 1; stroke-dashoffset: 1; opacity: 0; animation: qs-otp-spark .6s ease-out; }
.qs-otp-char { animation: qs-otp-pop .3s ease-out; }
.qs-otp-sealed { animation: qs-otp-seal .7s ease-out; }
.qs-otp-invalid { animation: qs-otp-shake .35s ease-in-out; }
@keyframes qs-otp-merge { 0% { transform: translate(-50%,-50%) scale(.5); opacity: 0; } 65% { transform: translate(-50%,-50%) scale(1.1); opacity: 1; } 100% { transform: translate(-50%,-50%) scale(1); opacity: 1; } }
.qs-otp-merge { transform: translate(-50%,-50%); animation: qs-otp-merge .45s cubic-bezier(.2,.9,.25,1.2) .4s both; }
@media (prefers-reduced-motion: reduce) { .qs-otp-slot, .qs-otp-spark, .qs-otp-char, .qs-otp-sealed, .qs-otp-invalid, .qs-otp-merge { animation: none !important; transition: none !important; } }
`;

// Slot-style one-time-code input. A single real input sits on top of the
// slots, so paste, autofill (one-time-code) and the numeric keyboard work
// natively. The slots fan out along an arc, spark when filled and "seal"
// (line up and glow) once the code is complete.
export function OtpInput({ value, onChange, id, length = 6, label, invalid: invalidProp, describedBy, disabled, status = 'idle', onComplete, onErrorDone }: OtpInputProps) {
  const ref = useRef<HTMLInputElement>(null);
  const [focused, setFocused] = useState(false);
  const invalid = invalidProp || status === 'error';
  const ok = status === 'success';
  const activeIndex = Math.min(value.length, length - 1);
  const complete = value.length === length;
  const mid = (length - 1) / 2;

  useEffect(() => {
    if (status !== 'error') return;
    const timer = window.setTimeout(() => {
      onChange('');
      onErrorDone?.();
      window.setTimeout(() => ref.current?.focus(), 30);
    }, 1600);
    return () => window.clearTimeout(timer);
  }, [status]);

  const wrapRef = useRef<HTMLDivElement>(null);
  const slotRefs = useRef<Array<HTMLDivElement | null>>([]);
  const [dx, setDx] = useState<number[]>([]);
  const collapse = ok || status === 'error';
  useLayoutEffect(() => {
    if (!collapse || !wrapRef.current) return;
    const center = wrapRef.current.offsetWidth / 2;
    setDx(slotRefs.current.map((el) => (el ? center - (el.offsetLeft + el.offsetWidth / 2) : 0)));
  }, [collapse]);

  const handle = (raw: string) => {
    if (status !== 'idle') return;
    const next = raw.replace(/\D/g, '').slice(0, length);
    onChange(next);
    if (next.length === length && value.length !== length) onComplete?.(next);
  };

  return (
    <div ref={wrapRef} className="relative mx-auto w-full max-w-xs pb-3 pt-2" dir="ltr" onClick={() => ref.current?.focus()}>
      <style>{OTP_CSS}</style>
      <div className={`flex justify-between gap-2 `} aria-hidden="true">
        {Array.from({ length }).map((_, i) => {
          const char = value[i] || '';
          const isActive = focused && i === activeIndex && !disabled && !complete;
          const offset = i - mid;
          const straight = complete || invalid || ok || collapse;
          const angle = straight ? 0 : offset * 4.5;
          const drop = straight ? 0 : offset * offset * 1.6;
          const lift = isActive ? -6 : 0;
          return (
            <div
              key={i}
              ref={(el) => { slotRefs.current[i] = el; }}
              className={`qs-otp-slot relative flex h-14 w-11 items-center justify-center rounded-2xl border-2 font-mono text-2xl font-black sm:w-12 ${complete && !invalid && status !== 'checking' ? 'qs-otp-sealed' : ''} ${
                ok ? 'border-[#16a34a] bg-[#16a34a]/10 text-slate-900 dark:text-white'
                : invalid ? 'border-rose-400 bg-rose-50 text-rose-700 dark:bg-rose-500/10 dark:text-rose-200'
                : complete ? 'border-[#2AC3BB] bg-[#2AC3BB]/15 text-slate-900 dark:text-white'
                : char ? 'border-[#007472] bg-[#007472]/10 text-slate-900 shadow-md shadow-[#007472]/20 dark:border-[#2AC3BB] dark:bg-[#2AC3BB]/10 dark:text-white'
                : isActive ? 'border-[#EE8361] bg-white text-slate-900 ring-4 ring-[#EE8361]/25 dark:bg-slate-900 dark:text-white'
                : 'border-slate-300 bg-slate-50 text-slate-400 dark:border-slate-700 dark:bg-slate-900/60'
              }`}
              style={{ transform: collapse ? `translateX(${dx[i] ?? 0}px) scale(.92)` : `translateY(${drop + lift}px) rotate(${angle}deg)`, transitionDelay: collapse ? `${Math.abs(i - mid) * 25}ms` : (complete ? `${i * 40}ms` : '0ms'), transitionDuration: collapse ? '.5s' : undefined }}
            >
              {char ? <span key={`c${i}${char}`} className="qs-otp-char">{char}</span> : (isActive ? <span className="h-6 w-0.5 rounded bg-[#EE8361] motion-safe:animate-pulse" /> : null)}
              {char && status === 'idle' ? (
                <svg key={`s${i}${char}`} className="pointer-events-none absolute -inset-0.5 h-[calc(100%+4px)] w-[calc(100%+4px)]" viewBox="0 0 48 60" fill="none">
                  <rect className="qs-otp-spark" x="1" y="1" width="46" height="58" rx="14" pathLength="1" stroke="#EE8361" strokeWidth="2.5" strokeLinecap="round" />
                </svg>
              ) : null}
            </div>
          );
        })}
      </div>
      {collapse ? (
        <div
          key={status}
          data-testid={ok ? 'otp-check' : 'otp-x'}
          className={`qs-otp-merge pointer-events-none absolute left-1/2 top-[calc(50%-6px)] z-10 flex h-20 w-16 items-center justify-center rounded-2xl border-2 shadow-xl ${ok ? 'border-[#16a34a] bg-[#052e16] text-[#4ade80] shadow-[#16a34a]/30' : 'border-rose-500 bg-[#2a0a12] text-rose-400 shadow-rose-500/30'}`}
          aria-hidden="true"
        >
          <svg viewBox="0 0 24 24" className="h-11 w-11" fill="none" stroke="currentColor" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round">
            {ok ? <path d="M5 12.5l4.5 4.5L19 7" /> : <path d="M6 6l12 12M18 6L6 18" />}
          </svg>
        </div>
      ) : null}
      <input
        ref={ref}
        id={id}
        type="text"
        inputMode="numeric"
        autoComplete="one-time-code"
        pattern="\d*"
        maxLength={length}
        autoFocus
        disabled={disabled}
        aria-label={label}
        aria-invalid={invalid}
        aria-describedby={describedBy}
        value={value}
        onChange={(event) => handle(event.target.value)}
        onFocus={() => setFocused(true)}
        onBlur={() => setFocused(false)}
        className="absolute inset-0 h-full w-full cursor-text opacity-0"
      />
    </div>
  );
}
