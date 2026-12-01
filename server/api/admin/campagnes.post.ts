import { serverSupabaseClient } from '#supabase/server'

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

// Bloque ou débloque une campagne (story 7.4) par bloquer_campagne ou debloquer_campagne, avec le JWT de l'admin : la fonction
// revérifie est_admin(), l'état de la campagne et le motif, écrit la modération et rend l'adresse du Boss ; le site lui écrit ensuite
// (motif, recours). Corps { campagne: uuid, titre, motif, action: 'bloquer' | 'debloquer' } ; le titre ne sert qu'à l'e-mail (texte de ybdn
// lu dans sa liste, jamais une donnée de confiance). La configuration d'envoi est vérifiée avant : manquante, rien ne change.
export default defineEventHandler(async (event) => {
  exigerJson(event)
  const corps = await readBody(event).catch(() => null)
  const campagne: unknown = corps?.campagne
  if (typeof campagne !== 'string' || !UUID.test(campagne)) throw createError({ statusCode: 400, message: 'Choisis une campagne.' })
  const bloquer = corps?.action === 'bloquer'
  if (!bloquer && corps?.action !== 'debloquer') throw createError({ statusCode: 400, message: 'Choisis une action.' })
  const motif = typeof corps?.motif === 'string' ? corps.motif.trim() : ''
  const titre = typeof corps?.titre === 'string' ? corps.titre.slice(0, 120) : ''
  const erreurConfig = erreurConfigCourriel(useRuntimeConfig(event))
  if (erreurConfig) {
    console.error('E-mail de modération : rien n\'est changé,', erreurConfig)
    throw createError({ statusCode: 500, message: 'L\'envoi des e-mails n\'est pas configuré : la campagne n\'a pas changé d\'état.' })
  }
  const client = await serverSupabaseClient(event)
  const params = { p_campagne: campagne, p_motif: motif }
  const { data, error } = await (bloquer ? client.rpc('bloquer_campagne', params) : client.rpc('debloquer_campagne', params))
  if (error) {
    // P0001 : règle métier, message fixe écrit par la fonction, jamais une valeur reçue.
    if (error.code === 'P0001') throw createError({ statusCode: 409, message: error.message })
    console.error('Modération d\'une campagne :', error.code)
    throw createError({ statusCode: 500, message: 'La campagne ne peut pas être modifiée pour le moment.' })
  }
  const prevenu = await prevenirModeration(event, data, (bloquer ? courrielBlocage : courrielDeblocage)(titre, motif))
  return { prevenu }
})
