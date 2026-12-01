import { serverSupabaseClient } from '#supabase/server'

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

// Fait entrer des comptes de la liste d'attente (story 7.2) par faire_entrer, avec le JWT de l'admin : la fonction revérifie
// est_admin(), l'état des comptes et le motif, écrit la modération et réserve l'e-mail ; le site écrit ensuite aux comptes rendus.
// Corps { comptes: uuid[], motif }. La configuration d'envoi est vérifiée avant : manquante, personne n'entre sans être prévenu.
export default defineEventHandler(async (event) => {
  exigerJson(event)
  const corps = await readBody(event).catch(() => null)
  const comptes: unknown = corps?.comptes
  if (!Array.isArray(comptes) || !comptes.every((c) => typeof c === 'string' && UUID.test(c))) {
    throw createError({ statusCode: 400, message: 'Choisis les comptes à faire entrer.' })
  }
  const motif = typeof corps?.motif === 'string' ? corps.motif.trim() : ''
  const erreurConfig = erreurConfigCourriel(useRuntimeConfig(event))
  if (erreurConfig) {
    console.error('E-mail d\'entrée : rien n\'est réservé,', erreurConfig)
    throw createError({ statusCode: 500, message: 'L\'envoi des e-mails n\'est pas configuré : personne n\'est entré.' })
  }
  const { data, error } = await (await serverSupabaseClient(event)).rpc('faire_entrer', { p_comptes: comptes, p_motif: motif })
  if (error) {
    // P0001 : règle métier, message fixe écrit par la fonction, jamais une valeur reçue.
    if (error.code === 'P0001') throw createError({ statusCode: 409, message: error.message })
    console.error('Entrée de comptes :', error.code)
    throw createError({ statusCode: 500, message: 'Les comptes ne peuvent pas être entrés pour le moment.' })
  }
  const prevenus = await prevenirEntrees(event, (data as { email: string | null }[]).map((c) => c.email).filter((e): e is string => !!e), motif)
  return { entres: data.length, prevenus }
})
