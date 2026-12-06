// Closing the signed-in person's account, with everything outside injected so it can be tested without a network.
//
// The app calls this function as the signed-in person. It closes the account in the database (`close_account`, open
// to the service role alone), which refuses while something is still to come and otherwise removes what identifies
// the person and closes what is open, then removes the sign-in (a soft delete in Supabase Auth: the row stays for the
// records that point at it, and the person can no longer sign in). Asking again after a failure finishes the job.

export type Deps = {
  // The signed-in user's id from the request's Authorization header, or null.
  userId: (authorization: string | null) => Promise<string | null>;
  rpc: (name: string, params: Record<string, unknown>) =>
    Promise<{ data: unknown; error: { message: string; code?: string } | null }>;
  // Removes the sign-in. Returns an error message, or null when it worked.
  deleteUser: (id: string) => Promise<string | null>;
  log: (event: string, detail: Record<string, unknown>) => void;
};

export type Outcome = { status: number; body: Record<string, unknown> };

export const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

export const FAILED = 'Your account could not be closed just now. Try again.';
export const DESK_FAILED = 'The account could not be closed just now. Try again.';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// `body` is the request's JSON. Empty: the signed-in person closes their own account. With `user_id` (and `reason`):
// an admin at the desk closes someone else's; the database (`desk_close_account`) checks the caller is an admin.
export async function closeAccount(
  method: string,
  authorization: string | null,
  deps: Deps,
  body: unknown = null,
): Promise<Outcome> {
  if (method !== 'POST') return { status: 405, body: { error: 'Use POST.' } };
  const uid = await deps.userId(authorization);
  if (!uid) return { status: 401, body: { error: 'Sign in first.' } };
  const b = body && typeof body === 'object' ? body as Record<string, unknown> : {};
  if (b.user_id !== undefined && b.user_id !== uid) return closeForSomeone(uid, b.user_id, b.reason, deps);

  const closed = await deps.rpc('close_account', { p_user: uid });
  if (closed.error) {
    // The database's own refusal (something still to come) is said as it is; anything else is not.
    if (closed.error.code === 'P0001') return { status: 409, body: { error: closed.error.message } };
    deps.log('close_failed', { error: closed.error.message });
    return { status: 502, body: { error: FAILED } };
  }
  const failed = await deps.deleteUser(uid);
  if (failed) {
    deps.log('delete_user_failed', { error: failed });
    return { status: 502, body: { error: FAILED } };
  }
  return { status: 200, body: { status: 'closed' } };
}

async function closeForSomeone(admin: string, target: unknown, reason: unknown, deps: Deps): Promise<Outcome> {
  if (typeof target !== 'string' || !UUID.test(target)) {
    return { status: 400, body: { error: 'That account was not found.' } };
  }
  const closed = await deps.rpc('desk_close_account', {
    p_admin: admin,
    p_user: target,
    p_reason: typeof reason === 'string' ? reason : null,
  });
  if (closed.error) {
    if (closed.error.code === 'P0001') return { status: 409, body: { error: closed.error.message } };
    deps.log('desk_close_failed', { error: closed.error.message });
    return { status: 502, body: { error: DESK_FAILED } };
  }
  const failed = await deps.deleteUser(target);
  if (failed) {
    deps.log('desk_delete_user_failed', { error: failed });
    return { status: 502, body: { error: DESK_FAILED } };
  }
  const already = (closed.data as { already?: unknown } | null)?.already === true;
  return { status: 200, body: { status: 'closed', already } };
}
