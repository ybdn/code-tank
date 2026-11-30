// Votes du Boss juge (story 5.2) contre la pile locale et le serveur construit : il note chaque dépôt sur 10 sans voir les notes
// des agents, puis verrouille ses votes une fois la délibération terminée et lit alors notes, verdicts et répliques du jury,
// jamais les preuves, points forts ni pistes. Boss joueur, candidat, autre compte, visiteur : refusés. La page suit.
import { randomBytes } from 'node:crypto'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import type { DepotBoss } from '../../shared/utils/campagne'
import { connexion, demarrer, nettoyer, sql, utilisateur } from './aide'

const jour = 86_400_000
let serveur: Awaited<ReturnType<typeof demarrer>>
const ids: string[] = []
const ligne = (requete: string) => sql(requete).toString().split('\n')[2]!.trim()
const sansDeclencheur = (requete: string) => sql(`alter table public.campagne disable trigger campagne_transition; ${requete}; alter table public.campagne enable trigger campagne_transition`)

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

// Campagne en délibération, deux inscrits et leurs dépôts ; les quatre audits de chaque dépôt sont terminés (note = poids / 5,
// avec preuves, justification, points forts et pistes, que le Boss ne doit jamais lire), sauf pitch du second, en échec.
async function campagne(boss: Awaited<ReturnType<typeof membre>>, role: 'juge' | 'joueur', candidats: Awaited<ReturnType<typeof membre>>[]) {
  const r = await envoyer('POST', '/api/boss', boss.cookie, {
    titre: 'Vote ' + randomBytes(3).toString('hex'), theme: 'Un minuteur', brief: 'Écris un minuteur.', langages: ['Go'],
    visibilite: 'publique', role_boss: role, max_participants: 5,
    ouverture_inscriptions: new Date(Date.now() - 60_000).toISOString(),
    cloture_depot: new Date(Date.now() + 10 * jour).toISOString(),
    date_resultats: new Date(Date.now() + 20 * jour).toISOString(),
  })
  expect(r.statut).toBe(200)
  const slug = r.json.slug as string
  expect((await envoyer('POST', `/api/boss/${slug}/ouverture`, boss.cookie)).statut).toBe(200)
  const id = ligne(`select id from public.campagne where slug = '${slug}'`)
  const participations = candidats.map((c, n) => {
    const participation = ligne(`insert into public.participation (campagne_id, compte_id, connaissance_envoi_le) values ('${id}', '${c.u.id}', now()) returning id`)
    const depot = ligne(`insert into public.depot (participation_id, chemin_stockage, sha256, nb_fichiers, nb_tokens_estime, note_outillage, presentation, droit_declare_le)
      values ('${participation}', '${id}/${participation}/${crypto.randomUUID()}.zip', repeat('a', 64), 1, 100, 6, 'Présentation', now()) returning id`)
    sql(`insert into public.audit (depot_id, jure, statut, resultat)
      select '${depot}', j.jure, case when ${n} = 1 and j.jure = 'pitch' then 'echec' else 'termine' end,
        case when not (${n} = 1 and j.jure = 'pitch') then jsonb_build_object(
          'criteres', (select jsonb_agg(jsonb_build_object('cle', cle, 'note', poids / 5, 'justification', 'JUSTIFICATION-SECRETE',
            'preuves', '[{"fichier": "main.go", "ligne": 1, "constat": "PREUVE-SECRETE"}]'::jsonb)) from public.critere where jure = j.jure and not calcule),
          'points_forts', '["POINT-FORT-SECRET"]'::jsonb, 'a_ameliorer', '["PISTE-SECRETE"]'::jsonb,
          'manipulation_detectee', '{"detectee": false, "preuves": []}'::jsonb,
          'verdict', 'convaincu', 'replique', '<i>Réplique</i> de ' || j.jure) end
      from (select distinct jure from public.critere) j`)
    return { participation, depot }
  })
  sql(`update public.campagne set statut = 'deliberation' where id = '${id}'`)
  return { slug, id, participations }
}

let bossJuge: Awaited<ReturnType<typeof membre>>
let bossJoueur: Awaited<ReturnType<typeof membre>>
let candidat: Awaited<ReturnType<typeof membre>>
let second: Awaited<ReturnType<typeof membre>>
let autre: Awaited<ReturnType<typeof membre>>
let juge: Awaited<ReturnType<typeof campagne>>
let joueur: Awaited<ReturnType<typeof campagne>>

