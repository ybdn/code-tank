import { serverSupabaseClient } from '#supabase/server'

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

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
  const motif = typeof corps?.motif === 'string' ? corps.motif.trim() : ''
  const erreurConfig = erreurConfigCourriel(useRuntimeConfig(event))
  if (erreurConfig) {
    console.error('E-mail de modération : rien n\'est changé,', erreurConfig)
    throw createError({ statusCode: 500, message: 'L\'envoi des e-mails n\'est pas configuré : le compte n\'a pas changé d\'état.' })
  }
  const client = await serverSupabaseClient(event)
  const params = { p_compte: compte, p_motif: motif }
  const { data, error } = await (suspendre ? client.rpc('suspendre_compte', params) : client.rpc('retablir_compte', params))
  if (error) {
    // P0001 : règle métier, message fixe écrit par la fonction, jamais une valeur reçue.
    if (error.code === 'P0001') throw createError({ statusCode: 409, message: error.message })
    console.error('Modération d\'un compte :', error.code)
    throw createError({ statusCode: 500, message: 'Le compte ne peut pas être modifié pour le moment.' })
  }
  const prevenu = await prevenirModeration(event, data, (suspendre ? courrielSuspension : courrielRetablissement)(motif))
  return { prevenu }
})
