// Relecture des répliques (story 5.3) contre la pile locale et le serveur construit : en prête, le Boss joueur et le Boss juge
// verrouillé lisent les répliques des agents (sans notes, verdicts ni preuves), les masquent et les démasquent ; seul l'état masqué
// change. Autre étape, Boss juge non verrouillé : 409. Candidat, visiteur : 404. La page suit.
import { randomBytes } from 'node:crypto'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import type { DepotBoss } from '../../shared/utils/campagne'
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

// Campagne en délibération, un inscrit et son dépôt dont les quatre audits sont terminés (preuves et justifications secrètes).
async function campagne(boss: Awaited<ReturnType<typeof membre>>, role: 'juge' | 'joueur', candidat: Awaited<ReturnType<typeof membre>>) {
  const r = await envoyer('POST', '/api/boss', boss.cookie, {
    titre: 'Réplique ' + randomBytes(3).toString('hex'), theme: 'Un minuteur', brief: 'Écris un minuteur.', langages: ['Go'],
    visibilite: 'publique', role_boss: role, max_participants: 5,
    ouverture_inscriptions: new Date(Date.now() - 60_000).toISOString(),
    cloture_depot: new Date(Date.now() + 10 * jour).toISOString(),
    date_resultats: new Date(Date.now() + 20 * jour).toISOString(),
  })
  expect(r.statut).toBe(200)
  const slug = r.json.slug as string
  expect((await envoyer('POST', `/api/boss/${slug}/ouverture`, boss.cookie)).statut).toBe(200)
  const id = ligne(`select id from public.campagne where slug = '${slug}'`)
  const participation = ligne(`insert into public.participation (campagne_id, compte_id, connaissance_envoi_le) values ('${id}', '${candidat.u.id}', now()) returning id`)
  const depot = ligne(`insert into public.depot (participation_id, chemin_stockage, sha256, nb_fichiers, nb_tokens_estime, note_outillage, presentation, droit_declare_le)
    values ('${participation}', '${id}/${participation}/${crypto.randomUUID()}.zip', repeat('a', 64), 1, 100, 6, 'Présentation', now()) returning id`)
  sql(`insert into public.audit (depot_id, jure, statut, resultat)
    select '${depot}', j.jure, 'termine', jsonb_build_object(
      'criteres', (select jsonb_agg(jsonb_build_object('cle', cle, 'note', poids / 5, 'justification', 'JUSTIFICATION-SECRETE',
        'preuves', '[{"fichier": "main.go", "ligne": 1, "constat": "PREUVE-SECRETE"}]'::jsonb)) from public.critere where jure = j.jure and not calcule),
      'points_forts', '["POINT-FORT-SECRET"]'::jsonb, 'a_ameliorer', '["PISTE-SECRETE"]'::jsonb,
      'manipulation_detectee', '{"detectee": false, "preuves": []}'::jsonb,
      'verdict', 'convaincu', 'replique', '<i>Réplique</i> de ' || j.jure)
    from (select distinct jure from public.critere) j`)
  sql(`update public.campagne set statut = 'deliberation' where id = '${id}'`)
  const audit = ligne(`select id from public.audit where depot_id = '${depot}' and jure = 'sudo'`)
  return { slug, id, participation, depot, audit }
}

let bossJuge: Awaited<ReturnType<typeof membre>>
let bossJoueur: Awaited<ReturnType<typeof membre>>
let candidat: Awaited<ReturnType<typeof membre>>
let juge: Awaited<ReturnType<typeof campagne>>
let joueur: Awaited<ReturnType<typeof campagne>>

beforeAll(async () => {
  serveur = await demarrer(3931, { NUXT_SECRET_DEBIT: 'secret-debit-de-test-' + randomBytes(16).toString('hex') })
  sql('update public.reglage set mode_acces = \'ouvert\'')
  ;[bossJuge, bossJoueur, candidat] = [await membre(), await membre(), await membre()]
  juge = await campagne(bossJuge, 'juge', candidat)
  joueur = await campagne(bossJoueur, 'joueur', candidat)
})

afterAll(async () => {
  serveur?.arreter()
  if (ids.length) sql(`delete from public.campagne where boss_id in (${ids.map((i) => `'${i}'`).join(', ')})`)
  await nettoyer()
})

const regler = (audit: string, corps: unknown, cookie: string, slug: string) => envoyer('POST', `/api/boss/${slug}/repliques/${audit}`, cookie, corps)
const depots = async (cookie: string, slug: string) => (JSON.parse((await lire(`/api/boss/${slug}`, cookie)).texte) as { depots: DepotBoss[] }).depots

