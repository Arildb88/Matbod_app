import { DatabaseSync } from 'node:sqlite';

const [action, rawEmail] = process.argv.slice(2);
if (!['grant', 'revoke'].includes(action) || !rawEmail?.trim() || !process.env.MATBOD_DATABASE) {
  console.error('Bruk: node image-admin.mjs grant|revoke e-post');
  process.exit(1);
}

const db = new DatabaseSync(process.env.MATBOD_DATABASE);
try {
  db.exec('PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000');
  const email = rawEmail.trim().toLowerCase();
  const user = db.prepare('SELECT id FROM users WHERE email = ?').get(email);
  if (!user) throw new Error('Fant ingen eksisterende Matbod-konto med den e-postadressen.');
  if (action === 'grant') db.prepare('INSERT OR IGNORE INTO image_admins (user_id) VALUES (?)').run(user.id);
  else db.prepare('DELETE FROM image_admins WHERE user_id = ?').run(user.id);
  console.log(action === 'grant' ? 'Bildemoderering er aktivert.' : 'Bildemoderering er fjernet.');
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
} finally {
  db.close();
}
