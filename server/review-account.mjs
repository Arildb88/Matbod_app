import { stdin } from 'node:process';

export async function setupReviewAccount(base, email, password) {
  if (typeof email !== 'string' || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    throw new Error('Oppgi en gyldig e-postadresse etter kommandoen.');
  }
  if (typeof password !== 'string' || password.length < 12 || password.length > 200) {
    throw new Error('Oppgi et nytt testpassord på 12–200 tegn.');
  }

  async function call(path, body, token) {
    const result = await fetch(new URL(path, base), {
      method: body ? 'POST' : 'GET',
      headers: {
        ...(body ? { 'Content-Type': 'application/json' } : {}),
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
      redirect: 'error',
      signal: AbortSignal.timeout(6000),
    });
    const data = await result.json();
    if (!result.ok) throw Object.assign(new Error(data.error ?? 'Kunne ikke fullføre testoppsettet.'), { status: result.status });
    return data;
  }

  const credentials = { email, password };
  let session;
  try {
    session = await call('/register', credentials);
  } catch (error) {
    if (error.status !== 409) throw error;
    session = await call('/login', credentials);
  }
  const { token } = session;
  try {
    const { stores } = await call('/stores', null, token);
    if (stores.some((store) => store.name !== 'Matbod Demo' || store.owner !== 1)) {
      throw new Error('Bruk en separat konto og database til gjennomgangen.');
    }
    const store = stores[0] ?? await call('/stores', { name: 'Matbod Demo' }, token);
    const basePath = '/stores/' + store.id;
    const expiration = (days) => new Date(Date.now() + days * 86_400_000).toISOString().slice(0, 10);
    for (const [key, barcode, name, minimum, quantity, days] of [
      ['oats-first', '11111111', 'Havregryn / Oats', 2, 1, 14],
      ['oats-second', '11111111', 'Havregryn / Oats', 2, 1, 45],
      ['rice-first', '22222222', 'Ris / Rice', 3, 1, 90],
    ]) {
      await call(basePath + '/stock/add', {
        barcode, name, minimum, quantity, expiresOn: expiration(days), operationKey: 'review-v1-' + key,
      }, token);
    }
    return store.id;
  } finally {
    await call('/logout', {}, token).catch(() => {});
  }
}

if (process.argv[1] && new URL(import.meta.url).pathname === process.argv[1]) {
  if (process.env.MATBOD_REVIEW_INSTANCE !== 'true') {
    console.error('Kjør oppsettet i den separate Matbod-containeren for Google Play.');
    process.exitCode = 1;
  } else {
    try {
      stdin.setEncoding('utf8');
      let password = '';
      for await (const chunk of stdin) {
        password += chunk;
        if (password.length > 202) throw new Error('Passordet er for langt.');
        if (password.includes('\n')) break;
      }
      password = password.replace(/\r?\n$/, '');
      await setupReviewAccount(`http://127.0.0.1:${process.env.PORT || 8080}`, process.argv[2], password);
      console.log('Gjennomgangskontoen og Matbod Demo er klare.');
    } catch (error) {
      console.error(error.message);
      process.exitCode = 1;
    }
  }
}
