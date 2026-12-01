import { createHash, createHmac, randomBytes } from 'node:crypto';

const token = () => randomBytes(32).toString('base64url');
const ttl = 5 * 60_000;

export function createOAuth(env, HttpError, exchangeOverride) {
  const origin = env.MATBOD_PUBLIC_URL?.replace(/\/+$/, '');
  const validOrigin = origin && /^https:\/\/[^/?#@]+(?:\/[^?#]*)?$/.test(origin);
  const definitions = {
    google: { name: 'Google', clientId: env.GOOGLE_CLIENT_ID, secret: env.GOOGLE_CLIENT_SECRET },
    facebook: { name: 'Facebook', clientId: env.FACEBOOK_CLIENT_ID, secret: env.FACEBOOK_CLIENT_SECRET,
      version: env.FACEBOOK_GRAPH_VERSION },
  };
  const available = Object.keys(definitions).filter((id) => {
    const provider = definitions[id];
    return validOrigin && provider.clientId && provider.secret &&
      (id !== 'facebook' || /^v\d+\.\d+$/.test(provider.version ?? ''));
  });
  const flows = new Map();
  const states = new Map();

  function forget(ticket, flow) {
    flows.delete(ticket);
    states.delete(flow.state);
  }

  function start(id, linkUser, sessionHash) {
    if (!available.includes(id)) throw new HttpError(404, 'Innloggingsmetoden er ikke satt opp.');
    for (const [ticket, flow] of flows) {
      if (flow.deadline <= Date.now()) forget(ticket, flow);
    }
    if (flows.size >= 200) throw new HttpError(429, 'For mange innlogginger pågår. Prøv igjen senere.');
    const ticket = token();
    const flow = { id, linkUser, sessionHash, deadline: Date.now() + ttl, state: token(), verifier: token() };
    flows.set(ticket, flow);
    states.set(flow.state, ticket);
    const config = definitions[id];
    const redirect = `${origin}/oauth/${id}/callback`;
    const url = new URL(id === 'google' ? 'https://accounts.google.com/o/oauth2/v2/auth' :
      `https://www.facebook.com/${config.version}/dialog/oauth`);
    url.search = new URLSearchParams({
      client_id: config.clientId, redirect_uri: redirect, response_type: 'code',
      state: flow.state, scope: id === 'google' ? 'openid email' : 'email',
      ...(id === 'google' ? {
        code_challenge: createHash('sha256').update(flow.verifier).digest('base64url'),
        code_challenge_method: 'S256', prompt: 'select_account',
      } : {}),
    }).toString();
    return { ticket, url: url.toString() };
  }

  async function json(url, options = {}) {
    const response = await fetch(url, {
      ...options, redirect: 'error', signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) throw new Error('Provider request failed');
    return response.json();
  }

  async function exchange(id, config, redirect, code, verifier) {
    const params = new URLSearchParams({
      client_id: config.clientId, client_secret: config.secret, redirect_uri: redirect, code,
    });
    if (id === 'google') {
      params.set('grant_type', 'authorization_code');
      params.set('code_verifier', verifier);
      const tokens = await json('https://oauth2.googleapis.com/token', { method: 'POST', body: params });
      if (typeof tokens.access_token !== 'string') throw new Error('Missing access token');
      const info = await json('https://openidconnect.googleapis.com/v1/userinfo', {
        headers: { authorization: `Bearer ${tokens.access_token}` },
      });
      return { subject: info.sub, email: info.email_verified === true ? info.email : null };
    }
    const graph = `https://graph.facebook.com/${config.version}`;
    const tokens = await json(`${graph}/oauth/access_token?${params}`);
    if (typeof tokens.access_token !== 'string') throw new Error('Missing access token');
    const proof = createHmac('sha256', config.secret).update(tokens.access_token).digest('hex');
    const info = await json(`${graph}/me?fields=id,email&appsecret_proof=${proof}`, {
      headers: { authorization: `Bearer ${tokens.access_token}` },
    });
    return { subject: info.id, email: info.email };
  }

  async function callback(id, query) {
    const state = query.get('state');
    const ticket = states.get(state);
    const flow = flows.get(ticket);
    if (!flow || flow.id !== id || flow.deadline <= Date.now()) return false;
    states.delete(state);
    const code = query.get('code');
    if (!code || query.has('error')) {
      flow.failed = true;
      return false;
    }
    try {
      const info = await (exchangeOverride ?? exchange)(
        id, definitions[id], `${origin}/oauth/${id}/callback`, code, flow.verifier,
      );
      if (typeof info.subject !== 'string' || !info.subject || info.subject.length > 255 ||
          flow.deadline <= Date.now()) throw new Error('Invalid identity');
      flow.info = info;
      return true;
    } catch {
      flow.failed = true;
      return false;
    }
  }

  function finish(ticket) {
    const flow = flows.get(ticket);
    if (!flow || flow.deadline <= Date.now()) throw new HttpError(410, 'Innloggingen har utløpt.');
    if (flow.failed) {
      forget(ticket, flow);
      throw new HttpError(400, 'Innloggingen ble avbrutt eller kunne ikke fullføres.');
    }
    if (!flow.info) return null;
    forget(ticket, flow);
    return flow;
  }

  return { available, start, callback, finish };
}
