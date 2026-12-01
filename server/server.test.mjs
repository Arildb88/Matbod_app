import assert from 'node:assert/strict';
import { once } from 'node:events';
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
  assert.deepEqual((await call('/stores', member)).stores.map((s) => s.name), ['Matboden']);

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
  await add(member, 'refill', '2027-06-01', 3);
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
