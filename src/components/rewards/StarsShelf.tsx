import * as React from 'react';
import { Star } from 'lucide-react';
import { STAR_COIN_RATE, starsToCoins } from '../../lib/secretWordStars';

type StarsShelfProps = {
  userId: string;
  /** Called after a successful exchange so the store can refresh its coin balance. */
  onChanged: () => void;
};

/**
 * The stars shelf in the store: what the player holds on one side, what those
 * stars turn into on the other. Stars come from clearing كلمة السر levels; this
 * shelf only trades them. The database calls load on demand so the store still
 * renders when the stars functions are not deployed.
 */
export default function StarsShelf({ userId, onChanged }: StarsShelfProps) {
  const [stars, setStars] = React.useState<number | null>(null);
  const [busy, setBusy] = React.useState(false);
  const [note, setNote] = React.useState<string | null>(null);

  React.useEffect(() => {
    let alive = true;
    (async () => {
      try {
        const { getSecretWordStars } = await import('../../lib/db');
        const value = await getSecretWordStars(userId);
        if (alive) setStars(value);
      } catch {
        if (alive) setStars(null);
      }
    })();
    return () => {
      alive = false;
    };
  }, [userId]);

  const exchange = async (amount: number) => {
    if (busy || amount < 1) return;
    setBusy(true);
    setNote(null);
    try {
      const { exchangeStarsForCoins } = await import('../../lib/db');
      const result = await exchangeStarsForCoins(amount);
      if (!result) {
        setNote('التحويل مش متاح دلوقتي، جرّب تاني بعد شوية.');
        return;
      }
      setStars(result.starsLeft);
      setNote(`اتحوّلت لـ${result.coinsAwarded} عملة`);
      onChanged();
    } catch {
      setNote('التحويل مش متاح دلوقتي، جرّب تاني بعد شوية.');
    } finally {
      setBusy(false);
    }
  };

  if (stars === null) return null;

  const options = stars > 0 ? Array.from(new Set([1, 5, stars].filter((value) => value > 0 && value <= stars))) : [];

  return (
    <section
      className="dark overflow-hidden rounded-[1.75rem] border border-[#FBDFC7]/25 bg-gradient-to-l from-[#007472] via-[#005e5c] to-[#0b2b2a] p-5 text-white shadow-lg shadow-black/20 sm:p-6"
      dir="rtl"
      data-testid="stars-shelf"
    >
      <div className="flex flex-col gap-5 md:flex-row md:items-stretch">
        <div className="flex flex-1 flex-col justify-between rounded-2xl bg-black/25 p-4">
          <div className="flex items-center gap-2 text-xs font-bold text-[#FBDFC7]/80">
            <Star className="h-4 w-4" fill="currentColor" />
            نجومك من الألعاب
          </div>
          <div className="mt-3 flex items-end gap-2">
            <span className="text-4xl font-black leading-none text-[#FBDFC7]" data-testid="stars-shelf-count">
              {stars}
            </span>
            <span className="pb-1 text-sm text-white/70">نجمة</span>
          </div>
          <p className="mt-2 text-xs leading-6 text-white/70">
            ألعاب المراحل في الردهة بتديك نجوم كل ما تكسب، من غير حد يومي: كلمة السر والذاكرة وصيّاد الكلمات وغيرها. وعجلة الحظ لفة واحدة في اليوم.
          </p>
        </div>

        <div className="flex flex-1 flex-col justify-between rounded-2xl bg-black/25 p-4">
          <div className="text-xs font-bold text-[#FBDFC7]/80">حوّل النجوم لعملات</div>
          <p className="mt-2 text-sm leading-7 text-white/85">
            النجمة = {STAR_COIN_RATE} عملة. {stars > 0 ? `${stars} نجمة = ${starsToCoins(stars)} عملة.` : 'معندكش نجوم تتحوّل دلوقتي.'}
          </p>
          <div className="mt-3 flex flex-wrap gap-2">
            {options.map((amount) => (
              <button
                key={amount}
                type="button"
                disabled={busy}
                onClick={() => void exchange(amount)}
                className="inline-flex min-h-11 items-center gap-2 rounded-xl bg-[#2AC3BB] px-4 text-sm font-bold text-[#04231f] transition hover:bg-[#3ad6cd] disabled:cursor-not-allowed disabled:opacity-60"
              >
                <Star className="h-4 w-4" fill="currentColor" />
                {amount === stars ? `حوّل ${amount} (الكل)` : `حوّل ${amount}`}
                <span className="text-xs font-semibold text-[#04231f]/70">+{starsToCoins(amount)} عملة</span>
              </button>
            ))}
          </div>
          {note ? (
            <p className="mt-2 text-xs font-semibold text-[#FBDFC7]" data-testid="stars-shelf-note">
              {note}
            </p>
          ) : null}
        </div>
      </div>
    </section>
  );
}
