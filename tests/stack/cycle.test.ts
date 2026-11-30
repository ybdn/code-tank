// Cycle de vie (stories 6.1 à 6.3) contre la pile locale et le serveur construit, avec un faux serveur SMTP local (aucun e-mail réel) :
// le cron expire une campagne échue (clé effacée, archives effacées du vrai bucket, e-mail au Boss et au participant, une fois),
// rappelle le Boss 3 jours avant l'échéance (une fois), archive une campagne publiée depuis plus de 30 jours (archives effacées,
// classement toujours lisible). Le Boss d'une campagne expirée en crée une autre. Suppression de compte (story 6.4) : DELETE /api/compte
// selon les trois cas (campagne non publiée, publiée, Boss) ; comptes inactifs (story 6.5) : prévenus une fois, supprimés 30 jours après,
// épargnés s'ils se reconnectent.
import { createServer, type AddressInfo, type Server } from 'node:net'
import { randomBytes, randomInt, randomUUID } from 'node:crypto'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import { API, demarrer, nettoyer, sql, connexion, statut, utilisateur } from './aide'

const SECRET_CRON = 'secret-cron-de-test-' + randomBytes(16).toString('hex')
const jour = 86_400_000
let serveur: Awaited<ReturnType<typeof demarrer>>
let fauxSmtp: Server
const courriels: { destinataires: string[]; message: string }[] = []
const ids: string[] = []
const campagnes: string[] = []
const ligne = (requete: string) => sql(requete).toString().split('\n')[2]!.trim()

// Serveur SMTP minimal : il accepte tout et garde chaque message (sans TLS, comme nodemailer l'admet pour 127.0.0.1).
function smtp() {
  return createServer((s) => {
    let tampon = ''
    let donnees = false
    let courriel = { destinataires: [] as string[], message: '' }
    s.write('220 faux\r\n')
    s.on('data', (d) => {
      tampon += d.toString('latin1')
      let i
      while ((i = tampon.indexOf('\r\n')) >= 0) {
        const l = tampon.slice(0, i)
        tampon = tampon.slice(i + 2)
        if (donnees) {
          if (l === '.') {
            donnees = false
            courriels.push(courriel)
            courriel = { destinataires: [], message: '' }
            s.write('250 ok\r\n')
          } else courriel.message += l + '\n'
          continue
        }
        const commande = l.slice(0, 4).toUpperCase()
        if (commande === 'EHLO' || commande === 'HELO') s.write('250 faux\r\n')
        else if (commande === 'RCPT') { courriel.destinataires.push(l.replace(/^RCPT TO:\s*<?([^>]*)>?.*$/i, '$1')); s.write('250 ok\r\n') }
        else if (commande === 'DATA') { donnees = true; s.write('354 vas-y\r\n') }
        else if (commande === 'QUIT') s.end('221 au revoir\r\n')
        else s.write('250 ok\r\n')
      }
    })
    s.on('error', () => {})
  })
}
// Les e-mails reçus par une adresse, avec leur corps décodé (quoted-printable) pour y chercher des mots.
const recus = (adresse: string) => courriels.filter((c) => c.destinataires.includes(adresse)).map((c) => Buffer.from(c.message.replace(/=\n/g, '').replace(/=([0-9A-F]{2})/g, (_, h: string) => String.fromCharCode(parseInt(h, 16))), 'latin1').toString('utf8'))

async function envoyer(methode: string, chemin: string, cookie: string, corps: unknown = {}) {
  const r = await fetch(serveur.url + chemin, {
    method: methode, headers: { 'x-forwarded-for': `10.${randomInt(256)}.${randomInt(256)}.${randomInt(1, 255)}`, 'content-type': 'application/json', cookie }, body: JSON.stringify(corps),
  })
  return { statut: r.status, json: await r.json() as Record<string, unknown> }
}
const cron = () => fetch(serveur.url + '/api/cron/conservation', { headers: { authorization: `Bearer ${SECRET_CRON}` } }).then((r) => r.json() as Promise<Record<string, number>>)

async function membre() {
  const u = await utilisateur()
  const s = await connexion(u)
  expect((await envoyer('POST', '/api/compte', s.cookie, { pseudo: 'ada_' + randomBytes(4).toString('hex'), charte: true, majeur: true })).statut).toBe(200)
  ids.push(u.id)
  return { ...s, u }
}
type Membre = Awaited<ReturnType<typeof membre>>

