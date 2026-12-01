import { serverSupabaseClient } from '#supabase/server'

// Traite un signalement (story 7.1) par traiter_signalement, avec le JWT de l'admin : la fonction revérifie est_admin(), la décision et
// l'état ouvert, puis rend l'adresse de l'auteur et le titre de la campagne, à qui le site écrit ensuite la décision. Corps { signalement: uuid, decision }. La configuration d'envoi est vérifiée avant : manquante, rien ne change.
export default defineEventHandler(async (event) => {
  exigerJson(event)
  const corps = await readBody(event).catch(() => null)
  const signalement: unknown = corps?.signalement
  if (typeof signalement !== 'string' || !UUID.test(signalement)) throw createError({ statusCode: 400, message: 'Choisis un signalement.' })
  const decision = texteRecu(corps?.decision).trim()
  exigerCourriel(useRuntimeConfig(event), 'E-mail de signalement : rien n\'est changé,', 'L\'envoi des e-mails n\'est pas configuré : le signalement n\'a pas changé d\'état.')
  const { data, error } = await (await serverSupabaseClient(event)).rpc('traiter_signalement', { p_signalement: signalement, p_decision: decision })
  if (error) erreurCampagne(error, 'Traitement d\'un signalement :', 'Le signalement ne peut pas être traité pour le moment.')
  const { email, titre } = data[0]!
  return { prevenu: await prevenirModeration(event, email, courrielSignalement(titre, decision)) }
})
