import { readFileSync } from 'node:fs';

const template = readFileSync(new URL('./privacy.html', import.meta.url), 'utf8');
const escape = (value) => String(value).replace(/[&<>"']/g, (char) =>
  ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]);

export function privacyPage(env, deletionUrl) {
  const controller = env.MATBOD_PRIVACY_CONTROLLER?.trim();
  const contact = env.MATBOD_PRIVACY_EMAIL?.trim();
  if (!controller || !contact || !/^[^\s@<>?&#]+@[a-z0-9.-]+\.[a-z]{2,}$/i.test(contact)) {
    return null;
  }

  const backupRetention = env.MATBOD_PRIVACY_BACKUP_RETENTION?.trim();
  const webProvider = env.MATBOD_PRIVACY_WEB_PROVIDER?.trim();
  const values = {
    controller: escape(controller),
    contact: escape(contact),
    contactHref: `mailto:${escape(encodeURIComponent(contact).replace('%40', '@'))}`,
    deletionLink: deletionUrl ? `Du kan også <a href="${escape(deletionUrl)}">slette kontoen på nett</a>.` : '',
    webProvider: webProvider ?
      `<p>Ved besøk på den offentlige nettsiden formidler ${escape(webProvider)} nettrafikken. Dette innebærer behandling av tilkoblingsdata som IP-adresse.</p>` : '',
    backups: backupRetention ? `<p>${escape(backupRetention)}</p>` : '',
  };
  return template.replace(/{{(\w+)}}/g, (_, field) => values[field]);
}