// Campagne ouverte du Boss, avec un candidat inscrit et son dépôt : l'archive est envoyée dans le vrai bucket.
async function campagne(boss: Membre, candidat: Membre) {
  const r = await envoyer('POST', '/api/boss', boss.cookie, {
    titre: 'Cycle ' + randomBytes(3).toString('hex'), theme: 'Un minuteur', brief: 'Écris un minuteur.', langages: ['Go'],
    visibilite: 'publique', role_boss: 'juge', max_participants: 5,
    ouverture_inscriptions: new Date(Date.now() - 60_000).toISOString(), cloture_depot: new Date(Date.now() + 10 * jour).toISOString(),
    date_resultats: new Date(Date.now() + 20 * jour).toISOString(),
  })
  expect(r.statut).toBe(200)
  const slug = r.json.slug as string
  expect((await envoyer('POST', `/api/boss/${slug}/ouverture`, boss.cookie)).statut).toBe(200)
  const id = ligne(`select id from public.campagne where slug = '${slug}'`)
  campagnes.push(id)
  const participation = ligne(`insert into public.participation (campagne_id, compte_id, connaissance_envoi_le) values ('${id}', '${candidat.u.id}', now()) returning id`)
  const chemin = `${id}/${participation}/${randomUUID()}.zip`
  const envoi = await fetch(`${API}/storage/v1/object/depots/${chemin}`, {
    method: 'POST', headers: { apikey: statut.SERVICE_ROLE_KEY, authorization: `Bearer ${statut.SERVICE_ROLE_KEY}`, 'content-type': 'application/zip' }, body: 'PK',
  })
  expect(envoi.status).toBe(200)
  sql(`insert into public.depot (participation_id, chemin_stockage, sha256, nb_fichiers, nb_tokens_estime, presentation, droit_declare_le)
    values ('${participation}', '${chemin}', repeat('a', 64), 1, 100, 'Présentation', now())`)
  return { slug, id, chemin }
}
const present = async (chemin: string) => (await fetch(`${API}/storage/v1/object/depots/${chemin}`, {
  headers: { apikey: statut.SERVICE_ROLE_KEY, authorization: `Bearer ${statut.SERVICE_ROLE_KEY}` },
})).status === 200
const dates = (id: string, ouverture: string, cloture: string, resultats: string) =>
  sql(`update public.campagne set ouverture_inscriptions = now() - interval '${ouverture}', cloture_depot = now() - interval '${cloture}', date_resultats = now() + interval '${resultats}' where id = '${id}'`)

let bossA: Membre, candidatA: Membre, bossB: Membre, bossC: Membre, candidatC: Membre
let expiree: Awaited<ReturnType<typeof campagne>>
let rappelee: Awaited<ReturnType<typeof campagne>>
let archivee: Awaited<ReturnType<typeof campagne>>

beforeAll(async () => {
  fauxSmtp = smtp()
  const port = await new Promise<number>((ok) => fauxSmtp.listen(0, '127.0.0.1', () => ok((fauxSmtp.address() as AddressInfo).port)))
  serveur = await demarrer(3934, {
    NUXT_SECRET_DEBIT: 'secret-debit-de-test-' + randomBytes(16).toString('hex'),
    NUXT_SITE_URL: 'https://code-tank.test', NUXT_SMTP_HOST: '127.0.0.1', NUXT_SMTP_PORT: String(port), CRON_SECRET: SECRET_CRON,
  })
  sql('update public.reglage set mode_acces = \'ouvert\'')
  ;[bossA, candidatA, bossB, bossC, candidatC] = [await membre(), await membre(), await membre(), await membre(), await membre()]
  ;[expiree, rappelee, archivee] = [await campagne(bossA, candidatA), await campagne(bossB, candidatA), await campagne(bossC, candidatC)]
  // Les e-mails d'autres fichiers (fin de délibération, résultats) ne sont pas l'objet de ce test.
  sql('update public.campagne set fin_prevenue_le = now() where fin_prevenue_le is null')
  sql('update public.participation set resultat_prevenu_le = now() where resultat_prevenu_le is null')
})

