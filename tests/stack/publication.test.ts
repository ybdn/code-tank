// Publication et résultats (story 5.5) contre la pile locale et le serveur construit, avec un faux serveur SMTP local (aucun e-mail
// réel) : le Boss juge ne publie qu'après le verrouillage (409), les deux Boss publient, un autre compte n'y touche pas (404) ;
// un e-mail par candidat, sans doublon, avec le lien vers ses résultats ; l'entretien et le rapport du seul candidat (404 pour un
// Boss, un autre compte ; 401 sans session) ; le classement public sans la manipulation du Boss juge. Les pages suivent.
import { type AddressInfo, createServer as serveurTcp, type Server as ServeurTcp } from 'node:net'
import { randomBytes } from 'node:crypto'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import type { LigneClassementPublique, Resultat } from '../../shared/utils/campagne'
import { connexion, demarrer, nettoyer, sql, utilisateur } from './aide'

const SECRET_CRON = 'secret-cron-de-test-' + randomBytes(16).toString('hex')
const SITE = 'https://code-tank.test'
const jour = 86_400_000
let serveur: Awaited<ReturnType<typeof demarrer>>
let fauxSmtp: ServeurTcp
const courriels: { destinataires: string[]; message: string }[] = []
const ids: string[] = []
const ligne = (requete: string) => sql(requete).toString().split('\n')[2]!.trim()
const attendre = (ms: number) => new Promise((r) => setTimeout(r, ms))

