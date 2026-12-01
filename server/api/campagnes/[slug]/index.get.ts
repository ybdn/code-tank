import { serverSupabaseClient } from '#supabase/server'

// Page publique d'une campagne : la vue campagne_phase lue avec la session si elle existe (le Boss voit sa campagne sur
// invitation, un inscrit aussi), sinon en anonyme. Le reste (404, critères, état de l'appelant) : pageCampagne ; `?exclus=1`
// (page de dépôt) y ajoute la liste des fichiers exclus du dépôt.
export default defineEventHandler(async (event) => {
  const slug = slugDeLaRoute(event)
  const client = await serverSupabaseClient(event)
  const { data: { user } } = await client.auth.getUser()
  const colonnes = 'id, slug, titre, theme, brief, langages, visibilite, role_boss, max_participants, places_restantes, ouverture_inscriptions, cloture_depot, date_resultats, statut, phase, boss_pseudo'
  const page = pageCampagne(event, client, user?.id, user
    ? client.from('campagne_phase').select(colonnes).eq('slug', slug).maybeSingle().then(({ data, error }) => {
        if (error) erreurCampagne(error, 'Lecture d\'une campagne publique :', 'La campagne ne peut pas être lue pour le moment.')
        return data as CampagnePublique & { id: string } | null
      })
    : lirePublic<(CampagnePublique & { id: string })[]>(event, `campagne_phase?select=${colonnes.replaceAll(' ', '')}&slug=eq.${slug}`).then((l) => l[0] ?? null), getQuery(event).exclus === '1')
  // Campagne bloquée (story 7.4) : la vue ne la montre plus, mais le Boss et les inscrits lisent le motif (lire_blocage revérifie) sur la
  // fiche. Pour tout autre appelant, et pour la page de dépôt (`exclus`), rien n'est rendu et le 404 reste.
  if (!user || getQuery(event).exclus === '1') return page
  return page.catch(async (e) => {
    if (e?.statusCode !== 404) throw e
    const { data, error } = await client.rpc('lire_blocage', { p_slug: slug }).maybeSingle()
    if (error) erreurCampagne(error, 'Lecture du blocage d\'une campagne :', 'La campagne ne peut pas être lue pour le moment.')
    if (!data) throw e
    return { bloquee: data }
  })
})