afterAll(async () => {
  serveur?.arreter()
  fauxSmtp?.close()
  // Une campagne dont le Boss est supprimé n'a plus de boss_id : on la retire par son id.
  if (campagnes.length) sql(`delete from public.campagne where id in (${campagnes.map((i) => `'${i}'`).join(', ')})`)
  if (ids.length) sql(`delete from public.campagne where boss_id in (${ids.map((i) => `'${i}'`).join(', ')})`)
  await nettoyer()
})

describe('cron : rappel à 3 jours (story 6.2)', () => {
  it('une campagne ouverte dont l\'échéance tombe dans 2 jours : un rappel au Boss, une seule fois', async () => {
    dates(rappelee.id, '10 days', '1 hour', '2 days')
    expect((await cron()).rappels_prevenus).toBeGreaterThanOrEqual(1)
    const mails = recus(bossB.u.email)
    expect(mails).toHaveLength(1)
    expect(mails[0]).toContain('Lance la délibération')
    expect(mails[0]).toContain(`/boss/${rappelee.slug}`)
    await cron()
    expect(recus(bossB.u.email)).toHaveLength(1)
    expect(recus(bossA.u.email)).toHaveLength(0)
  })
})

describe('cron : expiration (story 6.1)', () => {
  it('une campagne échue expire : archives effacées du bucket, e-mail au Boss et au participant, une seule fois', async () => {
    expect(await present(expiree.chemin)).toBe(true)
    dates(expiree.id, '10 days', '5 days', '-1 day')
    const r = await cron()
    expect(r.expirees).toBeGreaterThanOrEqual(1)
    expect(ligne(`select statut from public.campagne where id = '${expiree.id}'`)).toBe('expiree')
    expect(await present(expiree.chemin)).toBe(false)
    expect(recus(bossA.u.email)).toHaveLength(1)
    expect(recus(bossA.u.email)[0]).toContain('a expiré')
    // candidatA est aussi inscrit à la campagne de rappel, non expirée : un seul e-mail, celui de l'expiration.
    expect(recus(candidatA.u.email)).toHaveLength(1)
    await cron()
    expect(recus(bossA.u.email)).toHaveLength(1)
    expect(recus(candidatA.u.email)).toHaveLength(1)
  })

  it('le Boss d\'une campagne expirée en crée une nouvelle ; l\'ancienne n\'est plus accessible', async () => {
    const r = await envoyer('POST', '/api/boss', bossA.cookie, {
      titre: 'Encore ' + randomBytes(3).toString('hex'), theme: 'Un minuteur', brief: 'Écris un minuteur.', langages: ['Go'],
      visibilite: 'publique', role_boss: 'juge', max_participants: 5,
      ouverture_inscriptions: new Date(Date.now() + jour).toISOString(), cloture_depot: new Date(Date.now() + 5 * jour).toISOString(),
      date_resultats: new Date(Date.now() + 10 * jour).toISOString(),
    })
    expect(r.statut).toBe(200)
    expect((await fetch(`${serveur.url}/api/campagnes/${expiree.slug}`)).status).toBe(404)
  })
})

describe('cron : archivage à 30 jours (story 6.3)', () => {
  it('publiée depuis 31 jours : archivée, archives effacées, classement toujours lisible', async () => {
    sql(`update public.campagne set statut = 'deliberation' where id = '${archivee.id}'`)
    sql(`update public.campagne set statut = 'prete' where id = '${archivee.id}'`)
    sql(`update public.campagne set statut = 'publiee', publiee_le = now() - interval '31 days' where id = '${archivee.id}'`)
    const avant = await (await fetch(`${serveur.url}/api/campagnes/${archivee.slug}/classement`)).json() as { pseudo: string }[]
    expect(avant).toHaveLength(1)
    expect(await present(archivee.chemin)).toBe(true)
    expect((await cron()).archivees).toBeGreaterThanOrEqual(1)
    expect(ligne(`select statut from public.campagne where id = '${archivee.id}'`)).toBe('archivee')
    expect(await present(archivee.chemin)).toBe(false)
    expect(await (await fetch(`${serveur.url}/api/campagnes/${archivee.slug}/classement`)).json()).toEqual(avant)
    expect((await cron()).archivees).toBe(0)
  })
})

