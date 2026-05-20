const { response, corsHeaders, getSettings, supabaseRequest } = require('./shared/hourlyEngine');

function tokenOk(event) {
  const expected = process.env.BRIDGE_API_KEY || process.env.BRIDGE_API_TOKEN || '020921';
  const got = event.headers['x-bridge-token'] || event.headers['X-Bridge-Token'] || event.queryStringParameters?.token;
  return String(got || '') === String(expected || '');
}

exports.handler = async (event) => {
  if (event.httpMethod === 'OPTIONS') return { statusCode: 204, headers: corsHeaders(), body: '' };
  if (!tokenOk(event)) return response(401, { ok: false, error: 'Bad bridge token.' });

  try {
    const settings = await getSettings();
    const symbol = String(event.queryStringParameters?.symbol || settings.mt5_symbol || 'XAUUSD').replace('/', '');

    // Emergency OFF means the EA receives no new trade, even if old pending rows exist.
    if (settings.scanner_enabled !== true) {
      return response(200, {
        ok: true,
        auto_enabled: false,
        reason: 'Scanner OFF in dashboard.',
        rr: Number(settings.tp1_rr || 1.0),
        stop_distance: Number(settings.stop_distance || 5),
        trade: null
      });
    }

    const q = await supabaseRequest('bridge_trade_ideas', {
      query: {
        select: '*',
        status: 'eq.PENDING',
        symbol: `eq.${symbol}`,
        order: 'created_at.asc',
        limit: '1'
      }
    });

    const trade = q.ok && Array.isArray(q.data) && q.data.length ? q.data[0] : null;

    if (trade) {
      await supabaseRequest('bridge_trade_ideas', {
        method: 'PATCH',
        query: { id: `eq.${trade.id}` },
        body: { status: 'SEEN', seen_at: new Date().toISOString(), updated_at: new Date().toISOString() }
      });
    }

    return response(200, {
      ok: true,
      auto_enabled: settings.scanner_enabled === true,
      rr: Number(settings.tp1_rr || trade?.rr || 1.0),
      stop_distance: Number(settings.stop_distance || trade?.stop_distance || 5),
      scan_start_time: settings.scan_start_time,
      scan_end_time: settings.scan_end_time,
      trade: trade ? {
        id: trade.id,
        symbol: trade.symbol,
        side: trade.side,
        rr: Number(trade.rr || settings.tp1_rr || 1.0),
        stop_distance: Number(trade.stop_distance || settings.stop_distance || 5),
        status: trade.status,
        source_idea_id: trade.source_idea_id
      } : null
    });
  } catch (error) {
    return response(500, { ok: false, error: error.message || String(error) });
  }
};
