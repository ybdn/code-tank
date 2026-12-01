import { serverSupabaseClient } from '#supabase/server'

// Bloque ou débloque une campagne (story 7.4) par bloquer_campagne ou debloquer_campagne, avec le JWT de l'admin : la fonction
// revérifie est_admin(), l'état de la campagne et le motif, écrit la modération et rend l'adresse du Boss et le titre ; le site lui écrit
// ensuite (motif, recours). Corps { campagne: uuid, motif, action: 'bloquer' | 'debloquer' }. La configuration d'envoi est vérifiée avant : manquante, rien ne change.
export default defineEventHandler(async (event) => {
  exigerJson(event)
  const corps = await readBody(event).catch(() => null)
  const campagne: unknown = corps?.campagne
  if (typeof campagne !== 'string' || !UUID.test(campagne)) throw createError({ statusCode: 400, message: 'Choisis une campagne.' })
  const bloquer = corps?.action === 'bloquer'
  if (!bloquer && corps?.action !== 'debloquer') throw createError({ statusCode: 400, message: 'Choisis une action.' })
  const motif = texteRecu(corps?.motif).trim()
  exigerCourriel(useRuntimeConfig(event), 'E-mail de modération : rien n\'est changé,', 'L\'envoi des e-mails n\'est pas configuré : la campagne n\'a pas changé d\'état.')
  const client = await serverSupabaseClient(event)
  const params = { p_campagne: campagne, p_motif: motif }
  const { data, error } = await (bloquer ? client.rpc('bloquer_campagne', params) : client.rpc('debloquer_campagne', params))
  if (error) erreurCampagne(error, 'Modération d\'une campagne :', 'La campagne ne peut pas être modifiée pour le moment.')
  const { email, titre } = data[0]!
  const prevenu = await prevenirModeration(event, email, (bloquer ? courrielBlocage : courrielDeblocage)(titre, motif))
  return { prevenu }
})