// Utilisateur Auth encore là ? (clé de service)
const existe = async (id: string) => (await fetch(`${API}/auth/v1/admin/users/${id}`, {
  headers: { apikey: statut.SERVICE_ROLE_KEY, authorization: `Bearer ${statut.SERVICE_ROLE_KEY}` },
})).status === 200
const publier = (id: string) => {
  sql(`update public.campagne set statut = 'deliberation' where id = '${id}'`)
  sql(`update public.campagne set statut = 'prete' where id = '${id}'`)
  sql(`update public.campagne set statut = 'publiee', publiee_le = now() where id = '${id}'`)
}

describe('suppression de son compte (story 6.4)', () => {
  it('refuse sans session, sans JSON ou sans confirmation, et ne supprime rien', async () => {
    const m = await membre()
    expect((await envoyer('DELETE', '/api/compte', '', { confirmation: true })).statut).toBe(401)
    expect((await envoyer('DELETE', '/api/compte', m.cookie, {})).statut).toBe(400)
    expect((await envoyer('DELETE', '/api/compte', m.cookie, { confirmation: 'oui' })).statut).toBe(400)
    const sansJson = await fetch(serveur.url + '/api/compte', { method: 'DELETE', headers: { cookie: m.cookie, 'content-type': 'text/plain' }, body: 'x' })
    expect(sansJson.status).toBe(415)
    expect(await existe(m.u.id)).toBe(true)
  })

  it('campagne non publiée : participation, dépôt et archive disparaissent, l\'utilisateur Auth aussi, la session ne vaut plus', async () => {
    const [boss, candidat] = [await membre(), await membre()]
    const c = await campagne(boss, candidat)
    expect(await present(c.chemin)).toBe(true)
    expect((await envoyer('DELETE', '/api/compte', candidat.cookie, { confirmation: true })).statut).toBe(200)
    expect(ligne(`select count(*) from public.participation where campagne_id = '${c.id}'`)).toBe('0')
    expect(ligne(`select count(*) from public.depot d join public.participation p on p.id = d.participation_id where p.campagne_id = '${c.id}'`)).toBe('0')
    expect(await present(c.chemin)).toBe(false)
    expect(ligne(`select count(*) from public.compte where id = '${candidat.u.id}'`)).toBe('0')
    expect(await existe(candidat.u.id)).toBe(false)
    expect((await fetch(`${API}/auth/v1/user`, { headers: { apikey: statut.ANON_KEY, authorization: `Bearer ${candidat.jeton}` } })).ok).toBe(false)
    expect((await envoyer('DELETE', '/api/compte', candidat.cookie, { confirmation: true })).statut).toBe(401)
  })

  it('campagne publiée : la ligne du classement reste sous « candidat supprimé », le code est effacé', async () => {
    const [boss, candidat] = [await membre(), await membre()]
    const c = await campagne(boss, candidat)
    publier(c.id)
    const avant = await (await fetch(`${serveur.url}/api/campagnes/${c.slug}/classement`)).json() as { pseudo: string; statut: string }[]
    expect(avant).toHaveLength(1)
    expect((await envoyer('DELETE', '/api/compte', candidat.cookie, { confirmation: true })).statut).toBe(200)
    expect(await present(c.chemin)).toBe(false)
    const apres = await (await fetch(`${serveur.url}/api/campagnes/${c.slug}/classement`)).json() as { pseudo: string; statut: string }[]
    expect(apres).toEqual([{ ...avant[0], pseudo: 'candidat supprimé' }])
    expect(ligne(`select count(*) from public.participation where campagne_id = '${c.id}' and compte_id is null`)).toBe('1')
    expect(ligne(`select count(*) from public.depot d join public.participation p on p.id = d.participation_id where p.campagne_id = '${c.id}' and d.chemin_stockage is null and d.presentation is null`)).toBe('1')
    expect(await existe(candidat.u.id)).toBe(false)
  })

  it('Boss d\'une campagne non publiée : elle expire, les archives partent, le participant est prévenu une fois', async () => {
    const [boss, candidat] = [await membre(), await membre()]
    const c = await campagne(boss, candidat)
    expect((await envoyer('DELETE', '/api/compte', boss.cookie, { confirmation: true })).statut).toBe(200)
    expect(ligne(`select statut || ':' || coalesce(boss_id::text, 'sans')  from public.campagne where id = '${c.id}'`)).toBe('expiree:sans')
    expect(await present(c.chemin)).toBe(false)
    expect(await existe(boss.u.id)).toBe(false)
    await cron()
    expect(recus(candidat.u.email)).toHaveLength(1)
    expect(recus(candidat.u.email)[0]).toContain('a expiré')
    await cron()
    expect(recus(candidat.u.email)).toHaveLength(1)
    expect((await fetch(`${serveur.url}/api/campagnes/${c.slug}`)).status).toBe(404)
  })
})

