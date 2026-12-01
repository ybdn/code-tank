import { serverSupabaseClient } from '#supabase/server'

// Classement public d'une campagne publiée (story 5.5, SPECS § 7) : pseudos, scores, notes par critère, rang, décisions et leurs
// justifications, jamais la manipulation ni le vote du Boss. La vue classement tient la visibilité : tous (visiteur compris) pour une
// campagne publique, le Boss et les inscrits seuls pour une campagne sur invitation ; sinon, une liste vide.
const COLONNES = 'participation_id,pseudo,statut,score_agents,score,rang,podium,decisions,notes'
const ORDRE = 'rang.asc.nullslast,pseudo.asc'
export default defineEventHandler(async (event) => {
  const slug = slugDeLaRoute(event)
  const client = await serverSupabaseClient(event)
  const { data: { user } } = await client.auth.getUser()
  if (!user) return lirePublic<LigneClassementPublique[]>(event, `classement?select=${COLONNES}&slug=eq.${slug}&order=${ORDRE}`)
  const { data, error } = await client.from('classement').select(COLONNES).eq('slug', slug).order('rang', { ascending: true, nullsFirst: false }).order('pseudo')
  if (error) erreurCampagne(error, 'Lecture du classement :', 'Le classement ne peut pas être lu pour le moment.')
  return (data ?? []) as unknown as LigneClassementPublique[]
})
