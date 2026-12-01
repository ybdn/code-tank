import { serverSupabaseClient } from '#supabase/server'

// Signalements pour la page « Signalements » (story 7.1) par lister_signalements, avec le JWT de l'admin : la fonction revérifie
// est_admin() et ne rend ni code, ni audit, ni rapport (AD-3).
export default defineEventHandler(async (event) => {
  const { data, error } = await (await serverSupabaseClient(event)).rpc('lister_signalements')
  if (error) {
    console.error('Liste des signalements :', error.code)
    throw createError({ statusCode: 500, message: 'Les signalements ne peuvent pas être lus pour le moment.' })
  }
  return data
})
