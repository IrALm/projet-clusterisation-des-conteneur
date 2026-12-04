// Tests ajoutés par le binôme (exigence S2 : au moins trois, dont un qui protège
// un comportement important). Comme orders.test.js : PostgreSQL et Redis
// nécessaires, sans worker, sur une base dédiée aux tests.
//
// Deux tests sont marqués « todo » : ils prouvent un défaut de sécurité connu
// et échouent tant qu'il n'est pas corrigé, sans faire échouer la suite.
// Ils passeront au vert à l'étape 11, quand on retirera « todo ».
import test, { after, before } from 'node:test'
import assert from 'node:assert/strict'
import { COOKIE, createTestBuyers } from '../../src/accounts.js'
import { createApp } from '../../src/app.js'
import { config } from '../../src/config.js'
import { pool } from '../../src/db.js'
import { migrate } from '../../src/migrate.js'
import { newRedis } from '../../src/redis.js'
import { createDrop } from '../../src/store.js'

const redis = newRedis()
const servers = []
let url

/** Démarre une instance de l'api sur un port libre et renvoie son adresse. */
const start = (state) => {
  const server = createApp({ redis, state }).listen(0)
  servers.push(server)
  return `http://127.0.0.1:${server.address().port}`
}
const call = (base, method, path, token, body) => fetch(`${base}${path}`, {
  method,
  headers: { 'content-type': 'application/json', ...(token && { cookie: `${COOKIE}=${token}` }) },
  body: body && JSON.stringify(body),
})
const newDrop = () => createDrop({ name: 'Test', description: '', color: '#000000', price_cents: 100, stock: 10, opens_at: new Date(Date.now() - 1000) })

before(async () => {
  await migrate()
  await redis.connect()
  url = start()
})
after(async () => {
  for (const server of servers) {
    server.close()
    server.closeAllConnections()
  }
  redis.destroy()
  await pool.end()
})

// Protège la mise à jour sans erreur (S4) : pendant son arrêt, une réplique se
// déclare « pas prête » pour que Traefik et le Swarm cessent de lui envoyer du
// trafic avant qu'elle ne ferme ses connexions.
test('a stopping replica says it is not ready, while staying alive', async () => {
  const stopping = start({ stopping: true })
  assert.equal((await fetch(`${url}/health/ready`)).status, 200)
  assert.equal((await fetch(`${stopping}/health/ready`)).status, 503)
  assert.equal((await fetch(`${stopping}/health/live`)).status, 200)
})

// Protège la production (S5) : sans LOAD_TEST, personne ne peut créer de comptes
// de test, même avec le jeton d'administration.
test('without LOAD_TEST, test buyers cannot be created, even by an admin', { skip: config.loadTest && 'LOAD_TEST est activé dans cet environnement' }, async () => {
  const res = await fetch(`${url}/api/admin/test-buyers`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', 'x-admin-token': config.adminToken },
    body: JSON.stringify({ count: 1 }),
  })
  assert.equal(res.status, 404)
})

// Défaut connu (S5) : l'api renvoie la trace de pile au client, ce qui dévoile
// les chemins et le code du serveur. Corrigé à l'étape 11.
test('an error never sends the stack trace to the client', { todo: 'défaut connu, corrigé à l\'étape 11' }, async () => {
  const res = await fetch(`${url}/api/account/login`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{"email": ' })
  assert.ok(res.status >= 400)
  const body = await res.text()
  assert.doesNotMatch(body, /"stack"|at .*\.js:\d+/)
})

// LE comportement important : une commande contient le nom et l'adresse de
// l'acheteur. Défaut connu (IDOR) : n'importe quel compte connecté peut la lire
// en devinant son numéro. Corrigé à l'étape 11.
test('nobody can read the order of somebody else', { todo: 'défaut connu (IDOR), corrigé à l\'étape 11' }, async () => {
  const drop = await newDrop()
  const [owner, other] = await createTestBuyers(2)
  const { id } = await (await call(url, 'POST', `/api/drops/${drop.id}/orders`, owner, { size: 42 })).json()
  assert.equal((await call(url, 'GET', `/api/orders/${id}`, owner)).status, 200)
  const res = await call(url, 'GET', `/api/orders/${id}`, other)
  assert.equal(res.status, 404)
})
