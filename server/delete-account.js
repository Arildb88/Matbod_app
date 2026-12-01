const element = (id) => document.getElementById(id);
let session;
let pending;
let busy = false;

function notice(message) {
  element('status').textContent = message;
}

function setBusy(value) {
  busy = value;
  for (const button of document.querySelectorAll('button:not(#cancel)')) {
    button.disabled = value;
  }
}

async function api(path, body) {
  const response = await fetch(path, {
    method: body === undefined ? 'GET' : 'POST',
    cache: 'no-store',
    redirect: 'error',
    credentials: 'omit',
    headers: {
      ...(session ? { Authorization: `Bearer ${session}` } : {}),
      ...(body ? { 'Content-Type': 'application/json' } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(15_000),
  });
  const data = await response.json();
  if (!response.ok) throw new Error(data.error ?? 'Matbod-serveren svarte med en feil.');
  return data;
}

async function signedIn(token) {
  session = token;
  const profile = await api('profile');
  element('account').textContent = `Innlogget som ${profile.email}`;
  element('confirmation-password').hidden = !profile.hasPassword;
  element('deletion-password').required = profile.hasPassword;
  element('sign-in').hidden = true;
  element('confirm').hidden = false;
  notice('');
}

async function signOut() {
  try {
    await api('logout', {});
  } finally {
    session = undefined;
    element('delete-account').reset();
    element('confirm').hidden = true;
    element('sign-in').hidden = false;
  }
}

async function perform(action) {
  if (busy) return;
  setBusy(true);
  notice('');
  try {
    await action();
  } catch (error) {
    notice(error.message || 'Matbod-serveren er utilgjengelig.');
  } finally {
    setBusy(false);
  }
}

function cancelSocial() {
  if (pending) {
    pending.cancelled = true;
    pending.window.close();
    pending = undefined;
  }
}

function social(provider) {
  void perform(async () => {
    const popup = window.open('about:blank', '_blank');
    if (!popup) throw new Error('Nettleseren blokkerte vinduet. Tillat popup for å fortsette.');
    popup.opener = null;
    const attempt = { window: popup, cancelled: false };
    pending = attempt;
    element('cancel').hidden = false;
    try {
      const { url, ticket } = await api('oauth/start', { provider });
      if (attempt.cancelled) return;
      popup.location.replace(url);
      notice('Fullfør innloggingen i det nye vinduet.');
      const until = Date.now() + 5 * 60_000;
      while (!attempt.cancelled && Date.now() < until) {
        await new Promise((resolve) => setTimeout(resolve, 2000));
        if (attempt.cancelled) return;
        const result = await api('oauth/finish', { ticket });
        if (!result.pending) {
          popup.close();
          await signedIn(result.token);
          return;
        }
      }
      if (!attempt.cancelled) throw new Error('Innloggingen utløp. Prøv igjen.');
    } finally {
      cancelSocial();
      element('cancel').hidden = true;
    }
  });
}

if (location.protocol !== 'https:') {
  notice('Åpne Matbod over HTTPS for å slette en konto på nett.');
} else {
  void perform(async () => {
    const { providers, privacyUrl } = await api('auth/options');
    if (privacyUrl) {
      element('privacy').href = privacyUrl;
      element('privacy').hidden = false;
    }
    for (const id of providers) {
      const button = document.createElement('button');
      button.textContent = id === 'google' ? 'Fortsett med Google' : 'Fortsett med Facebook';
      button.addEventListener('click', () => social(id));
      element('providers').append(button, ' ');
    }
    element('sign-in').hidden = false;
  });
}

element('password-login').addEventListener('submit', (event) => {
  event.preventDefault();
  void perform(async () => {
    const result = await api('login', { email: element('email').value, password: element('password').value });
    element('password-login').reset();
    await signedIn(result.token);
  });
});
element('cancel').addEventListener('click', () => {
  cancelSocial();
  notice('Innloggingen er avbrutt.');
});
element('sign-out').addEventListener('click', () => { void perform(signOut); });
element('delete-account').addEventListener('submit', (event) => {
  event.preventDefault();
  void perform(async () => {
    await api('profile/delete', { confirm: true, password: element('deletion-password').value });
    session = undefined;
    element('delete-account').reset();
    element('confirm').hidden = true;
    notice('Matbod-kontoen er slettet.');
  });
});
