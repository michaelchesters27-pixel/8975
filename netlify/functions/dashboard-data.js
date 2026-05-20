const { response, corsHeaders, supabaseRequest } = require('./shared/hourlyEngine');
exports.handler = async (event) => {
  if (event.httpMethod === 'OPTIONS') return { statusCode: 204, headers: corsHeaders(), body: '' };
  try {
    const bridge = await supabaseRequest('bridge_trade_ideas', { query: { select: '*', order: 'created_at.desc', limit: '30' } });
    const logs = await supabaseRequest('bridge_execution_logs', { query: { select: '*', order: 'created_at.desc', limit: '30' } });
    return response(200, { ok: true, bridge: bridge.ok ? bridge.data : [], logs: logs.ok ? logs.data : [] });
  } catch (e) { return response(500, { ok: false, error: e.message || String(e) }); }
};
