// Classement et décisions (story 5.4) contre la pile locale et le serveur construit : le Boss juge ne lit rien du classement avant
// de verrouiller ses votes ; ensuite, deux dépôts à égalité (rang partagé), départage, disqualification (manipulation relevée par
// Sudo), refus 409, 400, 404, 415 ; le Boss joueur lit le classement et ne décide rien. La page suit.
import { randomBytes } from 'node:crypto'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import type { LigneClassement } from '../../shared/utils/campagne'
import { connexion, demarrer, nettoyer, sql, utilisateur } from './aide'

const jour = 86_400_000
let serveur: Awaited<ReturnType<typeof demarrer>>
const ids: string[] = []
const ligne = (requete: string) => sql(requete).toString().split('\n')[2]!.trim()

async function envoyer(methode: string, chemin: string, cookie: string, corps: unknown = {}, type = 'application/json') {
  const r = await fetch(serveur.url + chemin, { method: methode, headers: { 'content-type': type, cookie }, body: typeof corps === 'string' ? corps : JSON.stringify(corps) })
  return { statut: r.status, json: await r.json() as Record<string, unknown> }
}
const lire = async (chemin: string, cookie: string) => {
  const r = await fetch(serveur.url + chemin, { headers: { cookie } })
  return { statut: r.status, texte: await r.text() }
}

async function membre() {
  const u = await utilisateur()
  const s = await connexion(u)
  expect((await envoyer('POST', '/api/compte', s.cookie, { pseudo: 'ada_' + randomBytes(4).toString('hex'), charte: true, majeur: true })).statut).toBe(200)
  ids.push(u.id)
  return { ...s, u }
}

