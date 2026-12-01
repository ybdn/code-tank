import { serverSupabaseClient } from '#supabase/server'

// Comptes pour la page « Utilisateurs » (story 7.2) par lister_comptes, avec le JWT de l'admin : la fonction revérifie est_admin().
export default defineEventHandler(async (event) => {
  const { etat, q } = getQuery(event)
  const { data, error } = await (await serverSupabaseClient(event)).rpc('lister_comptes', {
    p_etat: typeof etat === 'string' && etat ? etat : undefined,
    p_recherche: typeof q === 'string' ? q.slice(0, 100) : undefined,
  })
  if (error) erreurCampagne(error, 'Liste des comptes :', 'Les comptes ne peuvent pas être lus pour le moment.')
  return data
})