beforeAll(async () => {
  serveur = await demarrer(3930, { NUXT_SECRET_DEBIT: 'secret-debit-de-test-' + randomBytes(16).toString('hex') })
  sql('update public.reglage set mode_acces = \'ouvert\'')
  ;[bossJuge, bossJoueur, candidat, second, autre] = [await membre(), await membre(), await membre(), await membre(), await membre()]
  juge = await campagne(bossJuge, 'juge', [candidat, second])
  joueur = await campagne(bossJoueur, 'joueur', [candidat])
})

afterAll(async () => {
  serveur?.arreter()
  if (ids.length) sql(`delete from public.campagne where boss_id in (${ids.map((i) => `'${i}'`).join(', ')})`)
  await nettoyer()
})

const voter = (participation: string, corps: unknown, cookie = bossJuge.cookie, slug = juge.slug) =>
  envoyer('PUT', `/api/boss/${slug}/votes/${participation}`, cookie, corps)
const verrouiller = (cookie = bossJuge.cookie, slug = juge.slug) => envoyer('POST', `/api/boss/${slug}/votes/verrouillage`, cookie)
const depots = async (cookie = bossJuge.cookie, slug = juge.slug) =>
  (JSON.parse((await lire(`/api/boss/${slug}`, cookie)).texte) as { depots: DepotBoss[] }).depots

describe('PUT /api/boss/[slug]/votes/[participation]', () => {
  it('Boss juge : vote créé puis remplacé, commentaire sans espaces de bord ; aucun résultat du jury avant le verrouillage', async () => {
    const [p1] = juge.participations
    expect(await voter(p1!.participation, { note: 7, commentaire: '  Bien vu.  ' })).toEqual({ statut: 200, json: { note: 7, commentaire: 'Bien vu.' } })
    expect(await voter(p1!.participation, { note: 9 })).toEqual({ statut: 200, json: { note: 9, commentaire: null } })
    const lus = await depots()
    expect(lus.find((d) => d.participation_id === p1!.participation)).toMatchObject({ note_boss: 9, commentaire_boss: null, note_jury: true, votes_verrouilles: false, jury: null })
    const texte = JSON.stringify(lus)
    for (const secret of ['Réplique', 'convaincu', 'PREUVE', 'JUSTIFICATION', 'POINT-FORT', 'PISTE']) expect(texte).not.toContain(secret)
    expect(ligne(`select count(*) from public.vote_boss where participation_id = '${p1!.participation}'`)).toBe('1')
  })

  it('corps refusés : 400 (note non entière, commentaire non texte), 409 (hors bornes, trop long), 415 (pas du JSON)', async () => {
    const p = juge.participations[0]!.participation
    for (const corps of [{}, { note: '7' }, { note: 7.5 }, { note: null }, { note: 7, commentaire: 3 }, [], 'null']) {
      expect((await voter(p, corps)).statut, JSON.stringify(corps)).toBe(400)
    }
    for (const note of [11, -1, 2 ** 40]) {
      const r = await voter(p, { note })
      expect(r.statut, String(note)).toBe(409)
      expect(r.json.message).toBe('Note refusée : un entier de 0 à 10.')
    }
    expect((await voter(p, { note: 5, commentaire: 'a'.repeat(1001) })).json.message).toBe('Commentaire trop long : 1 000 caractères au plus.')
    expect((await envoyer('PUT', `/api/boss/${juge.slug}/votes/${p}`, bossJuge.cookie, 'note=5', 'application/x-www-form-urlencoded')).statut).toBe(415)
    expect(ligne(`select note from public.vote_boss where participation_id = '${p}'`)).toBe('9')
  })

  it('404 : Boss joueur hors de sa campagne, candidat, autre compte, visiteur, participation d\'une autre campagne, inconnue ou invalide', async () => {
    const p = juge.participations[0]!.participation
    const refus: [string, string, string][] = [
      [juge.slug, p, candidat.cookie], [juge.slug, p, autre.cookie], [juge.slug, p, ''], [juge.slug, p, bossJoueur.cookie],
      [juge.slug, joueur.participations[0]!.participation, bossJuge.cookie], [juge.slug, crypto.randomUUID(), bossJuge.cookie],
      [juge.slug, 'pas-un-uuid', bossJuge.cookie], [juge.slug, '%00', bossJuge.cookie],
    ]
    for (const [slug, participation, cookie] of refus) expect((await voter(participation, { note: 1 }, cookie, slug)).statut, `${participation} ${cookie.slice(0, 8)}`).toBe(404)
    expect(ligne(`select note from public.vote_boss where participation_id = '${p}'`)).toBe('9')
  })

  it('Boss joueur : 409 sur sa campagne (seul le Boss juge vote), et ni vote ni jury dans sa lecture', async () => {
    const r = await voter(joueur.participations[0]!.participation, { note: 5 }, bossJoueur.cookie, joueur.slug)
    expect(r).toEqual({ statut: 409, json: expect.objectContaining({ message: 'Seul le Boss juge vote.' }) })
    expect((await verrouiller(bossJoueur.cookie, joueur.slug)).json.message).toBe('Seul le Boss juge vote.')
    expect(await depots(bossJoueur.cookie, joueur.slug)).toEqual([expect.objectContaining({ note_jury: null, note_boss: null, votes_verrouilles: null, jury: null })])
  })
})