describe('comptes inactifs (story 6.5)', () => {
  it('prévenu une fois après 24 mois, supprimé 30 jours après sans connexion ; un compte reconnecté est épargné', async () => {
    const [boss, dormant, revenant] = [await membre(), await membre(), await membre()]
    const c = await campagne(boss, dormant)
    sql(`update auth.users set last_sign_in_at = now() - interval '25 months' where id in ('${dormant.u.id}', '${revenant.u.id}')`)
    expect((await cron()).comptes_prevenus).toBeGreaterThanOrEqual(2)
    for (const m of [dormant, revenant]) {
      expect(recus(m.u.email)).toHaveLength(1)
      expect(recus(m.u.email)[0]).toContain('dans les 30 jours')
      expect(ligne(`select prevenu_inactivite_le is not null from public.compte where id = '${m.u.id}'`)).toBe('t')
    }
    await cron()
    expect(recus(dormant.u.email)).toHaveLength(1)
    expect(await existe(dormant.u.id)).toBe(true)
    // Les 30 jours passent ; le revenant s'est reconnecté après la marque.
    sql(`update public.compte set prevenu_inactivite_le = now() - interval '31 days' where id in ('${dormant.u.id}', '${revenant.u.id}')`)
    sql(`update auth.users set last_sign_in_at = now() - interval '1 day' where id = '${revenant.u.id}'`)
    expect(await present(c.chemin)).toBe(true)
    expect((await cron()).comptes_supprimes).toBeGreaterThanOrEqual(1)
    expect(await existe(dormant.u.id)).toBe(false)
    expect(ligne(`select count(*) from public.participation where campagne_id = '${c.id}'`)).toBe('0')
    expect(await present(c.chemin)).toBe(false)
    expect(await existe(revenant.u.id)).toBe(true)
    expect(ligne(`select prevenu_inactivite_le is null from public.compte where id = '${revenant.u.id}'`)).toBe('t')
  })
})

describe('cron : purges (story 6.6)', () => {
  it('un envoi sans dépôt vieux de 25 h est effacé du bucket, un envoi récent reste ; le débit de plus de 24 h part', async () => {
    const envoyerZip = async (chemin: string) => expect((await fetch(`${API}/storage/v1/object/depots/${chemin}`, {
      method: 'POST', headers: { apikey: statut.SERVICE_ROLE_KEY, authorization: `Bearer ${statut.SERVICE_ROLE_KEY}`, 'content-type': 'application/zip' }, body: 'PK',
    })).status).toBe(200)
    const vieux = `${randomUUID()}/${randomUUID()}/${randomUUID()}.zip`
    const recent = `${randomUUID()}/${randomUUID()}/${randomUUID()}.zip`
    await envoyerZip(vieux)
    await envoyerZip(recent)
    sql(`update storage.objects set created_at = now() - interval '25 hours' where bucket_id = 'depots' and name = '${vieux}'`)
    sql(`insert into public.debit (empreinte, action, le) values (repeat('d', 64), 'purge', now() - interval '25 hours')`)
    expect((await cron()).debit_purge).toBeGreaterThanOrEqual(1)
    expect(await present(vieux)).toBe(false)
    expect(await present(recent)).toBe(true)
    expect(ligne(`select count(*) from public.debit where action = 'purge'`)).toBe('0')
    sql(`delete from public.debit where action = 'purge'`)
    await fetch(`${API}/storage/v1/object/depots/${recent}`, { method: 'DELETE', headers: { apikey: statut.SERVICE_ROLE_KEY, authorization: `Bearer ${statut.SERVICE_ROLE_KEY}` } })
  })
})