// Serveur SMTP minimal : il accepte tout et garde chaque message (sans TLS, comme nodemailer l'admet pour 127.0.0.1).
function smtp() {
  return serveurTcp((s) => {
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
          } else courriel.message += (l.startsWith('..') ? l.slice(1) : l) + '\n'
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

// En-têtes dépliés, objet (mots encodés RFC 2047) et corps (quoted-printable) décodés en UTF-8.
const octets = (t: string) => Buffer.from(t.replace(/=([0-9A-F]{2})/gi, (_, h: string) => String.fromCharCode(parseInt(h, 16))), 'latin1').toString('utf8')
function lireCourriel(message: string) {
  const [entete, ...corps] = message.split('\n\n')
  const enTetes = entete!.replace(/\n[ \t]+/g, ' ')
  const brut = /^Subject: (.*)$/m.exec(enTetes)?.[1] ?? ''
  const objet = brut.replace(/=\?UTF-8\?([QB])\?([^?]*)\?=\s*/gi, (_, m: string, v: string) =>
    m.toUpperCase() === 'B' ? Buffer.from(v, 'base64').toString('utf8') : octets(v.replaceAll('_', ' ')))
  const texte = /quoted-printable/i.test(enTetes) ? octets(corps.join('\n\n').replace(/=\n/g, '')) : corps.join('\n\n')
  return { enTetes, objet: objet.trim(), texte }
}

async function envoyer(methode: string, chemin: string, cookie: string, corps: unknown = {}, type = 'application/json') {
  const r = await fetch(serveur.url + chemin, { method: methode, headers: { 'content-type': type, cookie }, body: typeof corps === 'string' ? corps : JSON.stringify(corps) })
  return { statut: r.status, json: await r.json() as Record<string, unknown> }
}
const lire = async (chemin: string, cookie = '') => {
  const r = await fetch(serveur.url + chemin, { headers: { cookie } })
  return { statut: r.status, texte: await r.text() }
}
const cron = () => fetch(serveur.url + '/api/cron/conservation', { headers: { authorization: `Bearer ${SECRET_CRON}` } }).then((r) => r.json())

async function membre() {
  const u = await utilisateur()
  const s = await connexion(u)
  expect((await envoyer('POST', '/api/compte', s.cookie, { pseudo: 'ada_' + randomBytes(4).toString('hex'), charte: true, majeur: true })).statut).toBe(200)
  ids.push(u.id)
  return { ...s, u }
}

// Campagne prete avec un dépôt par candidat, quatre audits terminés chacun (notes de 3, 6 ou 9 par poids / 5 ; une réplique, des
// preuves, des points forts, des pistes) ; Sudo relève une manipulation chez le premier.
async function campagne(boss: Awaited<ReturnType<typeof membre>>, role: 'juge' | 'joueur', candidats: Awaited<ReturnType<typeof membre>>[]) {
  const r = await envoyer('POST', '/api/boss', boss.cookie, {
    titre: 'Publication ' + randomBytes(3).toString('hex'), theme: 'Un minuteur', brief: 'Écris un minuteur.', langages: ['Go'],
    visibilite: 'publique', role_boss: role, max_participants: 5,
    ouverture_inscriptions: new Date(Date.now() - 60_000).toISOString(),
    cloture_depot: new Date(Date.now() + 10 * jour).toISOString(),
    date_resultats: new Date(Date.now() + 20 * jour).toISOString(),
  })
  expect(r.statut).toBe(200)
  const slug = r.json.slug as string
  expect((await envoyer('POST', `/api/boss/${slug}/ouverture`, boss.cookie)).statut).toBe(200)
  const id = ligne(`select id from public.campagne where slug = '${slug}'`)
  const participations: string[] = []
  for (const [n, candidat] of candidats.entries()) {
    const participation = ligne(`insert into public.participation (campagne_id, compte_id, connaissance_envoi_le) values ('${id}', '${candidat.u.id}', now()) returning id`)
    const depot = ligne(`insert into public.depot (participation_id, chemin_stockage, sha256, nb_fichiers, nb_tokens_estime, note_outillage, presentation, demande, droit_declare_le)
      values ('${participation}', '${id}/${participation}/${crypto.randomUUID()}.zip', repeat('a', 64), 1, 100, 6, 'Présentation', 'DEMANDE-${n}', now()) returning id`)
    sql(`insert into public.audit (depot_id, jure, statut, resultat)
      select '${depot}', j.jure, 'termine', jsonb_build_object(
        'criteres', (select jsonb_agg(jsonb_build_object('cle', cle, 'note', poids / 5, 'justification', 'JUSTIFICATION-${n}',
          'preuves', '[{"fichier": "main.go", "ligne": 7, "constat": "PREUVE-${n}"}]'::jsonb)) from public.critere where jure = j.jure and not calcule),
        'points_forts', '["POINT-FORT-${n}"]'::jsonb, 'a_ameliorer', '["PISTE-${n}"]'::jsonb,
        'manipulation_detectee', jsonb_build_object('detectee', ${n === 0} and j.jure = 'sudo', 'preuves', '[]'::jsonb),
        'verdict', 'convaincu', 'replique', 'REPLIQUE-${n}-' || j.jure)
      from (select distinct jure from public.critere) j`)
    participations.push(participation)
  }
  sql(`update public.campagne set statut = 'deliberation' where id = '${id}'`)
  sql(`update public.campagne set statut = 'prete' where id = '${id}'`)
  return { slug, id, participations }
}

let bossJuge: Awaited<ReturnType<typeof membre>>
let bossJoueur: Awaited<ReturnType<typeof membre>>
let c1: Awaited<ReturnType<typeof membre>>
let c2: Awaited<ReturnType<typeof membre>>
let juge: Awaited<ReturnType<typeof campagne>>
let joueur: Awaited<ReturnType<typeof campagne>>

beforeAll(async () => {
  fauxSmtp = smtp()
  const portSmtp = await new Promise<number>((ok) => fauxSmtp.listen(0, '127.0.0.1', () => ok((fauxSmtp.address() as AddressInfo).port)))
  serveur = await demarrer(3933, {
    NUXT_SECRET_DEBIT: 'secret-debit-de-test-' + randomBytes(16).toString('hex'),
    NUXT_SITE_URL: SITE, NUXT_SMTP_HOST: '127.0.0.1', NUXT_SMTP_PORT: String(portSmtp), CRON_SECRET: SECRET_CRON,
  })
  sql('update public.reglage set mode_acces = \'ouvert\'')
  // Participants de campagnes publiées laissées par un autre fichier : déjà prévenus, hors de ce test (le cron les réserverait).
  sql('update public.participation set resultat_prevenu_le = now() where resultat_prevenu_le is null')
  ;[bossJuge, bossJoueur, c1, c2] = [await membre(), await membre(), await membre(), await membre()]
  juge = await campagne(bossJuge, 'juge', [c1, c2])
  joueur = await campagne(bossJoueur, 'joueur', [c1])
  // Fin de délibération déjà annoncée aux Boss : le cron n'enverrait que ce courriel-là, qui n'est pas l'objet de ce test.
  sql('update public.campagne set fin_prevenue_le = now() where fin_prevenue_le is null')
  sql(`insert into public.vote_boss (participation_id, note, commentaire) values ('${juge.participations[0]}', 4, 'COMMENTAIRE-BOSS'), ('${juge.participations[1]}', 9, null)`)
})

afterAll(async () => {
  serveur?.arreter()
  fauxSmtp?.close()
  if (ids.length) sql(`delete from public.campagne where boss_id in (${ids.map((i) => `'${i}'`).join(', ')})`)
  await nettoyer()
})

const publier = (slug: string, cookie: string, type = 'application/json') => envoyer('POST', `/api/boss/${slug}/publication`, cookie, {}, type)
const resultat = async (slug: string, cookie = '') => {
  const r = await lire(`/api/campagnes/${slug}/resultat`, cookie)
  return { statut: r.statut, json: r.statut === 200 ? JSON.parse(r.texte) as Resultat : null }
}

describe('POST /api/boss/[slug]/publication', () => {
  it('refus : 415, 404 (candidat, autre Boss, visiteur), 409 (Boss juge non verrouillé) ; rien n\'est publié', async () => {
    expect((await publier(juge.slug, bossJuge.cookie, 'application/x-www-form-urlencoded')).statut).toBe(415)
    for (const cookie of [c1.cookie, bossJoueur.cookie, '']) expect((await publier(juge.slug, cookie)).statut).toBe(404)
    expect(await publier(juge.slug, bossJuge.cookie)).toEqual({ statut: 409, json: expect.objectContaining({ message: 'Verrouille tes votes avant de publier.' }) })
    expect(ligne(`select statut || ' ' || (publiee_le is null) from public.campagne where id = '${juge.id}'`)).toBe('prete true')
    expect((await resultat(juge.slug, c1.cookie)).statut).toBe(404)
    expect(courriels).toHaveLength(0)
  })

  it('Boss juge verrouillé : publication, publiee_le posée par la base, un seul e-mail par candidat avec le lien vers ses résultats', async () => {
    sql(`update public.vote_boss set verrouille_le = now() where participation_id in ('${juge.participations.join("', '")}')`)
    expect(await publier(juge.slug, bossJuge.cookie)).toEqual({ statut: 200, json: { statut: 'publiee' } })
    expect(ligne(`select statut || ' ' || (publiee_le is not null) from public.campagne where id = '${juge.id}'`)).toBe('publiee true')
    for (let i = 0; i < 50 && courriels.length < 2; i++) await attendre(100)
    await attendre(500)
    expect(courriels.map((c) => c.destinataires).sort()).toEqual([[c1.u.email], [c2.u.email]].sort())
    const { enTetes, objet, texte } = lireCourriel(courriels[0]!.message)
    expect(enTetes).toMatch(/^From: .*<code-tank@ybdn\.io>/m)
    expect(objet).toMatch(/^Code Tank — Publication \w+ : les résultats sont publiés$/)
    expect(texte.match(/https?:\/\/\S+/g)).toEqual([`${SITE}/campagnes/${juge.slug}/resultat`, SITE])
    expect(ligne(`select count(*) from public.participation where campagne_id = '${juge.id}' and resultat_prevenu_le is not null`)).toBe('2')
    // Ni un second constat ni le cron ne renvoient rien.
    expect((await publier(juge.slug, bossJuge.cookie)).statut).toBe(409)
    expect(await cron()).toMatchObject({ resultats_prevenus: 0 })
    await attendre(500)
    expect(courriels).toHaveLength(2)
    expect(serveur.journal()).not.toContain(c1.u.email)
  })

  it('Boss joueur : publie sans verrouillage ; le cron ne renvoie rien', async () => {
    expect(await publier(joueur.slug, bossJoueur.cookie)).toEqual({ statut: 200, json: { statut: 'publiee' } })
    for (let i = 0; i < 50 && courriels.length < 3; i++) await attendre(100)
    expect(courriels).toHaveLength(3)
    expect(courriels[2]!.destinataires).toEqual([c1.u.email])
  })
})

describe('résultats d\'un candidat', () => {
  it('entretien et rapport du candidat seul : 200 pour lui, 404 pour un Boss ou un autre compte, 401 sans session', async () => {
    const r = await resultat(juge.slug, c1.cookie)
    expect(r.statut).toBe(200)
    const { entretien, rapport } = r.json!
    expect(entretien).toMatchObject({ slug: juge.slug, participation_id: juge.participations[0], statut: 'classe', note_boss: 4, commentaire_boss: 'COMMENTAIRE-BOSS', demande: 'DEMANDE-0' })
    expect(entretien.jures.map((j) => j.jure)).toEqual(['lint', 'pitch', 'refacto', 'sudo'])
    expect(entretien.jures[0]).toMatchObject({ verdict: 'convaincu', replique: 'REPLIQUE-0-lint' })
    expect(typeof entretien.score).toBe('number')
    expect(rapport.participation_id).toBe(juge.participations[0])
    const sudo = rapport.jures.find((j) => j.jure === 'sudo')!
    expect(sudo).toMatchObject({ points_forts: ['POINT-FORT-0'], a_ameliorer: ['PISTE-0'] })
    expect(sudo.criteres[0]!.preuves).toEqual([{ fichier: 'main.go', ligne: 7, constat: 'PREUVE-0' }])
    expect(JSON.stringify(r.json)).not.toMatch(/manipulation|PREUVE-1|REPLIQUE-1|POINT-FORT-1/)
    expect((await resultat(juge.slug, c2.cookie)).json!.entretien.participation_id).toBe(juge.participations[1])
    for (const cookie of [bossJuge.cookie, bossJoueur.cookie]) expect((await resultat(juge.slug, cookie)).statut, 'Boss').toBe(404)
    expect((await resultat(joueur.slug, c2.cookie)).statut).toBe(404)
    expect((await resultat(juge.slug)).statut).toBe(401)
  })

  it('réplique masquée : nulle dans l\'entretien', async () => {
    sql(`update public.audit set replique_masquee = true where jure = 'sudo' and depot_id = (select id from public.depot where participation_id = '${juge.participations[0]}')`)
    const { entretien } = (await resultat(juge.slug, c1.cookie)).json!
    expect(entretien.jures.find((j) => j.jure === 'sudo')!.replique).toBeNull()
    expect(entretien.jures.find((j) => j.jure === 'lint')!.replique).toBe('REPLIQUE-0-lint')
  })

  it('pages : résultats du candidat, 404 pour un Boss', async () => {
    const page = await lire(`/campagnes/${juge.slug}/resultat`, c1.cookie)
    expect(page.statut).toBe(200)
    for (const attendu of ['REPLIQUE-0-lint', 'main.go:7', 'PREUVE-0', 'POINT-FORT-0', 'PISTE-0', 'COMMENTAIRE-BOSS', 'DEMANDE-0']) expect(page.texte).toContain(attendu)
    expect(page.texte).not.toContain('REPLIQUE-1')
    expect((await lire(`/campagnes/${juge.slug}/resultat`, bossJuge.cookie)).statut).toBe(404)
  })
})

describe('classement public', () => {
  it('visiteur : pseudos, scores, notes par critère, rang ; ni manipulation, ni vote, ni rapport', async () => {
    const r = await lire(`/api/campagnes/${juge.slug}/classement`)
    expect(r.statut).toBe(200)
    const lus = JSON.parse(r.texte) as LigneClassementPublique[]
    expect(lus).toHaveLength(2)
    expect(lus.every((l) => l.statut === 'classe' && typeof l.score === 'number' && l.rang !== null && l.notes!.length === 8 && Array.isArray(l.decisions))).toBe(true)
    expect(lus.map((l) => l.rang).sort()).toEqual([1, 2])
    for (const secret of ['manipulation', 'COMMENTAIRE-BOSS', 'PREUVE', 'JUSTIFICATION', 'REPLIQUE', 'POINT-FORT', 'PISTE', 'DEMANDE']) expect(r.texte).not.toContain(secret)
    const page = await lire(`/campagnes/${juge.slug}`)
    expect(page.statut).toBe(200)
    expect(page.texte).toContain('Résultats')
    expect(page.texte).not.toContain('REPLIQUE')
  })

  it('campagne non publiée : classement vide pour un visiteur', async () => {
    const attente = await campagne(bossJoueur, 'joueur', [c2])
    expect(JSON.parse((await lire(`/api/campagnes/${attente.slug}/classement`)).texte)).toEqual([])
  })
})
