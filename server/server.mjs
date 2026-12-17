import { createHash, randomBytes, scrypt, timingSafeEqual } from 'node:crypto';
import { mkdirSync, readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { dirname, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { promisify } from 'node:util';
import { createOAuth } from './oauth.mjs';
import { createProductCatalog } from './catalog.mjs';
import { privacyPage } from './privacy.mjs';
import { createImages, imageRequestLimit } from './images.mjs';
import { appLinkDocument, createInvitationMail } from './invitations.mjs';

const derive = promisify(scrypt);
const token = () => randomBytes(32).toString('base64url');
const digest = (value) => createHash('sha256').update(value).digest('hex');

class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

function label(value, field, limit = 100) {
  if (typeof value !== 'string' || !value.trim() || value.trim().length > limit) {
    throw new HttpError(400, `Sjekk feltet «${field}» (maks ${limit} tegn).`);
  }
  return value.trim();
}

function count(value, min) {
  if (!Number.isInteger(value) || value < min || value > 9999) {
    throw new HttpError(400, `Oppgi et helt antall fra ${min} til 9999.`);
  }
  return value;
}

function barcode(value) {
  const code = label(value, 'strekkode', 64);
  if (!/^[0-9A-Za-z._-]+$/.test(code)) {
    throw new HttpError(400, 'Strekkoden inneholder tegn som ikke støttes.');
  }
  // UPC-A and EAN-13 with leading zero represent the same GTIN.
  return /^\d{12}$/.test(code) ? `0${code}` : code;
}

function countId(value) {
  if (!Number.isSafeInteger(value) || value < 1) throw new HttpError(400, 'Ugyldig ID.');
  return value;
}

function publicLink(value) {
  try {
    const uri = new URL(value);
    return uri.protocol === 'https:' && !uri.username && !uri.password ? uri.href : null;
  } catch {
    return null;
  }
}

function expiry(value) {
  if (value == null) return null;
  if (typeof value === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(value)) {
    const parsed = new Date(value);
    if (!Number.isNaN(parsed.valueOf()) && parsed.toISOString().slice(0, 10) === value) {
      return value;
    }
  }
  throw new HttpError(400, 'Velg en gyldig utløpsdato.');
}

async function readJson(request, limit = 16384) {
  let size = 0;
  const chunks = [];
  for await (const chunk of request) {
    size += chunk.length;
    if (size > limit) throw new HttpError(413, 'Forespørselen er for stor.');
    chunks.push(chunk);
  }
  try {
    const data = JSON.parse(Buffer.concat(chunks).toString() || '{}');
    if (data && typeof data === 'object' && !Array.isArray(data)) return data;
  } catch {
    // The status and message are shared with JSON values of the wrong shape.
  }
  throw new HttpError(400, 'Kunne ikke lese forespørselen.');
}

export function createMatbod({ database = ':memory:', env = process.env, exchangeOAuth, fetchProduct, screenImage, sendInvitation } = {}) {
  const oauth = createOAuth(env, HttpError, exchangeOAuth);
  const catalog = createProductCatalog({ fetchProduct });
  const invitationMail = createInvitationMail(env, sendInvitation);
  const publicOrigin = publicLink(env.MATBOD_PUBLIC_URL);
  const emailInvitations = Boolean(publicOrigin && invitationMail.configured);
  const deletionUrl = publicLink(env.MATBOD_DELETION_URL) ??
    (publicLink(env.MATBOD_PUBLIC_URL) &&
      `${env.MATBOD_PUBLIC_URL.replace(/\/+$/, '')}/delete-account`);
  const privacy = privacyPage(env, deletionUrl);
  const privacyUrl = publicLink(env.MATBOD_PRIVACY_URL) ??
    (privacy && publicLink(env.MATBOD_PUBLIC_URL) ?
      `${env.MATBOD_PUBLIC_URL.replace(/\/+$/, '')}/privacy` : null);
  if (database !== ':memory:') mkdirSync(dirname(database), { recursive: true });
  const db = new DatabaseSync(database);
  db.exec(`
    PRAGMA foreign_keys = ON;
    PRAGMA journal_mode = WAL;
    PRAGMA busy_timeout = 5000;
    CREATE TABLE IF NOT EXISTS users (
      id INTEGER PRIMARY KEY, email TEXT UNIQUE NOT NULL,
      salt TEXT NOT NULL, password_hash TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS identities (
      provider TEXT NOT NULL, subject TEXT NOT NULL,
      user_id INTEGER NOT NULL REFERENCES users(id),
      PRIMARY KEY (provider, subject), UNIQUE (user_id, provider)
    );
    CREATE TABLE IF NOT EXISTS sessions (
      token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id),
      expires_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS stores (
      id INTEGER PRIMARY KEY, name TEXT NOT NULL, owner_id INTEGER NOT NULL REFERENCES users(id),
      invite_hash TEXT UNIQUE, invite_expires_at INTEGER
    );
    CREATE TABLE IF NOT EXISTS members (
      store_id INTEGER NOT NULL REFERENCES stores(id),
      user_id INTEGER NOT NULL REFERENCES users(id), PRIMARY KEY (store_id, user_id)
    );
    CREATE TABLE IF NOT EXISTS products (
      id INTEGER PRIMARY KEY, store_id INTEGER NOT NULL REFERENCES stores(id),
      barcode TEXT NOT NULL, name TEXT NOT NULL, minimum INTEGER NOT NULL DEFAULT 0,
      UNIQUE (store_id, barcode)
    );
    CREATE TABLE IF NOT EXISTS product_id_sequence (
      singleton INTEGER PRIMARY KEY CHECK(singleton = 1), last_id INTEGER NOT NULL
    );
    INSERT OR IGNORE INTO product_id_sequence (singleton, last_id)
      SELECT 1, COALESCE(MAX(id), 0) FROM products;
    CREATE TABLE IF NOT EXISTS batches (
      id INTEGER PRIMARY KEY, product_id INTEGER NOT NULL REFERENCES products(id),
      expires_on TEXT, quantity INTEGER NOT NULL CHECK(quantity > 0)
    );
    CREATE INDEX IF NOT EXISTS batches_by_expiry ON batches(product_id, expires_on, id);
    CREATE TABLE IF NOT EXISTS lists (
      id INTEGER PRIMARY KEY, store_id INTEGER NOT NULL REFERENCES stores(id),
      name TEXT NOT NULL, automatic INTEGER NOT NULL DEFAULT 0
    );
    CREATE UNIQUE INDEX IF NOT EXISTS automatic_list ON lists(store_id) WHERE automatic = 1;
    CREATE TABLE IF NOT EXISTS list_items (
      id INTEGER PRIMARY KEY, list_id INTEGER NOT NULL REFERENCES lists(id),
      name TEXT NOT NULL, quantity INTEGER NOT NULL, checked INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE IF NOT EXISTS restock_checks (
      product_id INTEGER PRIMARY KEY REFERENCES products(id)
    );
    CREATE TABLE IF NOT EXISTS stock_operations (
      store_id INTEGER NOT NULL REFERENCES stores(id), operation_key TEXT NOT NULL,
      kind TEXT NOT NULL, barcode TEXT NOT NULL, result TEXT NOT NULL,
      PRIMARY KEY (store_id, operation_key)
    );
  `);
  const get = (sql, ...args) => db.prepare(sql).get(...args);
  const all = (sql, ...args) => db.prepare(sql).all(...args);
  const run = (sql, ...args) => db.prepare(sql).run(...args);

  function transaction(work) {
    db.exec('BEGIN IMMEDIATE');
    try {
      const result = work();
      db.exec('COMMIT');
      return result;
    } catch (error) {
      db.exec('ROLLBACK');
      throw error;
    }
  }

  db.exec(`
    CREATE TABLE IF NOT EXISTS app_admins (
      user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE
    );
    CREATE TABLE IF NOT EXISTS account_suspensions (
      user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE
    );
    CREATE TABLE IF NOT EXISTS password_resets (
      user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      token_hash TEXT NOT NULL, expires_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS email_invitations (
      token_hash TEXT PRIMARY KEY,
      store_id INTEGER NOT NULL REFERENCES stores(id) ON DELETE CASCADE,
      recipient TEXT NOT NULL, issued_at INTEGER NOT NULL, expires_at INTEGER NOT NULL,
      accepted INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX IF NOT EXISTS email_invitations_by_store ON email_invitations(store_id, issued_at);
  `);
  const isAppAdmin = (userId) => Boolean(get('SELECT 1 FROM app_admins WHERE user_id = ?', userId));
  const suspended = (userId) => Boolean(get('SELECT 1 FROM account_suspensions WHERE user_id = ?', userId));
  const images = createImages({ db, get, all, run, transaction, HttpError, env, catalog, isAppAdmin, screen: screenImage });

  transaction(() => {
    if (!all('PRAGMA table_info(members)').some((column) => column.name === 'join_order')) {
      db.exec(`
        ALTER TABLE members ADD COLUMN join_order INTEGER NOT NULL DEFAULT 0;
        UPDATE members SET join_order = rowid;
      `);
    }
    db.exec('CREATE UNIQUE INDEX IF NOT EXISTS members_join_order ON members(store_id, join_order)');
    if (!all('PRAGMA table_info(batches)').some((column) => column.name === 'ignore_expiry')) {
      db.exec('ALTER TABLE batches ADD COLUMN ignore_expiry INTEGER NOT NULL DEFAULT 0');
    }
    if (!all('PRAGMA table_info(users)').some((column) => column.name === 'expiry_warning_days')) {
      db.exec('ALTER TABLE users ADD COLUMN expiry_warning_days INTEGER NOT NULL DEFAULT 10');
    }
    if (!all('PRAGMA table_info(restock_checks)').some((column) => column.name === 'dismissed')) {
      db.exec('ALTER TABLE restock_checks ADD COLUMN dismissed INTEGER NOT NULL DEFAULT 0');
    }
  });

  function addMember(storeId, userId) {
    return run(`
      INSERT INTO members (store_id, user_id, join_order)
      VALUES (?, ?, (SELECT COALESCE(MAX(join_order), 0) + 1 FROM members WHERE store_id = ?))
      ON CONFLICT (store_id, user_id) DO NOTHING
    `, storeId, userId, storeId);
  }

  function moveStock(storeId, body, kind, code, work) {
    const key = label(body.operationKey, 'operasjons-ID', 100);
    return transaction(() => {
      const completed = get(
        'SELECT * FROM stock_operations WHERE store_id = ? AND operation_key = ?', storeId, key,
      );
      if (completed) {
        if (completed.kind !== kind || completed.barcode !== code) {
          throw new HttpError(409, 'Operasjons-ID-en er allerede i bruk.');
        }
        return JSON.parse(completed.result);
      }
      const result = work(code);
      run(
        'INSERT INTO stock_operations VALUES (?, ?, ?, ?, ?)',
        storeId, key, kind, code, JSON.stringify(result),
      );
      return result;
    });
  }

  function productQuantity(storeId, productId) {
    const product = get(`
      SELECT p.name, COALESCE(SUM(b.quantity), 0) AS quantity
      FROM products p LEFT JOIN batches b ON b.product_id = p.id
      WHERE p.id = ? AND p.store_id = ? GROUP BY p.id
    `, productId, storeId);
    if (!product) throw new HttpError(404, 'Fant ikke varen.');
    return product;
  }

  function snapshot(storeId, userId) {
    const products = all(`
      SELECT p.id, p.barcode, p.name, p.minimum, COALESCE(SUM(b.quantity), 0) AS quantity,
        COALESCE(c.dismissed = 0, 0) AS restockChecked,
        COALESCE(c.dismissed, 0) AS restockDismissed
      FROM products p LEFT JOIN batches b ON b.product_id = p.id
      LEFT JOIN restock_checks c ON c.product_id = p.id
      WHERE p.store_id = ? GROUP BY p.id ORDER BY p.name COLLATE NOCASE, p.id
    `, storeId);
    const batches = all(`
      SELECT b.id, b.product_id AS productId, b.expires_on AS expiresOn, b.quantity,
        b.ignore_expiry AS ignoreExpiry
      FROM batches b JOIN products p ON p.id = b.product_id
      WHERE p.store_id = ? ORDER BY b.expires_on IS NULL, b.expires_on, b.id
    `, storeId);
    const items = all(`
      SELECT i.id, i.list_id AS listId, i.name, i.quantity, i.checked
      FROM list_items i JOIN lists l ON l.id = i.list_id
      WHERE l.store_id = ? ORDER BY i.checked, i.id
    `, storeId);
    const lists = all(
      'SELECT id, name, automatic FROM lists WHERE store_id = ? ORDER BY automatic DESC, id',
      storeId,
    );
    return {
      products: products.map((product) => ({
        ...product, ...images.details(storeId, product.barcode, userId),
      })),
      batches,
      lists,
      items,
      lowStock: products.filter((p) => p.quantity < p.minimum && !p.restockDismissed).map((p) => ({
        productId: p.id, name: p.name, quantity: p.minimum - p.quantity, checked: p.restockChecked,
      })),
    };
  }

  // Bound concurrent password derivations and slow repeated guesses on this instance.
  const authAttempts = new Map();
  let activeAuth = 0;
  async function authenticate(action, request, body) {
    return limitPassword(request, async () => {
      const email = label(body.email, 'e-post', 254).toLowerCase();
      const password = validPassword(body.password);
      if (!validEmail(email)) throw new HttpError(400, 'Bruk en gyldig e-postadresse.');
      let user = get('SELECT * FROM users WHERE email = ?', email);
      if (action === 'register') {
        const { salt, hash } = await hashPassword(password);
        const saved = run('INSERT OR IGNORE INTO users (email, salt, password_hash) VALUES (?, ?, ?)', email, salt, hash);
        if (!saved.changes) throw new HttpError(409, 'E-postadressen er allerede registrert.');
        user = { id: saved.lastInsertRowid, email };
      } else {
        await verifyPassword(user, password);
        assertAccountUnchanged(user);
        if (get('SELECT 1 FROM password_resets WHERE user_id = ?', user.id)) {
          throw new HttpError(401, 'Passordet er nullstilt. Bruk tilbakestillingskoden din.');
        }
      }
      return issueSession(user);
    });
  }

  async function limitPassword(request, work) {
    const now = Date.now();
    for (const [ip, entry] of authAttempts) {
      if (entry.until <= now) authAttempts.delete(ip);
    }
    const ip = request.socket.remoteAddress;
    const entry = authAttempts.get(ip) ?? { count: 0, until: now + 5 * 60_000 };
    if (entry.count >= 20 || activeAuth >= 4 || (!authAttempts.has(ip) && authAttempts.size >= 2000)) {
      throw new HttpError(429, 'For mange forsøk. Prøv igjen om noen minutter.');
    }
    entry.count++;
    authAttempts.set(ip, entry);
    activeAuth++;
    try {
      return await work();
    } finally {
      activeAuth--;
    }
  }

  function issueSession(user) {
    if (suspended(user.id)) throw new HttpError(403, 'Kontoen er sperret.');
    const now = Date.now();
    const session = token();
    run('DELETE FROM sessions WHERE expires_at <= ?', now);
    run('INSERT INTO sessions VALUES (?, ?, ?)', digest(session), user.id, now + 30 * 86400_000);
    return { token: session, email: user.email };
  }

  function adminUsers() {
    return all(`
      SELECT u.id, u.email, a.user_id IS NOT NULL AS administrator,
        b.user_id IS NOT NULL AS suspended, u.password_hash != '' AS hasPassword,
        r.user_id IS NOT NULL AS passwordResetPending,
        (SELECT COUNT(*) FROM sessions s WHERE s.user_id = u.id AND s.expires_at > ?) AS sessions,
        (SELECT COUNT(*) FROM members m WHERE m.user_id = u.id) AS stores
      FROM users u LEFT JOIN app_admins a ON a.user_id = u.id
      LEFT JOIN account_suspensions b ON b.user_id = u.id
      LEFT JOIN password_resets r ON r.user_id = u.id
      ORDER BY u.email COLLATE NOCASE, u.id
    `, Date.now());
  }

  function manageUser(body) {
    return transaction(() => {
      const id = countId(body.userId);
      const user = get('SELECT id, password_hash FROM users WHERE id = ?', id);
      if (!user) throw new HttpError(404, 'Fant ikke kontoen.');
      if (isAppAdmin(id)) throw new HttpError(403, 'Administratorkontoer må håndteres på serveren.');
      switch (body.action) {
        case 'sign-out':
          run('DELETE FROM sessions WHERE user_id = ?', id);
          return {};
        case 'suspend':
          run('INSERT OR IGNORE INTO account_suspensions (user_id) VALUES (?)', id);
          run('DELETE FROM sessions WHERE user_id = ?', id);
          run('UPDATE password_resets SET expires_at = 0 WHERE user_id = ?', id);
          return {};
        case 'restore':
          run('DELETE FROM account_suspensions WHERE user_id = ?', id);
          return {};
        case 'reset-password': {
          if (suspended(id)) throw new HttpError(400, 'Opphev sperringen før du nullstiller passordet.');
          if (!user.password_hash) throw new HttpError(400, 'Kontoen bruker Google eller Facebook til innlogging.');
          const code = token();
          const expiresAt = Date.now() + 60 * 60_000;
          run(`
            INSERT INTO password_resets (user_id, token_hash, expires_at) VALUES (?, ?, ?)
            ON CONFLICT (user_id) DO UPDATE SET token_hash = excluded.token_hash, expires_at = excluded.expires_at
          `, id, digest(code), expiresAt);
          run('DELETE FROM sessions WHERE user_id = ?', id);
          return { code };
        }
        default:
          throw new HttpError(400, 'Velg en gyldig brukerhandling.');
      }
    });
  }

  async function recoverPassword(request, body) {
    return limitPassword(request, async () => {
      const email = label(body.email, 'e-post', 254).toLowerCase();
      const password = validPassword(body.newPassword);
      const code = label(body.code, 'tilbakestillingskode', 64);
      const hash = digest(code);
      const find = () => get(`
        SELECT u.id, u.email FROM password_resets r JOIN users u ON u.id = r.user_id
        WHERE u.email = ? AND r.token_hash = ? AND r.expires_at > ?
      `, email, hash, Date.now());
      const current = find();
      if (!current || suspended(current.id)) throw new HttpError(400, 'Tilbakestillingskoden er ugyldig eller utløpt.');
      const next = await hashPassword(password);
      return transaction(() => {
        const user = find();
        if (!user || user.id !== current.id || suspended(user.id)) {
          throw new HttpError(400, 'Tilbakestillingskoden er ugyldig eller utløpt.');
        }
        run('UPDATE users SET salt = ?, password_hash = ? WHERE id = ?', next.salt, next.hash, user.id);
        run('DELETE FROM password_resets WHERE user_id = ?', user.id);
        run('DELETE FROM sessions WHERE user_id = ?', user.id);
        return issueSession(user);
      });
    });
  }

  function validEmail(email) {
    return typeof email === 'string' && email.length <= 254 && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email);
  }

  function validPassword(value) {
    if (typeof value !== 'string' || value.length < 8 || value.length > 200) {
      throw new HttpError(400, 'Bruk et passord på 8–200 tegn.');
    }
    return value;
  }

  async function hashPassword(password) {
    const salt = randomBytes(16).toString('hex');
    return { salt, hash: (await derive(password, salt, 64)).toString('hex') };
  }

  async function verifyPassword(user, value) {
    const password = validPassword(value);
    const actual = await derive(password, user?.salt || 'matbod-placeholder', 64);
    const expected = Buffer.from(user?.password_hash || '00'.repeat(64), 'hex');
    if (!timingSafeEqual(actual, expected) || !user?.password_hash) {
      throw new HttpError(401, 'Feil e-post eller passord.');
    }
  }

  function assertAccountUnchanged(user, sessionHash) {
    const current = get('SELECT password_hash FROM users WHERE id = ?', user.id);
    const session = !sessionHash || get(
      'SELECT 1 FROM sessions WHERE token_hash = ? AND user_id = ? AND expires_at > ?',
      sessionHash, user.id, Date.now(),
    );
    if (!current || current.password_hash !== user.password_hash || !session) {
      throw new HttpError(401, 'Logg inn på nytt.');
    }
  }

  function deleteStore(storeId) {
    run('DELETE FROM product_images WHERE instr(product_key, ?) = 1', `#store:${storeId}:`);
    run('DELETE FROM restock_checks WHERE product_id IN (SELECT id FROM products WHERE store_id = ?)', storeId);
    run('DELETE FROM batches WHERE product_id IN (SELECT id FROM products WHERE store_id = ?)', storeId);
    run('DELETE FROM products WHERE store_id = ?', storeId);
    run('DELETE FROM list_items WHERE list_id IN (SELECT id FROM lists WHERE store_id = ?)', storeId);
    run('DELETE FROM lists WHERE store_id = ?', storeId);
    run('DELETE FROM stock_operations WHERE store_id = ?', storeId);
    run('DELETE FROM members WHERE store_id = ?', storeId);
    run('DELETE FROM stores WHERE id = ?', storeId);
  }

  function leaveStore(storeId, userId, ownerId, expectation = {}) {
    if (ownerId === userId) {
      const next = get(`
        SELECT user_id FROM members
        WHERE store_id = ? AND user_id != ? ORDER BY join_order LIMIT 1
      `, storeId, userId)?.user_id ?? null;
      if (Object.hasOwn(expectation, 'successor') && expectation.successor !== next) {
        throw new HttpError(409, 'Medlemslisten har endret seg. Sjekk hvem som er neste eier, og prøv igjen.');
      }
      if (next === null) {
        deleteStore(storeId);
        return;
      }
      run('UPDATE stores SET owner_id = ?, invite_hash = NULL, invite_expires_at = NULL WHERE id = ?', next, storeId);
      run('DELETE FROM email_invitations WHERE store_id = ?', storeId);
    }
    run('DELETE FROM members WHERE store_id = ? AND user_id = ?', storeId, userId);
    run('DELETE FROM email_invitations WHERE store_id = ? AND recipient = (SELECT email FROM users WHERE id = ?)', storeId, userId);
  }

  function deleteAccount(userId) {
    transaction(() => {
      for (const store of all('SELECT id FROM stores WHERE owner_id = ?', userId)) {
        leaveStore(store.id, userId, userId);
      }
      run('DELETE FROM members WHERE user_id = ?', userId);
      run('DELETE FROM email_invitations WHERE recipient = (SELECT email FROM users WHERE id = ?)', userId);
      run('DELETE FROM identities WHERE user_id = ?', userId);
      run('DELETE FROM sessions WHERE user_id = ?', userId);
      run("DELETE FROM product_images WHERE submitted_by = ? AND status = 'pending'", userId);
      run('DELETE FROM users WHERE id = ?', userId);
    });
  }

  function finishOAuth(ticket) {
    const flow = oauth.finish(ticket);
    if (!flow) return { pending: true };
    const { id: provider, info: { subject, email }, linkUser, sessionHash } = flow;
    return transaction(() => {
      const identity = get('SELECT user_id FROM identities WHERE provider = ? AND subject = ?', provider, subject);
      if (linkUser != null) {
        if (!get('SELECT 1 FROM sessions WHERE token_hash = ? AND user_id = ? AND expires_at > ?',
            sessionHash, linkUser, Date.now())) throw new HttpError(401, 'Logg inn på nytt.');
        if (identity?.user_id === linkUser) return { linked: true };
        if (identity || get('SELECT 1 FROM identities WHERE user_id = ? AND provider = ?', linkUser, provider)) {
          throw new HttpError(409, 'Denne innloggingsmetoden er allerede knyttet til en konto.');
        }
        run('INSERT INTO identities VALUES (?, ?, ?)', provider, subject, linkUser);
        return { linked: true };
      }
      if (identity) return issueSession(get('SELECT id, email FROM users WHERE id = ?', identity.user_id));
      if (!validEmail(email)) {
        throw new HttpError(400, 'Innloggingsleverandøren delte ingen e-postadresse. Opprett Matbod-konto og koble til leverandøren fra profilen.');
      }
      const normalized = email.toLowerCase();
      if (get('SELECT 1 FROM users WHERE email = ?', normalized)) {
        throw new HttpError(409, 'En konto bruker allerede denne e-postadressen. Logg inn som før og koble til den nye metoden fra profilen.');
      }
      const id = run("INSERT INTO users (email, salt, password_hash) VALUES (?, '', '')", normalized).lastInsertRowid;
      run('INSERT INTO identities VALUES (?, ?, ?)', provider, subject, id);
      return issueSession({ id, email: normalized });
    });
  }

  function userStores(userId) {
    return all(`
      SELECT s.id, s.name, s.owner_id = ? AS owner
      FROM stores s JOIN members m ON m.store_id = s.id
      WHERE m.user_id = ? ORDER BY s.id
    `, userId, userId);
  }

  async function route(request) {
    const url = new URL(request.url, 'http://localhost');
    const path = url.pathname;
    const method = request.method;
    if (method === 'GET' && path === '/health') return { ok: true };
    if (method === 'GET' && ['/.well-known/assetlinks.json', '/.well-known/apple-app-site-association'].includes(path)) {
      const document = appLinkDocument(path, env);
      if (!document) throw new HttpError(404, 'Appkoblingen er ikke satt opp.');
      return document;
    }
    if (['GET', 'HEAD'].includes(method) && ['/privacy', '/privacy/'].includes(path)) {
      if (!privacy) throw new HttpError(503, 'Personvernsiden mangler kontaktinformasjon.');
      return { page: privacy, type: 'text/html', privacy: true };
    }
    if (method === 'GET' && ['/delete-account', '/delete-account.js'].includes(path)) {
      const script = path.endsWith('.js');
      return {
        page: readFileSync(new URL(script ? './delete-account.js' : './delete-account.html', import.meta.url)),
        type: script ? 'text/javascript' : 'text/html',
      };
    }
    const uploadPath = /^\/stores\/\d+\/product-images\/upload$/.test(path);
    const body = method === 'POST' && !uploadPath ? await readJson(request) : {};
    if (method === 'POST' && ['/register', '/login'].includes(path)) {
      return authenticate(path.slice(1), request, body);
    }
    if (method === 'POST' && path === '/auth/reset-password') return recoverPassword(request, body);

    if (method === 'GET' && path === '/auth/options') {
      return {
        providers: oauth.available,
        privacyUrl,
        deletionUrl,
        androidDownloadUrl: publicLink(env.MATBOD_ANDROID_DOWNLOAD_URL),
        iosDownloadUrl: publicLink(env.MATBOD_IOS_DOWNLOAD_URL),
      };
    }
    if (method === 'POST' && path === '/oauth/start') return oauth.start(body.provider);
    if (method === 'POST' && path === '/oauth/finish') return finishOAuth(body.ticket);
    const callback = /^\/oauth\/(google|facebook)\/callback$/.exec(path);
    if (method === 'GET' && callback) {
      const ok = await oauth.callback(callback[1], url.searchParams);
      return { html: ok ?
        'Innloggingen er bekreftet. Gå tilbake til Matbod for å fullføre.' :
        'Innloggingen ble avbrutt eller kunne ikke fullføres. Gå tilbake til Matbod og prøv igjen.' };
    }

    const rawToken = /^Bearer ([A-Za-z0-9_-]{43})$/.exec(request.headers.authorization ?? '')?.[1];
    const tokenHash = rawToken && digest(rawToken);
    const user = tokenHash && get(
      `SELECT u.* FROM users u JOIN sessions s ON s.user_id = u.id
       WHERE s.token_hash = ? AND s.expires_at > ?`, tokenHash, Date.now(),
    );
    if (!user || suspended(user.id)) throw new HttpError(401, 'Logg inn på nytt.');
    if (path === '/admin/users') {
      if (!isAppAdmin(user.id)) throw new HttpError(403, 'Du har ikke tilgang til administrasjon.');
      if (method === 'GET') return { users: adminUsers() };
      if (method === 'POST') return manageUser(body);
    }
    const preview = /^\/product-images\/(\d+)$/.exec(path);
    if (method === 'GET' && preview) return images.view(countId(Number(preview[1])), user.id);
    const thumbnail = /^\/product-images\/(\d+)\/thumbnail$/.exec(path);
    if (method === 'GET' && thumbnail) return { thumbnail: images.thumbnailFor(countId(Number(thumbnail[1])), user.id) };
    if (path === '/admin/product-images') {
      if (!images.admin(user.id)) throw new HttpError(403, 'Du har ikke tilgang til bildemoderering.');
      if (method === 'GET') return { images: images.moderation() };
      if (method === 'POST') return images.moderate(countId(body.imageId), body.action);
    }
    if (method === 'GET' && path === '/profile') {
      return {
        email: user.email, hasPassword: Boolean(user.password_hash),
        stores: userStores(user.id),
        providers: oauth.available,
        linked: all('SELECT provider FROM identities WHERE user_id = ?', user.id).map((row) => row.provider),
        privacyUrl,
        deletionUrl,
      };
    }
    if (method === 'POST' && path === '/profile/link') {
      if (!user.password_hash) return oauth.start(body.provider, user.id, tokenHash);
      return limitPassword(request, async () => {
        await verifyPassword(user, body.password);
        assertAccountUnchanged(user, tokenHash);
        return oauth.start(body.provider, user.id, tokenHash);
      });
    }
    if (method === 'POST' && path === '/profile/expiry-warning') {
      const days = count(body.days, 0);
      run('UPDATE users SET expiry_warning_days = ? WHERE id = ?', days, user.id);
      return { expiryWarningDays: days };
    }
    if (method === 'POST' && path === '/profile/password') {
      if (!user.password_hash) throw new HttpError(400, 'Denne kontoen bruker sosial innlogging.');
      return limitPassword(request, async () => {
        const next = validPassword(body.newPassword);
        await verifyPassword(user, body.password);
        const { salt, hash } = await hashPassword(next);
        return transaction(() => {
          assertAccountUnchanged(user, tokenHash);
          run('UPDATE users SET salt = ?, password_hash = ? WHERE id = ?', salt, hash, user.id);
          run('DELETE FROM password_resets WHERE user_id = ?', user.id);
          run('DELETE FROM sessions WHERE user_id = ? AND token_hash != ?', user.id, tokenHash);
          return {};
        });
      });
    }
    if (method === 'POST' && path === '/profile/delete') {
      if (body.confirm !== true) throw new HttpError(400, 'Bekreft at du vil slette kontoen.');
      if (user.password_hash) {
        return limitPassword(request, async () => {
          await verifyPassword(user, body.password);
          assertAccountUnchanged(user, tokenHash);
          deleteAccount(user.id);
          return {};
        });
      }
      deleteAccount(user.id);
      return {};
    }
    if (method === 'POST' && path === '/logout') {
      run('DELETE FROM sessions WHERE token_hash = ?', tokenHash);
      return {};
    }
    if (method === 'GET' && path === '/stores') {
      return {
        email: user.email, expiryWarningDays: user.expiry_warning_days, stores: userStores(user.id),
        imageAdmin: images.admin(user.id), appAdmin: isAppAdmin(user.id), emailInvitations,
      };
    }
    if (method === 'POST' && path === '/stores') {
      const name = label(body.name, 'bodnavn');
      return transaction(() => {
        const id = run('INSERT INTO stores (name, owner_id) VALUES (?, ?)', name, user.id).lastInsertRowid;
        addMember(id, user.id);
        run('INSERT INTO lists (store_id, name, automatic) VALUES (?, ?, 1)', id, 'Handleliste');
        return { id };
      });
    }
    if (method === 'POST' && path === '/join') {
      const code = label(body.code, 'invitasjonskode', 40).replaceAll('-', '').toUpperCase();
      return transaction(() => {
        const store = get(
          'SELECT id FROM stores WHERE invite_hash = ? AND invite_expires_at > ?',
          digest(code), Date.now(),
        );
        if (!store) throw new HttpError(404, 'Invitasjonskoden er brukt, utløpt eller ugyldig.');
        const joined = addMember(store.id, user.id);
        if (joined.changes) {
          run('UPDATE stores SET invite_hash = NULL, invite_expires_at = NULL WHERE id = ?', store.id);
        }
        return store;
      });
    }
    if (method === 'POST' && path === '/join/email') {
      const invite = label(body.token, 'invitasjonslenke', 43);
      if (!/^[A-Za-z0-9_-]{43}$/.test(invite)) throw new HttpError(400, 'Invitasjonslenken er ugyldig.');
      return transaction(() => {
        const id = digest(invite);
        const row = get(`
          SELECT i.store_id AS id, i.recipient, i.accepted
          FROM email_invitations i WHERE i.token_hash = ? AND i.expires_at > ?
        `, id, Date.now());
        if (!row) throw new HttpError(404, 'Invitasjonen er utløpt eller ugyldig.');
        if (row.recipient !== user.email) throw new HttpError(403, 'Logg inn med e-postadressen invitasjonen ble sendt til.');
        if (row.accepted) {
          if (!get('SELECT 1 FROM members WHERE store_id = ? AND user_id = ?', row.id, user.id)) {
            throw new HttpError(404, 'Invitasjonen er allerede brukt.');
          }
        } else {
          addMember(row.id, user.id);
          run('UPDATE email_invitations SET accepted = 1 WHERE token_hash = ?', id);
        }
        return { id: row.id };
      });
    }

    const match = /^\/stores\/(\d+)\/(snapshot|invite|invite\/email|leave|members|members\/remove|product-lookup|product-images\/(?:catalog|upload|report)|stock\/(?:add|take|quantity|delete|expiry|ignore-expiry)|minimum|restock|lists|items|items\/\d+)$/.exec(path);
    if (!match) throw new HttpError(404, 'Fant ikke siden.');
    const storeId = Number(match[1]);
    const action = match[2];
    const store = get(
      'SELECT s.owner_id FROM stores s JOIN members m ON m.store_id = s.id WHERE s.id = ? AND m.user_id = ?',
      storeId, user.id,
    );
    if (!store) throw new HttpError(404, 'Du har ikke tilgang til denne boden.');
    if (method === 'GET' && action === 'members' && store.owner_id === user.id) {
      return { members: all(`
        SELECT u.id, u.email, u.id = ? AS owner FROM members m
        JOIN users u ON u.id = m.user_id WHERE m.store_id = ?
        ORDER BY owner DESC, m.join_order
      `, user.id, storeId) };
    }
    if (method === 'GET' && action === 'product-lookup') {
      const code = barcode(url.searchParams.get('barcode'));
      const known = get('SELECT name FROM products WHERE store_id = ? AND barcode = ?', storeId, code);
      if (known) return { name: known.name, source: 'matbod' };
      const name = (await catalog(code))?.name ?? null;
      if (!get('SELECT 1 FROM members WHERE store_id = ? AND user_id = ?', storeId, user.id)) {
        throw new HttpError(404, 'Du har ikke tilgang til denne boden.');
      }
      return { name, source: name ? 'open-food-facts' : null };
    }
    if (action === 'members') throw new HttpError(403, 'Bodens eier kan se medlemslisten.');
    if (method === 'GET' && action === 'snapshot') return { ...snapshot(storeId, user.id), owner: Number(store.owner_id === user.id) };
    if (method !== 'POST' || action === 'snapshot') throw new HttpError(405, 'Metoden støttes ikke.');

    switch (action) {
      case 'product-images/catalog':
      case 'product-images/upload':
      case 'product-images/report': {
        const input = uploadPath ? await readJson(request, imageRequestLimit) : body;
        const product = get('SELECT barcode, name FROM products WHERE id = ? AND store_id = ?', countId(input.productId), storeId);
        if (!product || !get('SELECT 1 FROM members WHERE store_id = ? AND user_id = ?', storeId, user.id)) {
          throw new HttpError(404, 'Fant ikke varen.');
        }
        if (action === 'product-images/catalog') {
          await images.addCatalogPhoto(product, storeId);
          return {};
        }
        if (uploadPath) return images.upload(storeId, user.id, product, input.data);
        return images.report(images.key(storeId, product.barcode), countId(input.imageId), user.id);
      }
      case 'leave': {
        if (body.confirm !== true) throw new HttpError(400, 'Bekreft at du vil forlate boden.');
        const expectation = Object.hasOwn(body, 'successor') ?
          { successor: body.successor === null ? null : countId(body.successor) } : {};
        return transaction(() => {
          leaveStore(storeId, user.id, store.owner_id, expectation);
          return {};
        });
      }
      case 'members/remove': {
        if (store.owner_id !== user.id) throw new HttpError(403, 'Bodens eier kan fjerne medlemmer.');
        const id = countId(body.userId);
        if (id === user.id) throw new HttpError(400, 'Bruk «Forlat bod» for egen konto.');
        return transaction(() => {
          if (!run('DELETE FROM members WHERE store_id = ? AND user_id = ?', storeId, id).changes) {
            throw new HttpError(404, 'Fant ikke medlemmet.');
          }
          run('UPDATE stores SET invite_hash = NULL, invite_expires_at = NULL WHERE id = ?', storeId);
          run('DELETE FROM email_invitations WHERE store_id = ? AND recipient = (SELECT email FROM users WHERE id = ?)', storeId, id);
          return {};
        });
      }
      case 'invite': {
        if (store.owner_id !== user.id) {
          throw new HttpError(403, 'Bodens eier kan invitere medlemmer.');
        }
        const code = randomBytes(10).toString('hex').toUpperCase();
        run(
          'UPDATE stores SET invite_hash = ?, invite_expires_at = ? WHERE id = ?',
          digest(code), Date.now() + 86400_000, storeId,
        );
        return { code: code.match(/.{5}/g).join('-') };
      }
      case 'invite/email': {
        if (store.owner_id !== user.id) throw new HttpError(403, 'Bodens eier kan invitere medlemmer.');
        if (!emailInvitations) throw new HttpError(503, 'E-postutsending er ikke satt opp.');
        const email = label(body.email, 'e-post', 254).toLowerCase();
        if (!validEmail(email) || /[,;<>:()]/.test(email)) throw new HttpError(400, 'Bruk en gyldig e-postadresse.');
        const name = get('SELECT name FROM stores WHERE id = ?', storeId).name;
        const secret = token();
        const id = digest(secret);
        transaction(() => {
          if (get(`
            SELECT COUNT(*) AS total FROM email_invitations WHERE store_id = ? AND issued_at > ?
          `, storeId, Date.now() - 3_600_000).total >= 15) {
            throw new HttpError(429, 'For mange invitasjoner den siste timen.');
          }
          const now = Date.now();
          run('DELETE FROM email_invitations WHERE expires_at <= ?', now);
          run('INSERT INTO email_invitations (token_hash, store_id, recipient, issued_at, expires_at) VALUES (?, ?, ?, ?, ?)',
            id, storeId, email, now, now + 7 * 86_400_000);
        });
        const link = new URL('/invite', publicOrigin);
        link.hash = secret;
        try {
          await invitationMail.send({ email, name, link: link.href });
        } catch {
          throw new HttpError(502, 'E-postserveren bekreftet ikke at invitasjonen ble sendt. Prøv igjen eller bruk invitasjonskode.');
        }
        return {};
      }
      case 'stock/add': {
        const code = body.barcode == null
          ? `#manual:${digest(label(body.name, 'varenavn').normalize('NFC').toLowerCase().replace(/\s+/g, ' '))}`
          : barcode(body.barcode);
        return moveStock(storeId, body, action, code, () => {
          const expiresOn = expiry(body.expiresOn);
          if (body.ignoreExpiry !== undefined && typeof body.ignoreExpiry !== 'boolean') {
            throw new HttpError(400, 'Velg om datoen skal ignoreres.');
          }
          const quantity = count(body.quantity, 1);
          const shopping = body.shoppingItem;
          if (shopping != null) {
            const item = get(`
              SELECT i.id, i.name, i.quantity FROM list_items i JOIN lists l ON l.id = i.list_id
              WHERE i.id = ? AND l.id = ? AND l.store_id = ?
            `, countId(shopping.id), countId(shopping.listId), storeId);
            if (!item || item.name !== shopping.name || item.quantity !== shopping.quantity) {
              throw new HttpError(409, 'Handlelistevaren har endret seg. Oppdater listen og prøv igjen.');
            }
            if (item.quantity <= quantity) run('DELETE FROM list_items WHERE id = ?', item.id);
            else run('UPDATE list_items SET quantity = quantity - ?, checked = 0 WHERE id = ?', quantity, item.id);
          }
          let product = get('SELECT * FROM products WHERE store_id = ? AND barcode = ?', storeId, code);
          if (!product) {
            const name = label(body.name, 'varenavn');
            const minimum = count(body.minimum ?? 0, 0);
            const { id } = get('UPDATE product_id_sequence SET last_id = last_id + 1 WHERE singleton = 1 RETURNING last_id AS id');
            run('INSERT INTO products (id, store_id, barcode, name, minimum) VALUES (?, ?, ?, ?, ?)',
              id, storeId, code, name, minimum);
            product = { id, name };
          }
          run(
            'INSERT INTO batches (product_id, expires_on, quantity, ignore_expiry) VALUES (?, ?, ?, ?)',
            product.id, expiresOn, quantity, Number(body.ignoreExpiry === true),
          );
          run('DELETE FROM restock_checks WHERE product_id = ?', product.id);
          return { name: product.name, expiresOn, quantity };
        });
      }
      case 'stock/take': {
        const product = body.productId == null ? null : get(
          'SELECT barcode FROM products WHERE store_id = ? AND id = ?', storeId, countId(body.productId),
        );
        if (body.productId != null && !product) throw new HttpError(404, 'Fant ikke varen.');
        const code = product?.barcode ?? barcode(body.barcode);
        return moveStock(storeId, body, action, code, () => {
          const batch = get(`
            SELECT b.id, b.expires_on AS expiresOn, b.quantity, p.name, p.id AS productId
            FROM batches b JOIN products p ON p.id = b.product_id
            WHERE p.store_id = ? AND p.barcode = ?
            ORDER BY b.expires_on IS NULL, b.expires_on, b.id LIMIT 1
          `, storeId, code);
          if (!batch) throw new HttpError(404, 'Ingen av denne varen igjen i boden.');
          if (batch.quantity === 1) run('DELETE FROM batches WHERE id = ?', batch.id);
          else run('UPDATE batches SET quantity = quantity - 1 WHERE id = ?', batch.id);
          run('DELETE FROM restock_checks WHERE product_id = ?', batch.productId);
          return { name: batch.name, expiresOn: batch.expiresOn, quantity: 1 };
        });
      }
      case 'stock/ignore-expiry': {
        if (typeof body.ignoreExpiry !== 'boolean') {
          throw new HttpError(400, 'Velg om datoen skal ignoreres.');
        }
        const result = run(`
          UPDATE batches SET ignore_expiry = ?
          WHERE id = ? AND product_id IN (SELECT id FROM products WHERE store_id = ?)
        `, Number(body.ignoreExpiry), countId(body.batchId), storeId);
        if (!result.changes) throw new HttpError(404, 'Fant ikke varepartiet.');
        return {};
      }
      case 'stock/expiry': {
        const productId = countId(body.productId);
        const batchId = countId(body.batchId);
        if (!Object.hasOwn(body, 'expiresOn') || !Object.hasOwn(body, 'expectedExpiresOn')) {
          throw new HttpError(400, 'Oppgi utløpsdatoen for partiet.');
        }
        const expiresOn = expiry(body.expiresOn);
        const expected = expiry(body.expectedExpiresOn);
        return transaction(() => {
          const batch = get(`
            SELECT b.expires_on FROM batches b JOIN products p ON p.id = b.product_id
            WHERE b.id = ? AND p.id = ? AND p.store_id = ?
          `, batchId, productId, storeId);
          if (!batch) throw new HttpError(404, 'Fant ikke varepartiet.');
          if (batch.expires_on !== expected && batch.expires_on !== expiresOn) {
            throw new HttpError(409, 'Utløpsdatoen har endret seg. Sjekk partiet og prøv igjen.');
          }
          run('UPDATE batches SET expires_on = ? WHERE id = ?', expiresOn, batchId);
          return {};
        });
      }
      case 'stock/quantity': {
        const productId = countId(body.productId);
        const target = count(body.quantity, 0);
        return moveStock(storeId, body, action, String(productId), () => {
          const product = productQuantity(storeId, productId);
          if (product.quantity !== body.expectedQuantity) {
            throw new HttpError(409, 'Beholdningen har endret seg. Sjekk antallet og prøv igjen.');
          }
          const difference = target - product.quantity;
          if (difference > 0) {
            run('INSERT INTO batches (product_id, quantity) VALUES (?, ?)', productId, difference);
          } else if (difference < 0) {
            const batches = all(`
              SELECT id, quantity FROM batches WHERE product_id = ?
              ORDER BY expires_on IS NULL, expires_on, id
            `, productId);
            let remaining = -difference;
            for (const batch of batches) {
              if (remaining === 0) break;
              const removed = Math.min(remaining, batch.quantity);
              if (removed === batch.quantity) run('DELETE FROM batches WHERE id = ?', batch.id);
              else run('UPDATE batches SET quantity = quantity - ? WHERE id = ?', removed, batch.id);
              remaining -= removed;
            }
          }
          if (difference) run('DELETE FROM restock_checks WHERE product_id = ?', productId);
          return { name: product.name, quantity: target };
        });
      }
      case 'stock/delete': {
        const productId = countId(body.productId);
        if (!Number.isSafeInteger(body.quantity) || body.quantity < 0) {
          throw new HttpError(400, 'Ugyldig beholdning.');
        }
        return moveStock(storeId, body, action, String(productId), () => {
          const product = productQuantity(storeId, productId);
          if (product.quantity !== body.quantity) {
            throw new HttpError(409, 'Beholdningen har endret seg. Se over varen før du sletter.');
          }
          run('DELETE FROM restock_checks WHERE product_id = ?', productId);
          run('DELETE FROM batches WHERE product_id = ?', productId);
          run('DELETE FROM products WHERE id = ?', productId);
          return product;
        });
      }
      case 'minimum': {
        const minimum = count(body.minimum, 0);
        const productId = countId(body.id);
        return transaction(() => {
          const product = get('SELECT minimum FROM products WHERE id = ? AND store_id = ?', productId, storeId);
          if (!product) throw new HttpError(404, 'Fant ikke varen.');
          if (product.minimum !== minimum) {
            run('UPDATE products SET minimum = ? WHERE id = ?', minimum, productId);
            run('DELETE FROM restock_checks WHERE product_id = ?', productId);
          }
          return {};
        });
      }
      case 'restock': {
        const productId = countId(body.id);
        if (body.dismissed !== undefined
          ? typeof body.dismissed !== 'boolean'
          : typeof body.checked !== 'boolean') {
          throw new HttpError(400, 'Ugyldig endring av handlelisten.');
        }
        return transaction(() => {
          const product = get(`
            SELECT p.minimum - COALESCE(SUM(b.quantity), 0) AS missing
            FROM products p LEFT JOIN batches b ON b.product_id = p.id
            WHERE p.store_id = ? AND p.id = ? GROUP BY p.id
          `, storeId, productId);
          if (!product || product.missing <= 0) {
            throw new HttpError(404, 'Varen trenger ikke påfyll nå.');
          }
          if (product.missing !== body.quantity) {
            throw new HttpError(409, 'Antallet har endret seg. Prøv igjen.');
          }
          if (body.dismissed === true) {
            run(`
              INSERT INTO restock_checks (product_id, dismissed) VALUES (?, 1)
              ON CONFLICT (product_id) DO UPDATE SET dismissed = 1
            `, productId);
          } else if (body.dismissed === false) {
            run('DELETE FROM restock_checks WHERE product_id = ? AND dismissed = 1', productId);
          } else if (body.checked) {
            run('INSERT OR IGNORE INTO restock_checks (product_id) VALUES (?)', productId);
          } else {
            run('DELETE FROM restock_checks WHERE product_id = ? AND dismissed = 0', productId);
          }
          return {};
        });
      }
      case 'lists': {
        const name = label(body.name, 'listenavn');
        const id = run('INSERT INTO lists (store_id, name) VALUES (?, ?)', storeId, name).lastInsertRowid;
        return { id };
      }
      case 'items': {
        const list = get('SELECT id FROM lists WHERE id = ? AND store_id = ?', countId(body.listId), storeId);
        if (!list) throw new HttpError(404, 'Fant ikke listen.');
        run(
          'INSERT INTO list_items (list_id, name, quantity) VALUES (?, ?, ?)',
          list.id, label(body.name, 'varenavn'), count(body.quantity, 1),
        );
        return {};
      }
      default: {
        const id = Number(action.slice('items/'.length));
        if (body.remove === true) {
          run('DELETE FROM list_items WHERE id = ? AND list_id IN (SELECT id FROM lists WHERE store_id = ?)', id, storeId);
        } else {
          if (typeof body.checked !== 'boolean') throw new HttpError(400, 'Ugyldig avkryssing.');
          run(
            'UPDATE list_items SET checked = ? WHERE id = ? AND list_id IN (SELECT id FROM lists WHERE store_id = ?)',
            Number(body.checked), id, storeId,
          );
        }
        return {};
      }
    }
  }

  const server = createServer(async (request, response) => {
    let status = 200;
    let payload;
    try {
      payload = await route(request);
    } catch (error) {
      status = error.status ?? 500;
      payload = { error: status === 500 ? 'Det oppstod en feil på serveren.' : error.message };
      if (status === 500) console.error(error);
    }
    if (payload.html || payload.page) {
      const type = payload.type ?? 'text/html';
      const body = payload.page ??
        `<!doctype html><html lang="nb"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Matbod</title><main><h1>Matbod</h1><p>${payload.html}</p></main></html>`;
      response.writeHead(200, {
        'Content-Type': `${type}; charset=utf-8`, 'Cache-Control': 'no-store',
        'Referrer-Policy': 'no-referrer', 'X-Content-Type-Options': 'nosniff',
        'Content-Security-Policy': payload.privacy
          ? "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'"
          : "default-src 'none'; script-src 'self'; connect-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'",
      });
      response.end(request.method === 'HEAD' ? undefined : body);
      return;
    }
    if (payload.thumbnail) {
      response.writeHead(200, {
        'Content-Type': 'image/jpeg', 'Cache-Control': 'private, no-store',
        'X-Content-Type-Options': 'nosniff',
      });
      response.end(payload.thumbnail);
      return;
    }
    response.writeHead(status, {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
    });
    response.end(JSON.stringify(payload));
  });
  server.once('close', () => {
    images.stop();
    db.close();
  });
  return server;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const database = process.env.MATBOD_DATABASE ?? fileURLToPath(new URL('./data/matbod.sqlite', import.meta.url));
  const port = Number(process.env.PORT ?? 8080);
  createMatbod({ database }).listen(port, process.env.HOST ?? '0.0.0.0', () => {
    console.log(`Matbod API lytter på port ${port}`);
  });
}
