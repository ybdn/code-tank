import { serverSupabaseClient } from '#supabase/server'

// Comptes pour la page « Utilisateurs » (story 7.2) par lister_comptes, avec le JWT de l'admin : la fonction revérifie est_admin().
export default defineEventHandler(async (event) => {
  const { etat, q } = getQuery(event)
  const { data, error } = await (await serverSupabaseClient(event)).rpc('lister_comptes', {
    p_etat: typeof etat === 'string' && etat ? etat : undefined,
    p_recherche: typeof q === 'string' ? q.slice(0, 100) : undefined,
  })
  if (error) {
    // P0001 : règle métier, message fixe écrit par la fonction, jamais une valeur reçue.
    if (error.code === 'P0001') throw createError({ statusCode: 409, message: error.message })
    console.error('Liste des comptes :', error.code)
    throw createError({ statusCode: 500, message: 'Les comptes ne peuvent pas être lus pour le moment.' })
  }
  return data
})
