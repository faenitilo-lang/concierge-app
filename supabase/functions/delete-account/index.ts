// Supabase Edge Function `delete-account`: closes the signed-in person's account. Deployed with
//   supabase functions deploy delete-account
// SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase. It closes the account of the
// person whose sign-in it is given, or, for an admin who names someone (`user_id`, `reason`), that person's account.

import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import { closeAccount, CORS, type Deps } from './handler.ts';

const url = Deno.env.get('SUPABASE_URL')!;
const anonKey = Deno.env.get('SUPABASE_ANON_KEY')!;
const service = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const deps: Deps = {
  userId: async (authorization) => {
    if (!authorization) return null;
    const asUser = createClient(url, anonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data, error } = await asUser.auth.getUser();
    return error || !data.user ? null : data.user.id;
  },
  rpc: async (name, params) => {
    const { data, error } = await service.rpc(name, params);
    return { data, error: error ? { message: error.message, code: error.code } : null };
  },
  // A soft delete: the records that point at the person stay valid; the sign-in is gone.
  deleteUser: async (id) => {
    const { error } = await service.auth.admin.deleteUser(id, true);
    return error ? error.message : null;
  },
  // Logs carry no personal details.
  log: (event, detail) => console.log(JSON.stringify({ event, ...detail })),
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  const body = await req.json().catch(() => null);
  const out = await closeAccount(req.method, req.headers.get('Authorization'), deps, body);
  return new Response(JSON.stringify(out.body), {
    status: out.status,
    headers: { ...CORS, 'Content-Type': 'application/json' },
  });
});
