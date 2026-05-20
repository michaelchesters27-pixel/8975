const { response, corsHeaders, supabaseRequest } = require('./shared/hourlyEngine');

function tokenOk(event) {
  const expected = process.env.BRIDGE_API_KEY || process.env.BRIDGE_API_TOKEN || '020921';
  const got = event.headers['x-bridge-token'] || event.headers['X-Bridge-Token'] || event.queryStringParameters?.token;
  return String(got || '') === String(expected || '');
}

async function getBridgeTrade(id) {
  const q = await supabaseRequest('bridge_trade_ideas', {
    query: { select: '*', id: `eq.${id}`, limit: '1' }
  });
  return q.ok && Array.isArray(q.data) && q.data.length ? q.data[0] : null;
}

exports.handler = async (event) => {
  if (event.httpMethod === 'OPTIONS') return { statusCode: 204, headers: corsHeaders(), body: '' };
  if (event.httpMethod !== 'POST') return response(405, { ok: false, error: 'Method not allowed.' });
  if (!tokenOk(event)) return response(401, { ok: false, error: 'Bad bridge token.' });

  try {
    const body = event.body ? JSON.parse(event.body) : {};
    const id = body.id;
    const action = String(body.action || '').toUpperCase();
    if (!id || !action) return response(400, { ok: false, error: 'Missing id/action.' });

    const now = new Date().toISOString();
    const patch = { updated_at: now };
    if (action === 'ACCEPTED') { patch.status = 'ACCEPTED'; patch.accepted_at = now; }
    if (action === 'EXECUTING') { patch.status = 'EXECUTING'; }
    if (action === 'EXECUTED') {
      patch.status = 'EXECUTED';
      patch.executed_at = now;
      patch.ticket = body.ticket || null;
      patch.position_id = body.position_id || null;
      patch.executed_price = body.executed_price ?? null;
      patch.executed_lot = body.executed_lot ?? null;
    }
    if (action === 'REJECTED') { patch.status = 'REJECTED'; patch.rejected_at = now; }
    if (action === 'ERROR') { patch.status = 'ERROR'; patch.error_message = body.error_message || 'EA execution error'; }
    if (action === 'WIN' || action === 'LOSS') {
      patch.status = action;
      patch.closed_at = now;
      patch.profit = body.profit ?? null;
      patch.position_id = body.position_id || null;
    }

    const result = await supabaseRequest('bridge_trade_ideas', { method: 'PATCH', query: { id: `eq.${id}` }, body: patch });
    await supabaseRequest('bridge_execution_logs', { method: 'POST', body: { bridge_trade_id: id, action, message: body.error_message || null, raw: body } });

    if (action === 'WIN' || action === 'LOSS') {
      const bridgeTrade = await getBridgeTrade(id);
      if (bridgeTrade?.source_idea_id) {
        await supabaseRequest('hourly_engine_ideas', {
          method: 'PATCH',
          query: { id: `eq.${bridgeTrade.source_idea_id}` },
          body: {
            status: action,
            outcome: action,
            outcome_at: now,
            evaluation_note: `MT5 bridge reported ${action}. Broker profit: ${body.profit ?? 'n/a'}`,
            updated_at: now
          }
        });
      }
    }

    return response(result.ok ? 200 : 500, { ok: result.ok, action, result: result.data, error: result.error || null });
  } catch (error) {
    return response(500, { ok: false, error: error.message || String(error) });
  }
};
