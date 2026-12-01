import { serverSupabaseClient } from '#supabase/server'

// Campagnes pour la page « Campagnes » (story 7.4) par lister_campagnes, avec le JWT de l'admin : la fonction revérifie est_admin()
// et ne rend ni code, ni audit, ni rapport (AD-3).
export default defineEventHandler(async (event) => {
  const { q } = getQuery(event)
  const { data, error } = await (await serverSupabaseClient(event)).rpc('lister_campagnes', { p_recherche: typeof q === 'string' ? q.slice(0, 100) : undefined })
  if (error) {
    console.error('Liste des campagnes :', error.code)
    throw createError({ statusCode: 500, message: 'Les campagnes ne peuvent pas être lues pour le moment.' })
  }
  return data
})
