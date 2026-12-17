export function createInvitationMail(env, override) {
  const host = env.MATBOD_SMTP_HOST?.trim();
  const from = env.MATBOD_SMTP_FROM?.trim();
  const port = Number(env.MATBOD_SMTP_PORT || 587);
  const username = env.MATBOD_SMTP_USER;
  const password = env.MATBOD_SMTP_PASSWORD;
  const configured = Boolean(override || (
    host && from && Number.isInteger(port) && port > 0 && port <= 65535 &&
    Boolean(username) === Boolean(password)
  ));
  let transporter;

  async function send({ email, name, link }) {
    if (override) return override({ email, name, link });
    transporter ??= (await import('nodemailer')).default.createTransport({
      host,
      port,
      secure: port === 465,
      requireTLS: port !== 465,
      auth: username ? { user: username, pass: password } : undefined,
      connectionTimeout: 7000,
      greetingTimeout: 7000,
      socketTimeout: 12000,
    });
    await transporter.sendMail({
      from: { name: 'Matbod', address: from },
      to: { address: email },
      subject: 'Invitasjon til en bod i Matbod',
      text: [
        `Du er invitert til boden «${name}» i Matbod.`,
        '',
        `Bli med i boden: ${link}`,
        '',
        'Logg inn eller opprett konto med e-postadressen som mottok invitasjonen.',
        'Lenken gjelder i sju dager. Du kan bruke Matbod i nettleseren eller åpne lenken i appen.',
      ].join('\n'),
      disableFileAccess: true,
      disableUrlAccess: true,
    });
  }

  return { configured, send };
}

export function appLinkDocument(path, env) {
  const fingerprints = (env.MATBOD_ANDROID_CERT_FINGERPRINTS ?? '')
    .split(',').map((value) => value.trim().toUpperCase())
    .filter((value) => /^(?:[0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(value));
  if (path === '/.well-known/assetlinks.json' && fingerprints.length) {
    return [{
      relation: ['delegate_permission/common.handle_all_urls'],
      target: {
        namespace: 'android_app', package_name: 'no.arildb.matbod',
        sha256_cert_fingerprints: fingerprints,
      },
    }];
  }
  const appId = env.MATBOD_IOS_APP_ID;
  if (path === '/.well-known/apple-app-site-association' && /^[A-Z0-9]{10}\.no\.arildb\.matbod$/.test(appId ?? '')) {
    return { applinks: { apps: [], details: [{ appID: appId, paths: ['/invite'] }] } };
  }
  return null;
}