describe('POST /api/boss/[slug]/votes/verrouillage', () => {
  it('en délibération : 409 ; Boss joueur, candidat, visiteur : 404 ou 409', async () => {
    expect((await verrouiller()).json.message).toBe('Les votes se verrouillent une fois la délibération terminée.')
    expect((await verrouiller(candidat.cookie)).statut).toBe(404)
    expect((await verrouiller('')).statut).toBe(404)
    expect((await envoyer('POST', `/api/boss/${juge.slug}/votes/verrouillage`, bossJuge.cookie, 'x', 'text/plain')).statut).toBe(415)
  })

  it('prête : vote manquant refusé, puis verrouillé ; ensuite plus de vote, et le jury se lit sans preuves, points forts ni pistes', async () => {
    sql(`update public.campagne set statut = 'prete' where id = '${juge.id}'`)
    const [p1, p2] = juge.participations
    // Le second dépôt n'a pas de score (un audit en échec) : son vote n'est pas exigé. Le premier est voté : rien ne manque.
    sql(`delete from public.vote_boss where participation_id = '${p1!.participation}'`)
    const refus = await verrouiller()
    expect(refus).toEqual({ statut: 409, json: expect.objectContaining({ message: 'Il manque un vote : note chaque dépôt noté par le jury avant de verrouiller.' }) })
    expect((await voter(p1!.participation, { note: 8, commentaire: 'Solide.' })).statut).toBe(200)
    const r = await verrouiller()
    expect(r.statut).toBe(200)
    expect(Date.parse(r.json.verrouille_le as string)).toBeLessThanOrEqual(Date.now())
    expect((await voter(p1!.participation, { note: 2 })).json.message).toBe('Tes votes sont verrouillés : ils ne changent plus.')
    expect((await voter(p2!.participation, { note: 2 })).statut).toBe(409)
    expect((await verrouiller()).json.message).toBe('Tes votes sont déjà verrouillés.')

    const lus = await depots()
    const d1 = lus.find((d) => d.participation_id === p1!.participation)!
    expect(d1).toMatchObject({ note_boss: 8, commentaire_boss: 'Solide.', votes_verrouilles: true })
    expect(d1.jury!.map((a) => a.jure)).toEqual(['lint', 'pitch', 'refacto', 'sudo'])
    expect(d1.jury![0]).toEqual({ jure: 'lint', verdict: 'convaincu', replique: '<i>Réplique</i> de lint', notes: [
      { cle: 'tests', libelle: 'Tests', note: 3 },
      { cle: 'outillage_doc', libelle: 'Outillage et doc : README, lint, CI, instructions de lancement', note: 6 },
    ] })
    const d2 = lus.find((d) => d.participation_id === p2!.participation)!
    expect(d2).toMatchObject({ note_jury: false, note_boss: null, votes_verrouilles: true })
    expect(d2.jury!.map((a) => a.jure)).toEqual(['lint', 'refacto', 'sudo'])
    const texte = JSON.stringify(lus)
    for (const secret of ['PREUVE', 'JUSTIFICATION', 'POINT-FORT', 'PISTE', 'manipulation_detectee', 'points_forts', 'a_ameliorer']) expect(texte).not.toContain(secret)
  })
})

