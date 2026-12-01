import { serverSupabaseClient } from '#supabase/server'

// Suspend ou rétablit un compte (story 7.3) par suspendre_compte ou retablir_compte, avec le JWT de l'admin : la fonction revérifie
// est_admin(), l'état du compte et le motif, écrit la modération et rend l'adresse ; le site écrit ensuite au compte (motif, recours).
// Corps { compte: uuid, motif, action: 'suspendre' | 'retablir' }. La configuration d'envoi est vérifiée avant : manquante, le compte
// ne change pas d'état sans que la personne soit prévenue.
export default defineEventHandler(async (event) => {
  exigerJson(event)
  const corps = await readBody(event).catch(() => null)
  const compte: unknown = corps?.compte
  if (typeof compte !== 'string' || !UUID.test(compte)) throw createError({ statusCode: 400, message: 'Choisis un compte.' })
  const suspendre = corps?.action === 'suspendre'
  if (!suspendre && corps?.action !== 'retablir') throw createError({ statusCode: 400, message: 'Choisis une action.' })
  const motif = texteRecu(corps?.motif).trim()
  exigerCourriel(useRuntimeConfig(event), 'E-mail de modération : rien n\'est changé,', 'L\'envoi des e-mails n\'est pas configuré : le compte n\'a pas changé d\'état.')
  const client = await serverSupabaseClient(event)
  const params = { p_compte: compte, p_motif: motif }
  const { data, error } = await (suspendre ? client.rpc('suspendre_compte', params) : client.rpc('retablir_compte', params))
  if (error) erreurCampagne(error, 'Modération d\'un compte :', 'Le compte ne peut pas être modifié pour le moment.')
  const prevenu = await prevenirModeration(event, data, (suspendre ? courrielSuspension : courrielRetablissement)(motif))
  return { prevenu }
})
