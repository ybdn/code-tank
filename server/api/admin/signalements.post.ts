import { serverSupabaseClient } from '#supabase/server'

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

// Traite un signalement (story 7.1) par traiter_signalement, avec le JWT de l'admin : la fonction revérifie est_admin(), la décision et
// l'état ouvert, puis rend l'adresse de l'auteur, à qui le site écrit ensuite la décision. Corps { signalement: uuid, titre, decision } ;
// le titre ne sert qu'à l'e-mail (texte de ybdn lu dans sa liste). La configuration d'envoi est vérifiée avant : manquante, rien ne change.
export default defineEventHandler(async (event) => {
  exigerJson(event)
  const corps = await readBody(event).catch(() => null)
  const signalement: unknown = corps?.signalement
  if (typeof signalement !== 'string' || !UUID.test(signalement)) throw createError({ statusCode: 400, message: 'Choisis un signalement.' })
  const decision = typeof corps?.decision === 'string' ? corps.decision.trim() : ''
  const titre = typeof corps?.titre === 'string' ? corps.titre.slice(0, 120) : ''
  const erreurConfig = erreurConfigCourriel(useRuntimeConfig(event))
  if (erreurConfig) {
    console.error('E-mail de signalement : rien n\'est changé,', erreurConfig)
    throw createError({ statusCode: 500, message: 'L\'envoi des e-mails n\'est pas configuré : le signalement n\'a pas changé d\'état.' })
  }
  const { data, error } = await (await serverSupabaseClient(event)).rpc('traiter_signalement', { p_signalement: signalement, p_decision: decision })
  if (error) {
    // P0001 : règle métier, message fixe écrit par la fonction, jamais une valeur reçue.
    if (error.code === 'P0001') throw createError({ statusCode: 409, message: error.message })
    console.error('Traitement d\'un signalement :', error.code)
    throw createError({ statusCode: 500, message: 'Le signalement ne peut pas être traité pour le moment.' })
  }
  return { prevenu: await prevenirModeration(event, data, courrielSignalement(titre, decision)) }
})