// Campagne en délibération avec un dépôt par candidat, quatre audits terminés chacun : mêmes notes, donc égalité ; Sudo relève une
// manipulation chez le premier si `manipulation`.
async function campagne(boss: Awaited<ReturnType<typeof membre>>, role: 'juge' | 'joueur', candidats: Awaited<ReturnType<typeof membre>>[], manipulation = false) {
  const r = await envoyer('POST', '/api/boss', boss.cookie, {
    titre: 'Décision ' + randomBytes(3).toString('hex'), theme: 'Un minuteur', brief: 'Écris un minuteur.', langages: ['Go'],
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
    const depot = ligne(`insert into public.depot (participation_id, chemin_stockage, sha256, nb_fichiers, nb_tokens_estime, note_outillage, presentation, droit_declare_le)
      values ('${participation}', '${id}/${participation}/${crypto.randomUUID()}.zip', repeat('a', 64), 1, 100, 6, 'Présentation', now()) returning id`)
    sql(`insert into public.audit (depot_id, jure, statut, resultat)
      select '${depot}', j.jure, 'termine', jsonb_build_object(
        'criteres', (select jsonb_agg(jsonb_build_object('cle', cle, 'note', poids / 5, 'justification', 'JUSTIFICATION-SECRETE',
          'preuves', '[{"fichier": "main.go", "ligne": 1, "constat": "PREUVE-SECRETE"}]'::jsonb)) from public.critere where jure = j.jure and not calcule),
        'points_forts', '["POINT-FORT-SECRET"]'::jsonb, 'a_ameliorer', '["PISTE-SECRETE"]'::jsonb,
        'manipulation_detectee', jsonb_build_object('detectee', ${manipulation && n === 0} and j.jure = 'sudo', 'preuves', '[]'::jsonb),
        'verdict', 'convaincu', 'replique', 'Réplique de ' || j.jure)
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
  serveur = await demarrer(3932, { NUXT_SECRET_DEBIT: 'secret-debit-de-test-' + randomBytes(16).toString('hex') })
  sql('update public.reglage set mode_acces = \'ouvert\'')
  ;[bossJuge, bossJoueur, c1, c2] = [await membre(), await membre(), await membre(), await membre()]
  juge = await campagne(bossJuge, 'juge', [c1, c2], true)
  joueur = await campagne(bossJoueur, 'joueur', [c1, c2])
})

afterAll(async () => {
  serveur?.arreter()
  if (ids.length) sql(`delete from public.campagne where boss_id in (${ids.map((i) => `'${i}'`).join(', ')})`)
  await nettoyer()
})

const decider = (slug: string, corps: unknown, cookie: string, type = 'application/json') => envoyer('POST', `/api/boss/${slug}/decisions`, cookie, corps, type)
const classement = async (cookie: string, slug: string) => (JSON.parse((await lire(`/api/boss/${slug}`, cookie)).texte) as { classement: LigneClassement[] }).classement

describe('POST /api/boss/[slug]/decisions', () => {
  it('Boss juge sans verrouillage : classement vide, décision refusée (409)', async () => {
    expect(await classement(bossJuge.cookie, juge.slug)).toEqual([])
    const r = await decider(juge.slug, { participation: juge.participations[1], type: 'departage', justification: 'Plus clair.' }, bossJuge.cookie)
    expect(r).toEqual({ statut: 409, json: expect.objectContaining({ message: 'Verrouille tes votes avant de décider.' }) })
    expect(ligne('select count(*) from public.decision')).toBe('0')
  })

  it('votes verrouillés : égalité, rang partagé, aucun secret du jury dans la page', async () => {
    sql(`insert into public.vote_boss (participation_id, note, verrouille_le) select id, 6, now() from public.participation where campagne_id = '${juge.id}'`)
    const lus = await classement(bossJuge.cookie, juge.slug)
    expect(lus).toHaveLength(2)
    expect(lus.map((l) => l.rang)).toEqual([1, 1])
    expect(lus.every((l) => l.statut === 'classe' && l.a_departager && typeof l.score === 'number')).toBe(true)
    expect(lus.find((l) => l.participation_id === juge.participations[0])!.manipulation).toBe(true)
    const page = (await lire(`/boss/${juge.slug}`, bossJuge.cookie)).texte
    expect(page).toContain('Classement')
    for (const secret of ['PREUVE', 'JUSTIFICATION', 'POINT-FORT', 'PISTE']) expect(page).not.toContain(secret)
  })

  it('refus : 400, 404, 415, 409', async () => {
    const [p1, p2] = juge.participations
    for (const corps of [{}, { participation: p2 }, { participation: p2, type: 'departage' }, { participation: p2, type: 3, justification: 'x' }, [], 'null']) {
      expect((await decider(juge.slug, corps, bossJuge.cookie)).statut, JSON.stringify(corps)).toBe(400)
    }
    expect((await decider(juge.slug, 'type=departage', bossJuge.cookie, 'application/x-www-form-urlencoded')).statut).toBe(415)
    for (const participation of ['pas-un-uuid', crypto.randomUUID(), joueur.participations[0]]) {
      expect((await decider(juge.slug, { participation, type: 'departage', justification: 'x' }, bossJuge.cookie)).statut, participation).toBe(404)
    }
    expect((await decider(juge.slug, { participation: p2, type: 'departage', justification: '   ' }, bossJuge.cookie)).statut).toBe(409)
    expect((await decider(juge.slug, { participation: p2, type: 'disqualification', justification: 'Raison' }, bossJuge.cookie)).statut).toBe(409)
    expect((await decider(juge.slug, { participation: p1, type: 'autre', justification: 'Raison' }, bossJuge.cookie)).statut).toBe(409)
    expect(ligne('select count(*) from public.decision')).toBe('0')
  })

  it('départage : le candidat qui le porte passe devant ; plus d\'égalité, nouveau départage refusé', async () => {
    const [p1, p2] = juge.participations
    expect(await decider(juge.slug, { participation: p2, type: 'departage', justification: ' Plus lisible. ' }, bossJuge.cookie))
      .toEqual({ statut: 200, json: { type: 'departage', justification: 'Plus lisible.' } })
    const lus = await classement(bossJuge.cookie, juge.slug)
    expect(lus.find((l) => l.participation_id === p2)).toMatchObject({ rang: 1, departage: true, decisions: [{ type: 'departage', justification: 'Plus lisible.' }] })
    expect(lus.find((l) => l.participation_id === p1)).toMatchObject({ rang: 2, a_departager: false })
    expect((await decider(juge.slug, { participation: p2, type: 'departage', justification: 'Encore' }, bossJuge.cookie)).statut).toBe(409)
    expect((await decider(juge.slug, { participation: p1, type: 'departage', justification: 'Encore' }, bossJuge.cookie)).statut).toBe(409)
    expect((await lire(`/boss/${juge.slug}`, bossJuge.cookie)).texte).toContain('Plus lisible.')
  })

  it('disqualification (manipulation relevée par Sudo) : déduite du classement', async () => {
    const [p1, p2] = juge.participations
    expect(await decider(juge.slug, { participation: p1, type: 'disqualification', justification: 'Phrase adressée au jury.' }, bossJuge.cookie))
      .toEqual({ statut: 200, json: { type: 'disqualification', justification: 'Phrase adressée au jury.' } })
    const lus = await classement(bossJuge.cookie, juge.slug)
    expect(lus.find((l) => l.participation_id === p1)).toMatchObject({ statut: 'disqualifie', rang: null })
    expect(lus.find((l) => l.participation_id === p2)).toMatchObject({ statut: 'classe', rang: 1, podium: false })
    expect((await lire(`/boss/${juge.slug}`, bossJuge.cookie)).texte).toContain('Phrase adressée au jury.')
  })

  it('Boss joueur : lit le classement, ne décide rien (409) ; candidat, autre Boss, visiteur : 404', async () => {
    const lus = await classement(bossJoueur.cookie, joueur.slug)
    expect(lus).toHaveLength(2)
    expect(lus.map((l) => l.rang)).toEqual([1, 1])
    expect(lus.every((l) => l.manipulation === null)).toBe(true)
    const r = await decider(joueur.slug, { participation: joueur.participations[0], type: 'departage', justification: 'Raison' }, bossJoueur.cookie)
    expect(r).toEqual({ statut: 409, json: expect.objectContaining({ message: 'Seul le Boss juge décide.' }) })
    for (const cookie of [c1.cookie, bossJoueur.cookie, '']) {
      expect((await decider(juge.slug, { participation: juge.participations[0], type: 'departage', justification: 'Raison' }, cookie)).statut).toBe(404)
    }
  })
})
