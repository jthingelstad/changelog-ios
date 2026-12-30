// A fictional account on the Release Notes dev server, for the App Store's
// screenshots. Everything here is made up; the photo is a drawing.
//
//   node scripts/store/account.mjs <file for the token>
//
// It signs a new account in as the web does (the code comes from the dev
// server's mailbox), fills it, and writes a token for it to that file,
// readable by you alone. Never production: it takes only this Mac's address.
import { readFile, writeFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';

const server = process.env.CHANGELOG_DEV_URL ?? 'http://localhost:8790';
if (!['localhost', '127.0.0.1'].includes(new URL(server).hostname))
  throw new Error("CHANGELOG_DEV_URL must be this Mac's dev server.");
const out = process.argv[2];
if (!out) throw new Error('Name a file for the token.');

async function call(method, path, body, headers = {}) {
  const res = await fetch(server + path, {
    method,
    headers: { origin: server, ...(body ? { 'content-type': 'application/json' } : {}), ...headers },
    body: body ? JSON.stringify(body) : undefined
  });
  // The path and the status only: an answer can hold the token.
  if (!res.ok) throw new Error(`${method} ${path}: ${res.status}`);
  return res;
}

const email = `robin-${randomUUID().slice(0, 8)}@example.com`;
await call('POST', '/api/auth/start', { email });
const mail = await (await call('GET', `/dev-mail/?to=${email}`)).text();
const code = mail.match(/code where you asked: (\d+)/)?.[1];
if (!code) throw new Error('No code in the dev mailbox.');
const signedIn = await call('POST', '/api/auth/verify', { email, code });
// Its usual name, or the one a dev server that serves Safari over http gives it.
const cookie = (signedIn.headers.get('set-cookie') ?? '').match(/(?:__Host-rn|rn-dev)=[^;, ]+/)?.[0];
if (!cookie) throw new Error('Not signed in.');
await call(
  'PUT',
  '/api/me',
  {
    birthday: '1985-03-02',
    send_time: '06:00',
    place: { name: 'Minneapolis', region: 'Minnesota', country: 'United States', tz: 'America/Chicago', lat: 44.98, lon: -93.26 }
  },
  { cookie }
);
const { token } = await (
  await call(
    'POST',
    '/api/tokens',
    { name: 'Changelog', scopes: ['notes:write', 'media:write', 'upcoming', 'activity', 'notes:all'], expiry: 'never' },
    { cookie }
  )
).json();
const v1 = (method, path, body) =>
  call(method, '/v1' + path, body, { authorization: `Bearer ${token}`, 'idempotency-key': randomUUID() }).then((r) => r.json());

const { today } = await v1('GET', '/me');
const add = (days, from = today) => new Date(Date.parse(from + 'T12:00:00Z') + days * 864e5).toISOString().slice(0, 10);
const spot = async (lat, lon, venue) => {
  const { place } = await v1('POST', '/places/here', { lat, lon, accuracy_m: 20 });
  return venue ? { ...place, venue } : place;
};

const bytes = await readFile(new URL('lake.jpg', import.meta.url));
const form = await v1('POST', '/uploads', { name: 'lake.jpg', type: 'image/jpeg', size: bytes.length });
const fields = new FormData();
for (const [name, value] of Object.entries(form.fields)) fields.append(name, value);
fields.append('file', new File([bytes], 'lake.jpg', { type: 'image/jpeg' }));
const put = await fetch(new URL(form.url, server), { method: 'POST', body: fields });
if (!put.ok) throw new Error(`The photo: ${put.status}`);

// Oldest first, each at its UTC time. Each spot is a public place in Minneapolis.
for (const [days, at, text, place, uploads] of [
  [-365, '23:10', 'First snow that stuck. Shoveled twice and didn’t mind. #winter'],
  [-9, '21:40', 'Finished the bookshelf. It’s level, which nobody will believe. #house', [44.9629, -93.2683]],
  [-6, '15:05', 'Tried the new bakery with Sam. Go back for the rye. #food', [44.9886, -93.2553]],
  [-4, '17:30', 'Ran the river loop without stopping. #running', [44.9806, -93.2519]],
  [-2, '13:20', 'Up at the lake before anyone else. Not a sound. #outside', [44.9486, -93.3089],
    [{ upload: form.upload, type: 'image/jpeg', name: 'lake.jpg' }]],
  [-1, '20:15', 'Long lunch with Dad. He told the canoe story again, and it was better this time. #family', [44.9697, -93.2869]],
  [0, '12:50', 'Coffee on the porch before the house woke up.'],
  [0, '16:35', 'Fixed the squeaky door. Three years, one drop of oil. #house']
]) {
  const written = `${add(days)}T${at}:00Z`;
  await v1('POST', '/notes', {
    text,
    date: add(days),
    // Early in the day, a time still ahead is left out.
    ...(Date.parse(written) < Date.now() ? { written_at: written } : {}),
    ...(place ? { place: await spot(...place) } : {}),
    ...(uploads ? { uploads } : {})
  });
}

await v1('POST', '/upcoming/batch', {
  add: [
    { kind: 'event', title: 'Book club at Priya’s', date: add(3) },
    { kind: 'birthday', title: 'Mom', date: add(11).slice(5), year: 1957 },
    { kind: 'trip', title: 'A week away', date: add(24), end_date: add(31), place: 'Paris' },
    { kind: 'anniversary', title: 'Sam and me', date: '06-20', year: 2014 },
    { kind: 'birthday', title: 'Theo', date: '04-08', year: 2019 }
  ]
});

for (const [name, lat, lon] of [
  ['The library', 44.9803, -93.2703],
  ['Climbing gym', 44.9912, -93.2489]
])
  await v1('POST', '/check-ins/places', { name, lat, lon });
for (const [days, from, to, lat, lon] of [
  [-5, '15:00', '16:20', 44.9803, -93.2703],
  [-3, '23:00', '23:55', 44.9912, -93.2489],
  [-1, '16:05', '17:30', 44.9803, -93.2703]
])
  await v1('POST', '/check-ins', {
    arrived: `${add(days)}T${from}:00Z`,
    left: `${add(days)}T${to}:00Z`,
    lat,
    lon,
    source: 'visit'
  });

await writeFile(out, token, { mode: 0o600 });
console.log(`A fictional account is ready on ${server}, on ${today}.`);
