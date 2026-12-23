import React from 'react';
import { profileAssetUrl } from '../../constants/profileAssets';
import { CosmoMascot, type MascotState } from '../mascot/CosmoMascot';

export const COSMO_AVATAR = profileAssetUrl('avatars/cosmo-cartoon.webp');

/**
 * أفاتار كوزمو في المحادثة: نفس الدايرة المعتمدة في كل الأسطح —
 * الشخصية كاملة جوّاها بنسبة أبعادها الأصلية، من غير قصّ object-cover
 * ولا ضغط صورة. الحالة سياقية (idle للرد، thinking أثناء الكتابة…)
 * والصورة ثابتة من غير فيديو، عشان صفوف الرسايل ما تشغّلش فيديوهات كتير.
 */
export function AssistantAvatar({
  size = 40,
  state = 'idle',
  showStatus = true,
}: {
  size?: number;
  state?: MascotState;
  showStatus?: boolean;
}) {
  return (
    <div className="relative flex-shrink-0" style={{ width: size, height: size }}>
      <CosmoMascot state={state} size={size} animated={false} autoReturn={false} />
      {showStatus && (
        <span
          className="absolute -bottom-0.5 -right-0.5 h-3 w-3 rounded-full border-2 border-white bg-emerald-400 shadow-sm dark:border-slate-900"
          title="متصل"
          aria-label="متصل"
        />
      )}
    </div>
  );
}

export default AssistantAvatar;
