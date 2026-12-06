// One answer from the concierge, with everything outside injected so it can be tested without a network.
//
// The app calls this function (as the signed-in customer) right after send_chat. It answers the customer's newest
// message once, or hands the conversation to the desk. It reads and writes only through three database functions
// open to the service role alone: chat_context, chat_ai_reply and chat_ai_handover.

import {
  type Answer,
  type ChatContext,
  contextText,
  decide,
  HAND_OVER_REPLY,
  parseAnswer,
  toSuggestion,
  turns,
} from './logic.ts';

export type Model = (system: string, context: string, conversation: { role: 'user' | 'assistant'; content: string }[]) =>
  Promise<{ ok: true; text: string } | { ok: false; why: 'refused' | 'failed' }>;

export type Deps = {
  // The signed-in user's id from the request's Authorization header, or null.
  userId: (authorization: string | null) => Promise<string | null>;
  rpc: (name: string, params: Record<string, unknown>) => Promise<{ data: unknown; error: { message: string } | null }>;
  model: Model | null; // null when the function has no API key or model configured
  now: () => Date;
  log: (event: string, detail: Record<string, unknown>) => void;
};

export type Outcome = { status: number; body: Record<string, unknown> };

export const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

export async function answer(method: string, authorization: string | null, deps: Deps, system: string):
  Promise<Outcome> {
  if (method !== 'POST') return { status: 405, body: { error: 'Use POST.' } };
  const uid = await deps.userId(authorization);
  if (!uid) return { status: 401, body: { error: 'Sign in first.' } };

  const ctxRes = await deps.rpc('chat_context', { p_customer: uid });
  if (ctxRes.error || !ctxRes.data) {
    deps.log('context_failed', { error: ctxRes.error?.message });
    return { status: 502, body: { error: 'The concierge could not read the conversation.' } };
  }
  const ctx = ctxRes.data as ChatContext;
  const step = decide(ctx, deps.model !== null);
  if (step.do === 'nothing') return { status: 200, body: { status: 'nothing', why: step.why } };
  if (step.do === 'hand_over') return await handOver(uid, step.why, deps);

  const conversation = turns(ctx.messages ?? []);
  if (conversation.length === 0) return { status: 200, body: { status: 'nothing', why: 'nothing_to_answer' } };
  const result = await deps.model!(system, contextText(ctx, deps.now()), conversation);
  if (!result.ok) {
    deps.log('model_failed', { why: result.why });
    return await handOver(uid, 'error', deps);
  }
  const a: Answer | null = parseAnswer(result.text);
  if (!a) {
    deps.log('answer_unreadable', {});
    return await handOver(uid, 'error', deps);
  }

  const suggestion = a.handOver ? null : toSuggestion(a.suggestion, ctx.events ?? [], deps.now());
  const saved = await deps.rpc('chat_ai_reply', {
    p_reply_to: step.replyTo,
    p_body: a.reply || HAND_OVER_REPLY,
    p_suggestion: suggestion,
  });
  if (saved.error) {
    // The desk took the conversation, or today's limit was reached, while the model was answering: nothing to do.
    deps.log('reply_refused', { error: saved.error.message });
    return { status: 200, body: { status: 'nothing', why: 'refused' } };
  }
  if (a.handOver) return await handOver(uid, 'person', deps, true);
  return { status: 200, body: { status: 'answered' } };
}

async function handOver(uid: string, why: 'limit' | 'error' | 'person', deps: Deps, answered = false):
  Promise<Outcome> {
  const res = await deps.rpc('chat_ai_handover', { p_customer: uid, p_why: why });
  if (res.error) {
    deps.log('handover_failed', { why, error: res.error.message });
    return { status: 502, body: { error: 'The concierge could not reach the desk.' } };
  }
  return { status: 200, body: { status: answered ? 'answered_and_handed_over' : 'handed_over', why } };
}