describe('POST /api/boss/[slug]/repliques/[audit]', () => {
  it('délibération : 409 et aucune réplique lisible', async () => {
    const r = await regler(joueur.audit, { masquee: true }, bossJoueur.cookie, joueur.slug)
    expect(r).toEqual({ statut: 409, json: expect.objectContaining({ message: 'Les répliques se relisent une fois la délibération terminée.' }) })
    expect((await depots(bossJoueur.cookie, joueur.slug))[0]!.repliques).toBeNull()
  })

  it('prête, Boss joueur : lit les quatre répliques sans note, masque, démasque ; la page suit', async () => {
    sql(`update public.campagne set statut = 'prete' where id = '${joueur.id}'`)
    const avant = ligne(`select md5(string_agg(resultat::text, '' order by id)) from public.audit where depot_id = '${joueur.depot}'`)
    const lus = await depots(bossJoueur.cookie, joueur.slug)
    expect(lus[0]!.repliques).toHaveLength(4)
    expect(lus[0]).toMatchObject({ jury: null, note_boss: null, note_jury: null })
    expect(JSON.stringify(lus)).not.toMatch(/PREUVE|JUSTIFICATION|POINT-FORT|PISTE|verdict|convaincu/)
    expect(await regler(joueur.audit, { masquee: true }, bossJoueur.cookie, joueur.slug)).toEqual({ statut: 200, json: { masquee: true } })
    expect((await depots(bossJoueur.cookie, joueur.slug))[0]!.repliques!.find((x) => x.audit === joueur.audit)!.masquee).toBe(true)
    expect(ligne(`select replique_masquee from public.audit where id = '${joueur.audit}'`)).toBe('t')
    const page = (await lire(`/boss/${joueur.slug}`, bossJoueur.cookie)).texte
    expect(page).toContain('&lt;i&gt;Réplique&lt;/i&gt; de sudo')
    expect(page).toContain('Démasquer')
    expect(page).toContain('Masquer')
    expect(await regler(joueur.audit, { masquee: false }, bossJoueur.cookie, joueur.slug)).toEqual({ statut: 200, json: { masquee: false } })
    expect(ligne(`select md5(string_agg(resultat::text, '' order by id)) from public.audit where depot_id = '${joueur.depot}'`)).toBe(avant)
  })

  it('corps et forme refusés : 400, 404, 415', async () => {
    for (const corps of [{}, { masquee: 'true' }, { masquee: null }, [], 'null']) {
      expect((await regler(joueur.audit, corps, bossJoueur.cookie, joueur.slug)).statut, JSON.stringify(corps)).toBe(400)
    }
    expect((await envoyer('POST', `/api/boss/${joueur.slug}/repliques/${joueur.audit}`, bossJoueur.cookie, 'masquee=1', 'application/x-www-form-urlencoded')).statut).toBe(415)
    for (const audit of ['pas-un-uuid', '%00', crypto.randomUUID(), juge.audit]) {
      expect((await regler(audit, { masquee: true }, bossJoueur.cookie, joueur.slug)).statut, audit).toBe(404)
    }
  })

  it('404 : candidat, autre Boss, visiteur', async () => {
    for (const cookie of [candidat.cookie, bossJuge.cookie, '']) expect((await regler(joueur.audit, { masquee: true }, cookie, joueur.slug)).statut).toBe(404)
    expect(ligne(`select replique_masquee from public.audit where id = '${joueur.audit}'`)).toBe('f')
  })

  it('Boss juge : 409 tant que ses votes ne sont pas verrouillés, puis il masque', async () => {
    sql(`update public.campagne set statut = 'prete' where id = '${juge.id}'`)
    const refus = await regler(juge.audit, { masquee: true }, bossJuge.cookie, juge.slug)
    expect(refus).toEqual({ statut: 409, json: expect.objectContaining({ message: 'Verrouille tes votes avant de relire les répliques.' }) })
    expect((await depots(bossJuge.cookie, juge.slug))[0]!.repliques).toBeNull()
    sql(`insert into public.vote_boss (participation_id, note, verrouille_le) values ('${juge.participation}', 6, now())`)
    expect((await depots(bossJuge.cookie, juge.slug))[0]!.repliques).toHaveLength(4)
    expect(await regler(juge.audit, { masquee: true }, bossJuge.cookie, juge.slug)).toEqual({ statut: 200, json: { masquee: true } })
    const page = (await lire(`/boss/${juge.slug}`, bossJuge.cookie)).texte
    expect(page).toContain('Démasquer')
    expect(page).toContain('masquée')
    for (const secret of ['PREUVE', 'JUSTIFICATION', 'POINT-FORT', 'PISTE']) expect(page).not.toContain(secret)
  })
})
