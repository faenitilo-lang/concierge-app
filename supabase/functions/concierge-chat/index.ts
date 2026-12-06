// Supabase Edge Function `concierge-chat`: the AI concierge. Deployed with
//   supabase functions deploy concierge-chat
//   supabase secrets set ANTHROPIC_API_KEY=... CONCIERGE_MODEL=...
// The API key is a secret of this function and is never in an app. Without it (or without a model) every question is
// handed to a person at the desk. SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY are provided by
// Supabase. The function only reads the conversation and writes the concierge's answer: it cannot book or pay.

import Anthropic from 'npm:@anthropic-ai/sdk@1.17.0';
import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import { answer, CORS, type Deps, type Model } from './handler.ts';
import { ANSWER_SCHEMA, SYSTEM_PROMPT } from './logic.ts';

const url = Deno.env.get('SUPABASE_URL')!;
const anonKey = Deno.env.get('SUPABASE_ANON_KEY')!;
const service = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const apiKey = Deno.env.get('ANTHROPIC_API_KEY');
const modelId = Deno.env.get('CONCIERGE_MODEL');
const anthropic = apiKey ? new Anthropic({ apiKey, timeout: 45_000, maxRetries: 1 }) : null;

const model: Model | null = anthropic && modelId
  ? async (system, context, conversation) => {
    try {
      const res = await anthropic.beta.messages.create({
        model: modelId,
        max_tokens: 4000,
        betas: ['server-side-fallback-2026-07-01'],
        fallbacks: 'default',
        output_config: { effort: 'low', format: { type: 'json_schema', schema: ANSWER_SCHEMA } },
        system: [
          { type: 'text', text: system, cache_control: { type: 'ephemeral' } },
          { type: 'text', text: context },
        ],
        messages: conversation,
      });
      if (res.stop_reason === 'refusal') return { ok: false, why: 'refused' };
      if (res.stop_reason !== 'end_turn') return { ok: false, why: 'failed' };
      const text = res.content.flatMap((b) => b.type === 'text' ? [b.text] : []).join('');
      return { ok: true, text };
    } catch (e) {
      if (e instanceof Anthropic.APIError) {
        console.error(JSON.stringify({ event: 'anthropic_error', status: e.status, type: e.name }));
      } else {
        console.error(JSON.stringify({ event: 'anthropic_error', type: (e as Error).name }));
      }
      return { ok: false, why: 'failed' };
    }
  }
  : null;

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
    return { data, error: error ? { message: error.message } : null };
  },
  model,
  now: () => new Date(),
  // Logs carry no message text and no personal details.
  log: (event, detail) => console.log(JSON.stringify({ event, ...detail })),
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  const out = await answer(req.method, req.headers.get('Authorization'), deps, SYSTEM_PROMPT);
  return new Response(JSON.stringify(out.body), {
    status: out.status,
    headers: { ...CORS, 'Content-Type': 'application/json' },
  });
});
