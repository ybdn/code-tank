// Cycle de vie (stories 6.1 à 6.3) contre la pile locale et le serveur construit, avec un faux serveur SMTP local (aucun e-mail réel) :
// le cron expire une campagne échue (clé effacée, archives effacées du vrai bucket, e-mail au Boss et au participant, une fois),
// rappelle le Boss 3 jours avant l'échéance (une fois), archive une campagne publiée depuis plus de 30 jours (archives effacées,
// classement toujours lisible). Le Boss d'une campagne expirée en crée une autre.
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
const recus = (adresse: string) => courriels.filter((c) => c.destinataires.includes(adresse)).map((c) => c.message.replace(/=\n/g, '').replace(/=([0-9A-F]{2})/g, (_, h: string) => String.fromCharCode(parseInt(h, 16))))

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
