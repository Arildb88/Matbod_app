import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { once } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { setTimeout as delay } from 'node:timers/promises';
import { test } from 'node:test';
import { createMatbod } from './server.mjs';

test('shared inventory, soonest expiry, retries, stock minimum and shared lists', async (t) => {
  const server = createMatbod().listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => new Promise((resolve) => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  async function call(path, token, body, status = 200) {
    const response = await fetch(base + path, {
      method: body === undefined ? 'GET' : 'POST',
      headers: {
        ...(token ? { authorization: `Bearer ${token}` } : {}),
        'content-type': 'application/json',
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const result = await response.json();
    assert.equal(response.status, status, JSON.stringify(result));
    return result;
  }

  const password = 'test-passord-2026';
  const owner = (await call('/register', null, { email: 'eier@example.net', password })).token;
  await call('/register', null, { email: 'medlem@example.net', password });
  const member = (await call('/login', null, { email: 'medlem@example.net', password })).token;
  const outsider = (await call('/register', null, { email: 'utenfor@example.net', password })).token;
  const store = await call('/stores', owner, { name: 'Matboden' });
  const prefix = `/stores/${store.id}`;
  const snapshot = (token = owner) => call(prefix + '/snapshot', token);
  const invite = await call(prefix + '/invite', owner, {});
  await call(prefix + '/snapshot', member, undefined, 404);
  await call('/join', member, { code: invite.code });
  await call('/join', outsider, { code: invite.code }, 404);
  await call(prefix + '/invite', member, {}, 403);
  const memberStores = await call('/stores', member);
  assert.deepEqual(memberStores.stores.map((s) => s.name), ['Matboden']);
  assert.equal(memberStores.expiryWarningDays, 10);
  await call('/profile/expiry-warning', member, { days: -1 }, 400);
  await call('/profile/expiry-warning', null, { days: 3 }, 401);
  assert.deepEqual(await call('/profile/expiry-warning', member, { days: 3 }), { expiryWarningDays: 3 });
  const memberOther = (await call('/login', null, { email: 'medlem@example.net', password })).token;
  assert.equal((await call('/stores', memberOther)).expiryWarningDays, 3);
  assert.equal((await call('/stores', owner)).expiryWarningDays, 10);

  const barcode = '012345678901';
  const ean = '0' + barcode;
  const add = (token, operationKey, expiresOn, quantity = 1) =>
    call(prefix + '/stock/add', token, { barcode, operationKey, name: 'Havregryn', minimum: 3, expiresOn, quantity });
  const take = (token, operationKey, status = 200) =>
    call(prefix + '/stock/take', token, { barcode: ean, operationKey }, status);
  await add(owner, 'late', '2027-04-01');
  await add(member, 'soon', '2027-01-02', 2);
  await add(owner, 'no-date', null);
  await add(owner, 'late', '2027-04-01');
  assert.equal((await snapshot()).products[0].quantity, 4);
  const soon = (await snapshot()).batches[0];
  assert.equal(soon.ignoreExpiry, 0);
  const ignore = '/stock/ignore-expiry';
  const toggle = { batchId: soon.id, ignoreExpiry: true };
  await call(prefix + ignore, member, toggle);
  assert.equal((await snapshot()).batches[0].ignoreExpiry, 1);
  assert.equal((await snapshot()).batches[0].expiresOn, soon.expiresOn);
  const otherStore = await call('/stores', member, { name: 'Annen bod' });
  await call(`/stores/${otherStore.id}${ignore}`, member, toggle, 404);
  await call(prefix + ignore, outsider, toggle, 404);

  const [first, retry] = await Promise.all([take(owner, 'take-1'), take(owner, 'take-1')]);
  assert.deepEqual(first, retry);
  assert.equal(first.expiresOn, '2027-01-02');
  assert.deepEqual((await snapshot(member)).lowStock, []);
  const [second, third] = await Promise.all([take(owner, 'take-2'), take(member, 'take-3')]);
  assert.deepEqual([second.expiresOn, third.expiresOn].sort(), ['2027-01-02', '2027-04-01']);

  const { products, lowStock, lists } = await snapshot(member);
  const product = products[0];
  assert.equal(product.quantity, 1);
  assert.deepEqual(lowStock, [{ productId: product.id, name: 'Havregryn', quantity: 2, checked: 0 }]);
  await call(prefix + '/restock', member, { id: product.id, quantity: 2, checked: true });
  assert.equal((await snapshot()).lowStock[0].checked, 1);
  assert.equal((await take(owner, 'take-4')).expiresOn, null);
  assert.equal((await snapshot()).lowStock[0].checked, 0);
  await take(owner, 'take-5', 404);
  await call(prefix + '/stock/add', member, {
    barcode, operationKey: 'refill', expiresOn: '2027-06-01',
    quantity: 3, ignoreExpiry: true,
  });
  const refilled = (await snapshot()).batches[0];
  assert.equal(refilled.ignoreExpiry, 1);
  await call(prefix + ignore, owner, { batchId: refilled.id, ignoreExpiry: false });
  assert.equal((await snapshot(member)).batches[0].ignoreExpiry, 0);
  assert.deepEqual((await snapshot()).lowStock, []);
  await call(prefix + '/minimum', member, { id: product.id, minimum: 4 });
  assert.equal((await snapshot()).lowStock[0].quantity, 1);

  assert.equal(lists[0].name, 'Handleliste');
  const list = await call(prefix + '/lists', member, { name: 'Helg' });
  await call(prefix + '/items', owner, { listId: list.id, name: 'Epler', quantity: 2 });
  const item = (await snapshot(member)).items[0];
  await call(prefix + '/items/' + item.id, outsider, { checked: true }, 404);
  await call(prefix + '/items/' + item.id, member, { checked: true });
  assert.equal((await snapshot()).items[0].checked, 1);
  await call(prefix + '/items/' + item.id, owner, { remove: true });
  assert.deepEqual((await snapshot(member)).items, []);
  await call('/logout', member, {});
  await call('/stores', member, undefined, 401);
});

async function startTestServer(t, options) {
  const server = createMatbod(options).listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => new Promise((resolve) => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  async function call(path, token, body, status = 200) {
    const response = await fetch(base + path, {
      method: body === undefined ? 'GET' : 'POST',
      headers: {
        ...(token ? { authorization: `Bearer ${token}` } : {}),
        'content-type': 'application/json',
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const type = response.headers.get('content-type');
    const result = type.includes('json')
      ? await response.json()
      : type.startsWith('image/') ? Buffer.from(await response.arrayBuffer()) : await response.text();
    assert.equal(response.status, status, JSON.stringify(result));
    return result;
  }
  return call;
}

test('shared pictures stay private pending approval and hide after distinct reports', async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'matbod-images-'));
  const database = join(folder, 'matbod.sqlite');
  let screen;
  let finishScreen;
  let screenSignal;
  function holdScreen() {
    screen = new Promise((resolve) => { finishScreen = resolve; });
  }
  holdScreen();
  const call = await startTestServer(t, {
    database,
    env: {
      MATBOD_IMAGE_AI_MODEL: 'test-model', MATBOD_IMAGE_AI_URL: 'http://ollama.test:11434',
    },
    screenImage: (_, __, signal) => {
      screenSignal = signal;
      return screen;
    },
    fetchProduct: async () => Response.json({
      product: {
        product_name: 'Yoghurt',
        image_front_small_url: 'https://images.openfoodfacts.org/images/products/example.jpg',
      },
    }),
  });
  t.after(() => rmSync(folder, { recursive: true, force: true }));
  const register = async (email) => (await call('/register', null, { email, password: 'image-test-password' })).token;
  const owner = await register('owner@example.net');
  const other = await register('other@example.net');
  const admin = await register('image-admin@example.net');
  const db = new DatabaseSync(database);
  db.prepare('INSERT INTO image_admins (user_id) SELECT id FROM users WHERE email = ?').run('image-admin@example.net');
  db.close();
  assert.equal((await call('/stores', admin)).imageAdmin, true);
  await call('/admin/product-images', owner, undefined, 403);

  async function stock(token) {
    const store = await call('/stores', token, { name: 'Matbod' });
    const path = '/stores/' + store.id;
    const snapshot = () => call(path + '/snapshot', token);
    await call(path + '/stock/add', token, {
      operationKey: 'first', barcode: '4006381333931', name: 'Yoghurt', quantity: 1,
    });
    const id = (await snapshot()).products[0].id;
    return {
      snapshot,
      action: (action, data = {}, status = 200) =>
        call(path + '/product-images/' + action, token, { productId: id, ...data }, status),
    };
  }
  const first = await stock(owner);
  const second = await stock(other);
  await first.action('catalog');
  const catalogId = (await second.snapshot()).products[0].imageId;
  assert.match((await call('/product-images/' + catalogId, other)).url, /^https:\/\/images\.openfoodfacts\.org\//);
  await first.action('report', { imageId: catalogId });
  await second.action('report', { imageId: catalogId });
  await call('/admin/product-images', admin, { imageId: catalogId, action: 'delete' });
  await first.action('catalog');
  assert.equal((await second.snapshot()).products[0].imageId, null);

  const data = execFileSync('magick', ['-size', '640x480', 'xc:orange', 'png:-']).toString('base64');
  await first.action('upload', { data });
  const queued = (await first.snapshot()).products[0];
  assert.equal(queued.imageAiState, 'queued');
  assert.ok((await call('/product-images/' + queued.pendingImageId, owner)).data);
  await call('/product-images/' + queued.pendingImageId, other, undefined, 404);
  finishScreen('block');
  async function waitForImageState(state, id) {
    for (let attempt = 0; attempt < 30; attempt++) {
      const { images } = await call('/admin/product-images', admin);
      const image = images.find((item) => item.id === id);
      if (image?.aiState === state) return image;
      await delay(10);
    }
    assert.fail('Image did not reach ' + state);
  }
  await waitForImageState('block', queued.pendingImageId);
  await call('/product-images/' + queued.pendingImageId, admin, undefined, 404);
  holdScreen();
  await first.action('upload', { data });
  const { pendingImageId: id, imageId } = (await first.snapshot()).products[0];
  assert.equal(imageId, null);
  assert.equal((await second.snapshot()).products[0].pendingImageId, null);
  const file = '/product-images/' + id;
  assert.ok(Buffer.from((await call(file, owner)).data, 'base64').length <= 65536);
  await call(file, other, undefined, 404);
  finishScreen('pass');
  assert.equal((await waitForImageState('pass', id)).aiChecked, 1);
  await call(file + '/thumbnail', owner, undefined, 404);
  await call('/admin/product-images', admin, { imageId: id, action: 'approve' });
  assert.equal((await second.snapshot()).products[0].imageId, id);
  assert.ok((await call(file, other)).data);
  const thumbnail = await call(file + '/thumbnail', other);
  assert.ok(thumbnail.length <= 65536);
  assert.deepEqual([...thumbnail.subarray(0, 3)], [255, 216, 255]);
  assert.equal((await first.action('report', { imageId: id })).hidden, false);
  assert.equal((await first.action('report', { imageId: id })).hidden, false);
  assert.equal((await second.action('report', { imageId: id })).hidden, true);
  await call(file, owner, undefined, 404);
  await call(file + '/thumbnail', other, undefined, 404);
  assert.equal((await second.snapshot()).products[0].imageId, null);
  assert.equal((await call('/admin/product-images', admin)).images[0].reports, 2);
  await call('/admin/product-images', admin, { imageId: id, action: 'delete' });
  await call(file, admin, undefined, 404);

  holdScreen();
  screenSignal = null;
  await first.action('upload', { data });
  const replacement = (await first.snapshot()).products[0].pendingImageId;
  for (let attempt = 0; attempt < 30 && !screenSignal; attempt++) await delay(10);
  assert.ok(screenSignal);
  await call('/admin/product-images', admin, { imageId: replacement, action: 'approve' });
  assert.equal(screenSignal.aborted, true);
  finishScreen('block');
  const approved = (await second.snapshot()).products[0];
  assert.equal(approved.imageId, replacement);
  assert.ok((await call('/product-images/' + replacement, other)).data);
});

test('Ollama starts without an initial delay and can still be overridden', async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'matbod-image-grace-'));
  const database = join(folder, 'matbod.sqlite');
  let checks = 0;
  let finish;
  const decision = new Promise((resolve) => { finish = resolve; });
  const call = await startTestServer(t, {
    database,
    env: { MATBOD_IMAGE_AI_MODEL: 'test-model', MATBOD_IMAGE_AI_URL: 'http://ollama.test:11434' },
    screenImage: () => { checks++; return decision; },
  });
  t.after(() => rmSync(folder, { recursive: true, force: true }));
  const owner = (await call('/register', null, { email: 'reviewer@example.net', password: 'image-test-password' })).token;
  const db = new DatabaseSync(database);
  try {
    db.prepare('INSERT INTO image_admins (user_id) SELECT id FROM users WHERE email = ?').run('reviewer@example.net');
    const { id: storeId } = await call('/stores', owner, { name: 'Matbod' });
    const path = '/stores/' + storeId;
    await call(path + '/stock/add', owner, {
      operationKey: 'first', barcode: '4006381333931', name: 'Yoghurt', quantity: 1,
    });
    const product = (await call(path + '/snapshot', owner)).products[0];
    const data = execFileSync('magick', ['-size', '96x96', 'xc:orange', 'png:-']).toString('base64');
    await call(path + '/product-images/upload', owner, { productId: product.id, data });
    const image = db.prepare('SELECT id, ai_next_at AS next FROM product_images').get();
    assert.equal(image.next, 0);
    for (let attempt = 0; attempt < 30 && checks === 0; attempt++) await delay(10);
    assert.equal(checks, 1);
    await call('/admin/product-images', owner, { imageId: image.id, action: 'approve' });
    assert.equal(db.prepare('SELECT ai_state FROM product_images WHERE id = ?').get(image.id).ai_state, 'skipped');
  } finally {
    finish('pass');
    db.close();
  }
});

test('email invitations work after registration and only for the intended account', async (t) => {
  const sent = [];
  const fingerprint = Array(32).fill('AA').join(':');
  const call = await startTestServer(t, {
    env: {
      MATBOD_PUBLIC_URL: 'https://matbod.example.net',
      MATBOD_ANDROID_CERT_FINGERPRINTS: fingerprint,
      MATBOD_IOS_APP_ID: 'ABCDE12345.no.arildb.matbod',
    },
    sendInvitation: async (message) => sent.push(message),
  });
  const password = 'invite-test-password';
  const owner = (await call('/register', null, { email: 'owner@example.net', password })).token;
  const other = (await call('/register', null, { email: 'other@example.net', password })).token;
  const store = await call('/stores', owner, { name: 'Testbod' });
  const path = '/stores/' + store.id;
  const email = 'invited@example.net';
  assert.equal((await call('/stores', owner)).emailInvitations, true);
  await call(path + '/invite/email', other, { email }, 404);
  await call(path + '/invite/email', owner, { email: email.toUpperCase() });
  const [mail] = sent;
  assert.equal(mail.email, email);
  const link = new URL(mail.link);
  assert.equal(link.pathname, '/invite');
  assert.equal(link.search, '');
  const token = link.hash.slice(1);
  await call('/join/email', other, { token }, 403);
  await call('/join/email', null, { token }, 401);
  const recipient = (await call('/register', null, { email, password })).token;
  assert.deepEqual(await call('/join/email', recipient, { token }), store);
  assert.deepEqual(await call('/join/email', recipient, { token }), store);
  assert.equal((await call('/stores', recipient)).stores[0].name, 'Testbod');
  const member = (await call(path + '/members', owner)).members.find((user) => user.email === email);
  await call(path + '/members/remove', owner, { userId: member.id });
  await call('/join/email', recipient, { token }, 404);
  assert.equal((await call('/.well-known/assetlinks.json'))[0].target.sha256_cert_fingerprints[0], fingerprint);
  assert.equal((await call('/.well-known/apple-app-site-association')).applinks.details[0].appID, 'ABCDE12345.no.arildb.matbod');
});

test('admins can log out, suspend and reset accounts without exposing password hashes', async (t) => {
  const folder = mkdtempSync(join(tmpdir(), 'matbod-administration-'));
  const database = join(folder, 'matbod.sqlite');
  const call = await startTestServer(t, { database });
  t.after(() => rmSync(folder, { recursive: true, force: true }));
  const password = 'starter-password';
  const email = 'client@example.net';
  const admin = (await call('/register', null, { email: 'admin@example.net', password })).token;
  const user = (await call('/register', null, { email, password })).token;
  const db = new DatabaseSync(database);
  db.prepare('INSERT INTO app_admins (user_id) SELECT id FROM users WHERE email = ?').run('admin@example.net');
  db.close();
  await call('/admin/users', user, undefined, 403);
  assert.equal((await call('/stores', admin)).imageAdmin, true);
  const { users } = await call('/admin/users', admin);
  const account = users.find((entry) => entry.email === email);
  assert.equal(account.sessions, 1);
  assert.equal(account.hasPassword, 1);
  assert.equal('password_hash' in account, false);
  const manage = (action, status = 200) => call('/admin/users', admin, { userId: account.id, action }, status);
  await call('/admin/users', admin, { userId: users.find((u) => u.administrator).id, action: 'suspend' }, 403);
  await manage('sign-out');
  await call('/stores', user, undefined, 401);
  const session = (await call('/login', null, { email, password })).token;
  await manage('suspend');
  await call('/stores', session, undefined, 401);
  await call('/login', null, { email, password }, 403);
  await manage('restore');
  const normal = (await call('/login', null, { email, password })).token;
  const { code } = await manage('reset-password');
  await call('/stores', normal, undefined, 401);
  await call('/login', null, { email, password }, 401);
  const newPassword = 'replacement-password';
  const reset = (status) => call('/auth/reset-password', null, { email, code, newPassword }, status);
  assert.ok((await reset(200)).token);
  await reset(400);
  await call('/login', null, { email, password }, 401);
  assert.ok((await call('/login', null, { email, password: newPassword })).token);
});

test('password change revokes other sessions; members can be removed, leave, and inherit a shared store', async (t) => {
  const call = await startTestServer(t);
  const password = 'old-password';
  const newPassword = 'new-password';
  const register = async (email) => (await call('/register', null, { email, password })).token;
  const owner = await register('owner@example.com');
  const ownerOther = (await call('/login', null, { email: 'owner@example.com', password })).token;
  const member = await register('member@example.com');
  const solo = await call('/stores', owner, { name: 'Enslig bod' });
  const store = await call('/stores', owner, { name: 'Felles bod' });
  const path = `/stores/${store.id}`;
  const invite = async () => (await call(path + '/invite', owner, {})).code;
  const join = async () => call('/join', member, { code: await invite() });

  await call('/profile/password', owner, { password: 'wrong-password', newPassword }, 401);
  await call('/profile/password', owner, { password, newPassword });
  await call('/profile', ownerOther, undefined, 401);
  assert.equal((await call('/profile', owner)).hasPassword, true);
  await call('/login', null, { email: 'owner@example.com', password }, 401);
  await call('/login', null, { email: 'owner@example.com', password: newPassword });

  await join();
  const members = (await call(path + '/members', owner)).members;
  assert.deepEqual(members.map((m) => m.email), ['owner@example.com', 'member@example.com']);
  await call(path + '/members', member, undefined, 403);
  await call(path + '/members/remove', member, { userId: members[0].id }, 403);
  const unusedCode = await invite();
  await call(path + '/members/remove', owner, { userId: members[1].id });
  await call(path + '/snapshot', member, undefined, 404);
  await call('/join', member, { code: unusedCode }, 404);
  await join();
  await call(path + '/leave', owner, { confirm: true, successor: null }, 409);
  await call(path + '/leave', member, { confirm: true });
  await call(path + '/snapshot', member, undefined, 404);
  await join();

  const transfer = await call('/stores', owner, { name: 'Overføring' });
  const transferPath = `/stores/${transfer.id}`;
  await call('/join', member, { code: (await call(transferPath + '/invite', owner, {})).code });
  await call(transferPath + '/leave', owner, { confirm: true, successor: members[1].id });
  assert.equal((await call(transferPath + '/snapshot', member)).owner, 1);
  await call(transferPath + '/snapshot', owner, undefined, 404);

  for (const prefix of [path, `/stores/${solo.id}`]) {
    const list = await call(prefix + '/lists', owner, { name: 'Helgeliste' });
    await call(prefix + '/items', owner, { listId: list.id, name: 'Ris', quantity: 1 });
    await call(prefix + '/stock/add', owner, {
      barcode: '1234', operationKey: 'first', name: 'Fisk', minimum: 2, quantity: 1,
    });
    const id = (await call(prefix + '/snapshot', owner)).products[0].id;
    await call(prefix + '/restock', owner, { id, quantity: 1, checked: true });
  }

  await call('/profile/delete', owner, { password: newPassword }, 400);
  await call('/profile/delete', owner, { password: newPassword, confirm: true });
  await call('/profile', owner, undefined, 401);
  await call('/login', null, { email: 'owner@example.com', password: newPassword }, 401);
  const result = await call(path + '/snapshot', member);
  assert.equal(result.owner, 1);
  assert.equal(result.products[0].name, 'Fisk');
  assert.equal(result.items[0].name, 'Ris');
  assert.equal((await call('/stores', member)).stores.some((entry) => entry.id === solo.id), false);
  await call(path + '/leave', member, { confirm: true });
  assert.equal((await call('/stores', member)).stores.length, 1);
});

test('Google and Facebook OAuth state, account linking, one-time completion and social account deletion', async (t) => {
  const env = {
    MATBOD_PUBLIC_URL: 'https://matbod.example.com',
    GOOGLE_CLIENT_ID: 'google-client',
    GOOGLE_CLIENT_SECRET: 'google-secret',
    FACEBOOK_CLIENT_ID: 'facebook-client',
    FACEBOOK_CLIENT_SECRET: 'facebook-secret',
    FACEBOOK_GRAPH_VERSION: 'v25.0',
  };
  const call = await startTestServer(t, {
    env,
    exchangeOAuth: async (provider, config, redirect, code, verifier) => {
      assert.equal(config.secret, `${provider}-secret`);
      assert.equal(redirect, `https://matbod.example.com/oauth/${provider}/callback`);
      assert.match(verifier, /^[A-Za-z0-9_-]{43}$/);
      return { subject: provider + code, email: code === 'existing' ? 'local@example.com' : 'social@example.com' };
    },
  });
  const options = await call('/auth/options');
  assert.deepEqual(options.providers, ['google', 'facebook']);
  assert.equal(options.deletionUrl, 'https://matbod.example.com/delete-account');
  assert.match(await call('/delete-account'), /Slett konto i Matbod/);
  assert.match(await call('/delete-account.js'), /profile\/delete/);
  const password = 'local-password';
  const local = (await call('/register', null, { email: 'local@example.com', password })).token;
  await call('/oauth/start', null, { provider: 'other' }, 404);
  async function begin(provider, code, linkToken = null) {
    const { url, ticket } = await call(
      linkToken ? '/profile/link' : '/oauth/start', linkToken, { provider, ...(linkToken ? { password } : {}) },
    );
    const browser = new URL(url);
    assert.equal(browser.searchParams.has('client_secret'), false);
    if (provider === 'google') assert.equal(browser.searchParams.get('code_challenge_method'), 'S256');
    assert.deepEqual(await call('/oauth/finish', null, { ticket }), { pending: true });
    const state = browser.searchParams.get('state');
    const wrong = provider === 'google' ? 'facebook' : 'google';
    assert.match(await call(`/oauth/${wrong}/callback?state=${state}&code=${code}`), /avbrutt/);
    assert.match(await call(`/oauth/${provider}/callback?state=${state}&code=${code}`), /bekreftet/);
    assert.match(await call(`/oauth/${provider}/callback?state=${state}&code=${code}`), /avbrutt/);
    return ticket;
  }
  const collision = await begin('google', 'existing');
  await call('/oauth/finish', null, { ticket: collision }, 409);
  await call('/profile/link', local, { provider: 'google', password: 'wrong-password' }, 401);
  const linked = await begin('google', 'existing', local);
  assert.deepEqual(await call('/oauth/finish', null, { ticket: linked }), { linked: true });
  assert.deepEqual((await call('/profile', local)).linked, ['google']);
  const signIn = await begin('google', 'existing');
  assert.equal((await call('/oauth/finish', null, { ticket: signIn })).email, 'local@example.com');
  await call('/oauth/finish', null, { ticket: signIn }, 410);

  const first = await begin('facebook', 'new');
  const social = (await call('/oauth/finish', null, { ticket: first })).token;
  assert.equal((await call('/profile', social)).hasPassword, false);
  await call('/profile/delete', social, { confirm: true });
  await call('/profile', social, undefined, 401);
  const second = await begin('facebook', 'new');
  const createdAgain = (await call('/oauth/finish', null, { ticket: second })).token;
  assert.notEqual(social, createdAgain);
  assert.deepEqual((await call('/stores', createdAgain)).stores, []);
});

test('ownership follows membership order, including when a member rejoins', async (t) => {
  const call = await startTestServer(t);
  const password = 'join-order-test';
  const register = async (name) => (await call('/register', null, { email: name + '@example.net', password })).token;
  const owner = await register('owner');
  const oldestAccount = await register('oldest-account');
  const firstMember = await register('first-member');
  const middleMember = await register('middle-member');
  const store = await call('/stores', owner, { name: 'Matbod' });
  const path = '/stores/' + store.id;
  const join = async (token) =>
    call('/join', token, { code: (await call(path + '/invite', owner, {})).code });

  await join(firstMember);
  await join(middleMember);
  await join(oldestAccount);
  const { members } = await call(path + '/members', owner);
  assert.deepEqual(members.map((member) => member.email), [
    'owner@example.net', 'first-member@example.net', 'middle-member@example.net', 'oldest-account@example.net',
  ]);
  await call(path + '/leave', owner, { confirm: true, successor: members[3].id }, 409);
  await call(path + '/leave', firstMember, { confirm: true });
  await join(firstMember);
  await call('/profile/delete', owner, { confirm: true, password });
  assert.equal((await call(path + '/snapshot', middleMember)).owner, 1);
  assert.equal((await call(path + '/snapshot', firstMember)).owner, 0);
  await call(path + '/leave', middleMember, { confirm: true });
  assert.equal((await call(path + '/snapshot', oldestAccount)).owner, 1);
});

test('barcode lookup uses household names first and degrades to manual entry', async (t) => {
  const requests = [];
  const call = await startTestServer(t, {
    fetchProduct: async (url, options) => {
      requests.push(url.pathname);
      assert.equal(url.hostname, 'world.openfoodfacts.org');
      assert.ok(options.headers['User-Agent'].startsWith('Matbod/'));
      if (url.pathname.endsWith('4006381333931')) {
        return Response.json({ product: { product_name: 'Generic', product_name_nb: 'Norsk varenavn' } });
      }
      if (url.pathname.endsWith('12345678')) return new Response(null, { status: 404 });
      throw Error('Connection interrupted');
    },
  });
  const password = 'barcode-lookup-test';
  const owner = (await call('/register', null, { email: 'barcode@example.net', password })).token;
  const other = (await call('/register', null, { email: 'other@example.net', password })).token;
  const store = await call('/stores', owner, { name: 'Matbod' });
  const path = '/stores/' + store.id;
  const lookup = (code, token = owner, status = 200) =>
    call(path + '/product-lookup?barcode=' + code, token, undefined, status);

  await lookup('4006381333931', other, 404);
  assert.deepEqual(requests, []);
  assert.deepEqual(await lookup('4006381333931'), { name: 'Norsk varenavn', source: 'open-food-facts' });
  await call(path + '/stock/add', owner, {
    barcode: '4006381333931', name: 'Mitt navn', operationKey: 'manual-name', quantity: 1,
  });
  assert.deepEqual(await lookup('4006381333931'), { name: 'Mitt navn', source: 'matbod' });
  assert.equal(requests.length, 1);
  for (const code of ['12345678', '012345678901', 'MATBOD-1']) {
    assert.deepEqual(await lookup(code), { name: null, source: null });
  }
  assert.deepEqual(requests, [
    '/api/v2/product/4006381333931', '/api/v2/product/12345678', '/api/v2/product/0012345678901',
  ]);
});

test('privacy page is public without exposing settings beyond its configured contact', async (t) => {
  const call = await startTestServer(t, {
    env: {
      MATBOD_PUBLIC_URL: 'https://matbod.example.net',
      MATBOD_PRIVACY_CONTROLLER: 'Matbod <Eksempel>',
      MATBOD_PRIVACY_EMAIL: 'privacy@example.net',
      MATBOD_PRIVACY_WEB_PROVIDER: 'Provider & Co',
      MATBOD_PRIVACY_BACKUP_RETENTION: 'Kopier roteres etter 14 dager.',
    },
  });
  const page = await call('/privacy');
  assert.match(page, /Personvernerklæring for Matbod/);
  assert.match(page, /Matbod &lt;Eksempel&gt;/);
  assert.match(page, /mailto:privacy@example.net/);
  assert.match(page, /Provider &amp; Co/);
  assert.match(page, /Kopier roteres etter 14 dager/);
  assert.match(page, /https:\/\/matbod.example.net\/delete-account/);
  assert.equal(await call('/privacy/'), page);
  assert.equal((await call('/auth/options')).privacyUrl, 'https://matbod.example.net/privacy');
});

test('manual items can be added without barcodes and taken out by product ID', async (t) => {
  const call = await startTestServer(t);
  const { token } = await call('/register', null, {
    email: 'manual@example.net', password: 'manual-stock-password',
  });
  const { id } = await call('/stores', token, { name: 'Kjøkken' });
  const prefix = '/stores/' + id;
  const first = { name: 'Hjemmelaget suppe', operationKey: 'manual-1', quantity: 2,
    minimum: 4, expiresOn: '2027-02-04' };
  await call(prefix + '/stock/add', token, first);
  await call(prefix + '/stock/add', token, first);
  await call(prefix + '/stock/add', token, {
    name: 'HJEMMELAGET   SUPPE', operationKey: 'manual-2', quantity: 1, expiresOn: '2027-01-04',
  });
  let snapshot = await call(prefix + '/snapshot', token);
  assert.equal(snapshot.products.length, 1);
  const product = snapshot.products[0];
  assert.equal(product.quantity, 3);
  assert.equal(snapshot.lowStock[0].quantity, 1);
  const take = { productId: product.id, operationKey: 'manual-take' };
  const result = await call(prefix + '/stock/take', token, take);
  assert.equal(result.expiresOn, '2027-01-04');
  assert.deepEqual(await call(prefix + '/stock/take', token, take), result);
  snapshot = await call(prefix + '/snapshot', token);
  assert.equal(snapshot.products[0].quantity, 2);
  const other = await call('/stores', token, { name: 'Vaskerom' });
  const otherPath = '/stores/' + other.id;
  await call(otherPath + '/stock/take', token, take, 404);
  await call(otherPath + '/stock/add', token, {
    name: 'Vaskemiddel', operationKey: 'manual-other', quantity: 1, minimum: 2,
  });
  const otherSnapshot = await call(otherPath + '/snapshot', token);
  assert.deepEqual(otherSnapshot.products.map((item) => item.name), ['Vaskemiddel']);
  assert.equal(otherSnapshot.batches[0].expiresOn, null);
  assert.equal(otherSnapshot.lowStock[0].quantity, 1);
  assert.deepEqual((await call(prefix + '/snapshot', token)).products.map((item) => item.name), ['Hjemmelaget suppe']);
});

test('deleting a stocked product clears its batches and restock entry without deleting manual list items', async (t) => {
  const call = await startTestServer(t);
  const { token } = await call('/register', null, { email: 'stock@example.net', password: 'stock-password' });
  const { id } = await call('/stores', token, { name: 'Matbod' });
  const prefix = '/stores/' + id;
  const snapshot = () => call(prefix + '/snapshot', token);
  const barcode = '4006381333931';
  const add = (operationKey, expiresOn) => call(prefix + '/stock/add', token, {
    barcode, name: 'Kaffe', quantity: 2, minimum: 6, operationKey, expiresOn,
  });
  await add('first', '2027-01-01');
  await add('second', '2027-02-01');
  const before = await snapshot();
  const productId = before.products[0].id;
  await call(prefix + '/restock', token, { id: productId, quantity: 2, checked: true });
  await call(prefix + '/items', token, { listId: before.lists[0].id, name: 'Melk', quantity: 1 });
  const request = { productId, quantity: 4, operationKey: 'delete-this' };
  const other = await call('/stores', token, { name: 'Annen bod' });
  await call('/stores/' + other.id + '/stock/delete', token, request, 404);
  await call(prefix + '/stock/delete', token, { ...request, quantity: 3 }, 409);
  assert.equal((await snapshot()).products[0].quantity, 4);
  assert.deepEqual(await call(prefix + '/stock/delete', token, request), { name: 'Kaffe', quantity: 4 });
  const after = await snapshot();
  assert.deepEqual(after.products, []);
  assert.deepEqual(after.batches, []);
  assert.deepEqual(after.lowStock, []);
  assert.equal(after.items[0].name, 'Melk');

  await add('new-stock', null);
  const replacement = (await snapshot()).products[0];
  assert.ok(replacement.id > productId);
  await call(prefix + '/stock/delete', token, request);
  assert.equal((await snapshot()).products[0].quantity, 2);
});

test('automatic shopping entries can be dismissed and restored without deleting pantry stock', async (t) => {
  const call = await startTestServer(t);
  const { token } = await call('/register', null, { email: 'restock@example.net', password: 'restock-password' });
  const { id } = await call('/stores', token, { name: 'Matbod' });
  const path = '/stores/' + id;
  const snapshot = () => call(path + '/snapshot', token);
  const add = (operationKey) => call(path + '/stock/add', token, {
    barcode: '1234', operationKey, name: 'Kaffe', quantity: 2, minimum: 6,
  });
  await add('first');
  const before = await snapshot();
  const request = { id: before.products[0].id, quantity: 4 };
  const update = (change, status = 200) => call(path + '/restock', token, { ...request, ...change }, status);
  await update({ checked: true });
  await update({ dismissed: true, quantity: 1 }, 409);
  await update({ dismissed: true });
  let after = await snapshot();
  assert.deepEqual(after.lowStock, []);
  assert.equal(after.products[0].quantity, 2);
  assert.equal(after.products[0].minimum, 6);
  assert.equal(after.products[0].restockDismissed, 1);
  await update({ checked: false });
  assert.deepEqual((await snapshot()).lowStock, []);
  await update({ dismissed: false });
  assert.deepEqual((await snapshot()).lowStock, [
    { productId: request.id, name: 'Kaffe', quantity: 4, checked: 0 },
  ]);
  await update({ dismissed: true });
  await add('new-stock');
  after = await snapshot();
  assert.equal(after.products[0].restockDismissed, 0);
  assert.equal(after.lowStock[0].quantity, 2);
});

test('shopping receipts update stock and the selected list in one operation', async (t) => {
  const call = await startTestServer(t);
  const { token } = await call('/register', null, { email: 'receipt@example.net', password: 'stock-password' });
  const store = await call('/stores', token, { name: 'Spiskammer' });
  const other = await call('/stores', token, { name: 'Kjeller' });
  const path = '/stores/' + store.id;
  const snapshot = () => call(path + '/snapshot', token);
  const { lists: [list] } = await snapshot();
  await call(path + '/items', token, { listId: list.id, name: 'Kaffe', quantity: 2 });
  const shoppingItem = (await snapshot()).items[0];
  const receipt = {
    barcode: '1234', name: 'Kaffe', quantity: 1, minimum: 2, operationKey: 'first', shoppingItem,
  };
  await call('/stores/' + other.id + '/stock/add', token, receipt, 409);
  await call(path + '/stock/add', token, receipt);
  await call(path + '/stock/add', token, receipt);
  const partial = await snapshot();
  assert.equal(partial.items[0].quantity, 1);
  assert.equal(partial.products[0].quantity, 1);
  assert.equal(partial.lowStock[0].quantity, 1);
  await call(path + '/stock/add', token, { ...receipt, operationKey: 'stale' }, 409);
  await call(path + '/stock/add', token, {
    ...receipt, operationKey: 'second', shoppingItem: partial.items[0],
  });
  const after = await snapshot();
  assert.deepEqual(after.items, []);
  assert.deepEqual(after.lowStock, []);
  assert.equal(after.products[0].quantity, 2);
});

test('quantity corrections preserve dated stock and take the earliest batch first', async (t) => {
  const call = await startTestServer(t);
  const { token } = await call('/register', null, { email: 'quantity@example.net', password: 'stock-password' });
  const store = await call('/stores', token, { name: 'Matbod' });
  const path = '/stores/' + store.id;
  const snapshot = () => call(path + '/snapshot', token);
  for (const expiresOn of ['2027-01-01', '2027-04-01']) {
    await call(path + '/stock/add', token, {
      barcode: '1234', name: 'Kaffe', quantity: 2, minimum: 2, operationKey: expiresOn, expiresOn,
    });
  }
  const productId = (await snapshot()).products[0].id;
  const edit = (expectedQuantity, quantity, operationKey, status = 200) =>
    call(path + '/stock/quantity', token, { productId, expectedQuantity, quantity, operationKey }, status);
  await edit(3, 2, 'stale', 409);
  await edit(4, 1, 'down');
  assert.deepEqual((await snapshot()).batches.map(({ expiresOn, quantity }) => [expiresOn, quantity]), [['2027-04-01', 1]]);
  await edit(1, 3, 'up');
  await edit(1, 3, 'up');
  const after = await snapshot();
  assert.deepEqual(after.batches.map(({ expiresOn, quantity }) => [expiresOn, quantity]), [['2027-04-01', 1], [null, 2]]);
  assert.deepEqual(after.lowStock, []);
  await edit(3, 0, 'empty');
  assert.deepEqual((await snapshot()).batches, []);
  assert.equal((await snapshot()).lowStock[0].quantity, 2);
});

test('expiry corrections apply to the chosen batch and change which unit is taken first', async (t) => {
  const call = await startTestServer(t);
  const { token } = await call('/register', null, { email: 'expiry@example.net', password: 'stock-password' });
  const store = await call('/stores', token, { name: 'Matbod' });
  const otherStore = await call('/stores', token, { name: 'Ekstrabod' });
  const path = '/stores/' + store.id;
  const snapshot = () => call(path + '/snapshot', token);
  for (const expiresOn of ['2027-04-01', '2027-05-01']) {
    await call(path + '/stock/add', token, {
      barcode: '1234', name: 'Kaffe', quantity: 2, minimum: 1, operationKey: expiresOn, expiresOn,
    });
  }
  const before = await snapshot();
  const productId = before.products[0].id;
  const batchId = before.batches[1].id;
  const edit = { productId, batchId, expiresOn: '2027-03-01', expectedExpiresOn: '2027-05-01' };
  await call('/stores/' + otherStore.id + '/stock/expiry', token, edit, 404);
  await call(path + '/stock/expiry', token, { ...edit, expiresOn: '2027-02-30' }, 400);
  await call(path + '/stock/expiry', token, edit);
  await call(path + '/stock/expiry', token, edit);
  await call(path + '/stock/expiry', token, { ...edit, expiresOn: null }, 409);
  assert.deepEqual((await snapshot()).batches.map(({ id, expiresOn, quantity }) => [id, expiresOn, quantity]), [
    [batchId, '2027-03-01', 2], [before.batches[0].id, '2027-04-01', 2],
  ]);
  const taken = await call(path + '/stock/take', token, { productId, operationKey: 'take' });
  assert.equal(taken.expiresOn, '2027-03-01');
  await call(path + '/stock/expiry', token, { ...edit, expiresOn: null, expectedExpiresOn: taken.expiresOn });
  await call(path + '/minimum', token, { id: productId, minimum: 4 });
  const after = await snapshot();
  assert.deepEqual(after.batches.map(({ expiresOn, quantity }) => [expiresOn, quantity]), [
    ['2027-04-01', 2], [null, 1],
  ]);
  assert.equal(after.products[0].minimum, 4);
  assert.equal(after.lowStock[0].quantity, 1);
});
