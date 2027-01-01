import React, { useEffect, useState } from 'react';
import { supabase } from '../lib/supabaseClient';

interface AdminGuardProps {
  userId: string | null;
  children: React.ReactNode;
}

export default function AdminGuard({ userId, children }: AdminGuardProps) {
  const [isAuthorized, setIsAuthorized] = useState<boolean | null>(null);
  const [isChecking, setIsChecking] = useState(false);

  useEffect(() => {
    let isCurrent = true;

    const checkAdminPrivileges = async () => {
      if (!userId) {
        if (isCurrent) setIsAuthorized(false);
        return;
      }

      setIsChecking(true);
      try {
        const { data: { session }, error: sessionError } = await supabase.auth.getSession();
        if (sessionError || !session || session.user.id !== userId) {
          if (isCurrent) setIsAuthorized(false);
          return;
        }

        // One authority for the admin flag: the same server check every privileged RPC
        // runs (current_user_is_admin reads users.is_admin). Reading the table from the
        // client duplicated that rule and broke for the legacy row whose users.uid is not
        // its auth id.
        const { data, error } = await supabase.rpc('current_user_is_admin');

        if (isCurrent) setIsAuthorized(!error && data === true);
      } catch {
        if (isCurrent) setIsAuthorized(false);
      } finally {
        if (isCurrent) setIsChecking(false);
      }
    };

    void checkAdminPrivileges();
    return () => {
      isCurrent = false;
    };
  }, [userId]);

  useEffect(() => {
    if (isAuthorized === false && !isChecking) {
      window.history.pushState(null, '', '/');
    }
  }, [isAuthorized, isChecking]);

  if (isAuthorized === null || isChecking) return null;
  // Never render the admin surface for a non-admin: the redirect effect
  // above only changes the URL, it does not unmount these children.
  if (!isAuthorized) return null;

  return <>{children}</>;
}