describe('page du Boss', () => {
  it('Boss juge verrouillé : son vote, les notes, verdicts et répliques échappées ; ni formulaire ni bouton de verrouillage', async () => {
    const page = (await lire(`/boss/${juge.slug}`, bossJuge.cookie)).texte
    expect(page).toContain('8/10')
    expect(page).toContain('Solide.')
    expect(page).toContain('Le jury')
    expect(page).toContain('&lt;i&gt;Réplique&lt;/i&gt; de lint')
    expect(page).not.toContain('<i>Réplique</i>')
    expect(page).toMatch(/Outillage et doc : README, lint, CI, instructions de lancement(&nbsp;|\u00a0): 6\/10/)
    expect(page).toContain('ce dépôt n&#39;a pas de score')
    // Ordre de l'accueil : Sudo, Refacto, Lint, Pitch (la base les rend par ordre alphabétique).
    const ordre = ['Sudo', 'Refacto', 'Lint', 'Pitch'].map((nom) => page.indexOf(`<strong>${nom}</strong>`))
    expect(ordre.every((i) => i > 0)).toBe(true)
    expect([...ordre].sort((a, b) => a - b)).toEqual(ordre)
    expect(page).not.toContain('Enregistrer mon vote')
    expect(page).not.toContain('Verrouiller mes votes')
    for (const secret of ['PREUVE', 'JUSTIFICATION', 'POINT-FORT', 'PISTE']) expect(page).not.toContain(secret)
  })

  it('Boss juge avant le verrouillage : formulaire de vote et bouton de verrouillage, aucun résultat du jury', async () => {
    try {
      sql(`update public.vote_boss set verrouille_le = null where participation_id in ('${juge.participations.map((p) => p.participation).join('\', \'')}')`)
      const page = (await lire(`/boss/${juge.slug}`, bossJuge.cookie)).texte
      expect(page).toContain('Enregistrer mon vote')
      expect(page).toContain('Verrouiller mes votes')
      expect(page).not.toContain('Réplique')
      expect(page).not.toContain('Le jury</h4>')
      expect(page).toMatch(/1(&nbsp;|\u00a0)000 caractères au plus\./)
      expect(page).not.toContain('maxlength')
      // Aucun dépôt noté ni aucun vote : la page dit qu'un vote au moins est exigé, comme verrouiller_votes.
      const participations = juge.participations.map((p) => `'${p.participation}'`).join(', ')
      const depotsJuge = juge.participations.map((p) => `'${p.depot}'`).join(', ')
      sql(`update public.audit set statut = 'echec' where depot_id in (${depotsJuge}) and jure = 'sudo'; delete from public.vote_boss where participation_id in (${participations})`)
      const sansNote = (await lire(`/boss/${juge.slug}`, bossJuge.cookie)).texte
      expect(sansNote).toContain('il en faut au moins un pour verrouiller')
      expect(sansNote).toContain('un vote au moins est exigé pour verrouiller')
      expect(sansNote).not.toContain('ton vote n&#39;est pas exigé')
      expect((await verrouiller()).json.message).toBe('Aucun vote à verrouiller.')
      sql(`update public.audit set statut = 'termine' where depot_id in (${depotsJuge}) and jure = 'sudo';
        insert into public.vote_boss (participation_id, note, commentaire) values ('${juge.participations[0]!.participation}', 8, 'Solide.')`)
      // Délibération : le formulaire reste, pas le verrouillage.
      sansDeclencheur(`update public.campagne set statut = 'deliberation' where id = '${juge.id}'`)
      const enCours = (await lire(`/boss/${juge.slug}`, bossJuge.cookie)).texte
      expect(enCours).toContain('Enregistrer mon vote')
      expect(enCours).not.toContain('Verrouiller mes votes')
    } finally {
      sql(`update public.campagne set statut = 'prete' where id = '${juge.id}'`)
      sql(`update public.vote_boss set verrouille_le = now() where participation_id in ('${juge.participations.map((p) => p.participation).join('\', \'')}')`)
    }
  })

  it('Boss joueur : ni formulaire, ni verrouillage, ni jury', async () => {
    const page = (await lire(`/boss/${joueur.slug}`, bossJoueur.cookie)).texte
    expect(page).not.toContain('Enregistrer mon vote')
    expect(page).not.toContain('Verrouiller mes votes')
    expect(page).not.toContain('Réplique')
  })
})
